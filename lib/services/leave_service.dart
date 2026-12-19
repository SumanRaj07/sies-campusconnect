import '../models/models.dart';
import 'audit_service.dart';
import 'auth_service.dart';
import 'database_service.dart';

/// Leave management for students and faculty.
///
/// Workflow:
/// * Student leave — the student applies; the HOD of their department
///   approves or rejects.
/// * Faculty leave — the teacher applies; the HOD reviews first. When
///   the leave is longer than [principalApprovalAfterDays] days it
///   then goes to the Principal for final approval; shorter leaves are
///   decided by the HOD alone.
///
/// Approvers only ever see requests in their scope: HODs see their own
/// department, the Principal sees everything, everyone else sees only
/// their own applications. Parents see their child's applications.
///
/// Every write goes through [DatabaseService] and is recorded with
/// [AuditService.logChange].
class LeaveService {
  LeaveService._();
  static final LeaveService instance = LeaveService._();

  final DatabaseService _db = DatabaseService.instance;
  final AuditService _audit = AuditService.instance;

  /// Leaves longer than this many days need Principal approval after
  /// the HOD review.
  static const int principalApprovalAfterDays = 3;

  static const List<String> studentLeaveTypes = [
    'sick',
    'casual',
    'emergency',
    'other',
  ];

  static const List<String> facultyLeaveTypes = [
    'casual',
    'sick',
    'earned',
    'duty',
    'other',
  ];

  /// Number of days in a leave, inclusive of both dates. Pure.
  static int leaveDays(DateTime start, DateTime end) {
    return end.difference(start).inDays + 1;
  }

  /// Whether a leave of [days] days needs Principal approval after
  /// the HOD review. Pure.
  static bool requiresPrincipalApproval(int days) =>
      days > principalApprovalAfterDays;

  // ------------------------------------------------------------------
  // Reads (scoped)
  // ------------------------------------------------------------------

  /// Leave applications visible to [user], newest first.
  Future<List<Map<String, dynamic>>> leavesFor(User user) async {
    final rows = await _db.fetchAll(
      'leave_applications',
      orderBy: 'created_at',
      ascending: false,
    );
    if (user.role == AppRole.principal || user.role == AppRole.administrator) {
      return rows;
    }
    if (user.role == AppRole.student) {
      return rows.where((l) => l['applicant_user_id'] == user.id).toList();
    }
    if (user.role == AppRole.parent) {
      final child = await AuthService.instance.childOfParent(user.id);
      if (child == null) return [];
      return rows.where((l) => l['applicant_user_id'] == child.userId).toList();
    }
    if (user.role == AppRole.hod) {
      // Fail closed: an HOD with no department sees only their own
      // applications, never the whole college.
      if (user.departmentId == null) {
        return rows.where((l) => l['applicant_user_id'] == user.id).toList();
      }
      final deptId = user.departmentId!;
      final teachers = await _db.fetchAll(
        'teachers',
        equals: {'department_id': deptId},
      );
      final teacherUserIds = teachers
          .map((t) => t['user_id'] as String)
          .toSet();
      final courses = await _db.fetchAll(
        'courses',
        equals: {'department_id': deptId},
      );
      final courseIds = courses.map((c) => c['id'] as String).toSet();
      final students = await _db.fetchAll('students');
      final studentUserIds = students
          .where((s) => courseIds.contains(s['course_id'] as String))
          .map((s) => s['user_id'] as String)
          .toSet();
      final inScope = {...teacherUserIds, ...studentUserIds, user.id};
      return rows
          .where((l) => inScope.contains(l['applicant_user_id'] as String))
          .toList();
    }
    // teacher: own applications only.
    return rows.where((l) => l['applicant_user_id'] == user.id).toList();
  }

  /// Pending requests this user may review (HOD: own department at
  /// HOD stage; Principal: requests at Principal stage).
  Future<List<Map<String, dynamic>>> pendingReviewsFor(User user) async {
    final visible = await leavesFor(user);
    // Nobody reviews their own application (HOD included).
    final pending = visible
        .where(
          (l) => l['status'] == 'pending' && l['applicant_user_id'] != user.id,
        )
        .toList();
    if (user.role == AppRole.principal) {
      return pending.where((l) => l['review_stage'] == 'principal').toList();
    }
    if (user.role == AppRole.hod) {
      return pending.where((l) => l['review_stage'] == 'hod').toList();
    }
    return [];
  }

  /// Counts by status for one applicant, computed from real records.
  Future<Map<String, int>> countsForApplicant(String userId) async {
    final rows = await _db.fetchAll(
      'leave_applications',
      equals: {'applicant_user_id': userId},
    );
    return {
      'total': rows.length,
      'pending': rows.where((l) => l['status'] == 'pending').length,
      'approved': rows.where((l) => l['status'] == 'approved').length,
      'rejected': rows.where((l) => l['status'] == 'rejected').length,
    };
  }

  // ------------------------------------------------------------------
  // Writes
  // ------------------------------------------------------------------

  /// Submits a leave application.
  Future<Map<String, dynamic>> applyLeave({
    required User applicant,
    required String leaveType,
    required DateTime startDate,
    required DateTime endDate,
    required String reason,
    String? documentName,
    String? documentPath,
  }) async {
    if (reason.trim().isEmpty) {
      throw ArgumentError('A reason is required.');
    }
    if (endDate.isBefore(startDate)) {
      throw ArgumentError('The end date must be on or after the start date.');
    }
    final applicantType =
        applicant.role == AppRole.teacher || applicant.role == AppRole.hod
        ? 'teacher'
        : 'student';
    final row = await _db.insert('leave_applications', {
      'applicant_user_id': applicant.id,
      'applicant_type': applicantType,
      'leave_type': leaveType,
      'start_date': _dateOnly(startDate),
      'end_date': _dateOnly(endDate),
      'reason': reason.trim(),
      'status': 'pending',
      'review_stage': 'hod',
      'document_name': documentName,
      'document_path': documentPath,
    });
    final auditId = await _audit.logChange(
      user: applicant,
      recordType: 'leave_applications',
      recordId: row['id'] as String,
      action: 'create',
      newValue: {
        'leave_type': leaveType,
        'start_date': _dateOnly(startDate),
        'end_date': _dateOnly(endDate),
      },
    );
    if (auditId == null) {
      throw StateError('Application saved but the audit log failed.');
    }
    return row;
  }

  /// Reviews a pending application. [decision] is `approved` or
  /// `rejected`. For faculty leave, an HOD approval of a long leave
  /// moves it to the Principal stage instead of deciding it.
  Future<Map<String, dynamic>> reviewLeave({
    required User reviewer,
    required Map<String, dynamic> leave,
    required String decision,
    String? note,
  }) async {
    if (decision != 'approved' && decision != 'rejected') {
      throw ArgumentError('Decision must be approved or rejected.');
    }
    if (leave['status'] != 'pending') {
      throw StateError('This application has already been decided.');
    }
    if (leave['applicant_user_id'] == reviewer.id) {
      throw StateError(
        'You cannot review your own leave application. '
        'It must be decided by someone else.',
      );
    }
    final stage = leave['review_stage'] as String? ?? 'hod';
    if (stage == 'principal' && reviewer.role != AppRole.principal) {
      throw StateError(
        "This application is awaiting the Principal's decision.",
      );
    }
    if (stage == 'hod' &&
        reviewer.role != AppRole.hod &&
        reviewer.role != AppRole.principal &&
        reviewer.role != AppRole.administrator) {
      throw StateError('Only the HOD can review this application.');
    }
    final start = DateTime.parse(leave['start_date'] as String);
    final end = DateTime.parse(leave['end_date'] as String);
    final days = leaveDays(start, end);
    final isFaculty = leave['applicant_type'] == 'teacher';

    var status = decision;
    var nextStage = 'done';
    if (decision == 'approved' &&
        stage == 'hod' &&
        isFaculty &&
        requiresPrincipalApproval(days)) {
      // HOD approval only — the Principal decides next.
      status = 'pending';
      nextStage = 'principal';
    }
    final saved = await _db.update(
      'leave_applications',
      leave['id'] as String,
      {
        'status': status,
        'review_stage': nextStage,
        'reviewed_by': reviewer.id,
        'reviewed_at': DateTime.now().toIso8601String(),
        'review_note': note?.trim(),
      },
    );
    final auditId = await _audit.logChange(
      user: reviewer,
      recordType: 'leave_applications',
      recordId: leave['id'] as String,
      action: decision == 'approved' ? 'approve' : 'reject',
      oldValue: {'status': leave['status'], 'review_stage': stage},
      newValue: {'status': status, 'review_stage': nextStage, 'note': note},
    );
    if (auditId == null) {
      throw StateError('Review saved but the audit log failed.');
    }
    return saved;
  }

  /// Cancels a still-pending application. Only the applicant may do
  /// this (the page enforces it too).
  Future<void> cancelLeave({
    required User cancelledBy,
    required Map<String, dynamic> leave,
  }) async {
    if (leave['status'] != 'pending') {
      throw StateError('Only a pending application can be cancelled.');
    }
    if (leave['applicant_user_id'] != cancelledBy.id) {
      throw StateError('Only the applicant can cancel this application.');
    }
    await _db.delete('leave_applications', leave['id'] as String);
    final auditId = await _audit.logChange(
      user: cancelledBy,
      recordType: 'leave_applications',
      recordId: leave['id'] as String,
      action: 'delete',
      oldValue: {'leave_type': leave['leave_type'], 'status': leave['status']},
      reason: 'Cancelled by applicant',
    );
    if (auditId == null) {
      throw StateError('Application cancelled but the audit log failed.');
    }
  }

  static String _dateOnly(DateTime d) {
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y-$m-$day';
  }
}
