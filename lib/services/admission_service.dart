import '../models/models.dart';
import '../services/audit_service.dart';
import '../services/auth_service.dart';
import '../services/database_service.dart';
import 'student_service.dart';

/// Admissions workflow for SIES CampusConnect.
///
/// The database stores the SQL statuses from
/// supabase/migrations/0001_initial_schema.sql; the UI labels map to
/// them as follows:
/// * Submitted            -> `applied`
/// * Under Review         -> `document_verification`
/// * Documents Verified   -> `merit_list`
/// * Approved (fee due)   -> `fee_payment`
/// * Account Created      -> `enrolled`
/// * Rejected             -> `rejected`
/// * Waitlisted           -> `waitlisted`
///
/// Approving an application moves it to `fee_payment`; creating the
/// student account (users row + students row) moves it to `enrolled`.
/// The Principal can edit admission info at every stage.
class AdmissionService {
  AdmissionService._();
  static final AdmissionService instance = AdmissionService._();

  final DatabaseService _db = DatabaseService.instance;
  final AuditService _audit = AuditService.instance;

  /// SQL status -> display label.
  static const Map<String, String> statusLabels = {
    'applied': 'Submitted',
    'document_verification': 'Under Review',
    'merit_list': 'Documents Verified',
    'fee_payment': 'Approved',
    'enrolled': 'Account Created',
    'rejected': 'Rejected',
    'waitlisted': 'Waitlisted',
  };

  /// Allowed next statuses for each status. Pure map.
  static const Map<String, List<String>> allowedTransitions = {
    'applied': ['document_verification', 'rejected'],
    'document_verification': ['merit_list', 'rejected'],
    'merit_list': ['fee_payment', 'waitlisted', 'rejected'],
    'fee_payment': ['enrolled', 'rejected'],
    'waitlisted': ['merit_list', 'rejected'],
    'rejected': ['applied'],
    'enrolled': [],
  };

  /// Ordered workflow stages for the progress display. Pure.
  static const List<String> workflowStages = [
    'applied',
    'document_verification',
    'merit_list',
    'fee_payment',
    'enrolled',
  ];

  /// All applications, newest first.
  Future<List<Map<String, dynamic>>> listAdmissions({
    bool includeArchived = false,
    String? status,
    String? courseId,
  }) async {
    var rows = await _db.fetchAll(
      'admissions',
      orderBy: 'applied_at',
      ascending: false,
    );
    if (!includeArchived) {
      rows = rows.where((r) => r['is_deleted'] != true).toList();
    }
    if (status != null) {
      rows = rows.where((r) => r['status'] == status).toList();
    }
    if (courseId != null) {
      rows = rows.where((r) => r['course_id'] == courseId).toList();
    }
    return rows;
  }

  /// Case-insensitive match on applicant name, email, phone or
  /// application number. Pure.
  static bool matchesQuery(Map<String, dynamic> row, String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    final haystack = [
      row['applicant_name'],
      row['email'],
      row['phone'],
      row['application_number'],
    ].whereType<String>().join(' ').toLowerCase();
    return haystack.contains(q);
  }

  /// Next application number, e.g. SIES/2026/0007. Pure over the
  /// existing application numbers.
  static String nextApplicationNumber(int year, List<String> existing) {
    var maxSeq = 0;
    final prefix = 'SIES/$year/';
    for (final n in existing) {
      if (!n.startsWith(prefix)) continue;
      final seq = int.tryParse(n.substring(prefix.length)) ?? 0;
      if (seq > maxSeq) maxSeq = seq;
    }
    return '$prefix${(maxSeq + 1).toString().padLeft(4, '0')}';
  }

  /// Submits a new online application. Returns the saved row.
  Future<Map<String, dynamic>> submitApplication({
    required String applicantName,
    required String email,
    required String phone,
    required String courseId,
    String? guardianName,
    String? guardianPhone,
    String? previousSchool,
    double? previousPercentage,
    List<String> documents = const [],
    String? photoUrl,
  }) async {
    final existing = await _db.fetchAll('admissions');
    final numbers = existing
        .map((r) => r['application_number'] as String?)
        .whereType<String>()
        .toList();
    final row = await _db.insert('admissions', {
      'application_number':
          nextApplicationNumber(DateTime.now().year, numbers),
      'applicant_name': applicantName.trim(),
      'email': email.trim().toLowerCase(),
      'phone': phone.trim(),
      'course_id': courseId,
      'guardian_name': guardianName?.trim(),
      'guardian_phone': guardianPhone?.trim(),
      'previous_school': previousSchool?.trim(),
      'previous_percentage': previousPercentage,
      'documents': documents,
      'photo_url': photoUrl,
      'status': 'applied',
      'applied_at': DateTime.now().toIso8601String(),
    });
    return row;
  }

  /// Moves an application to a new status (must be an allowed
  /// transition). Audited.
  Future<void> moveToStatus({
    required User actor,
    required Map<String, dynamic> application,
    required String toStatus,
    String? note,
  }) async {
    final from = application['status'] as String;
    final allowed = allowedTransitions[from] ?? const [];
    if (!allowed.contains(toStatus)) {
      throw StateError('Cannot move from $from to $toStatus.');
    }
    final id = application['id'] as String;
    await _db.update('admissions', id, {
      'status': toStatus,
      'decided_by': actor.id,
      'decision_note': note,
    });
    await _audit.logChange(
      user: actor,
      recordType: 'admissions',
      recordId: id,
      action: toStatus == 'rejected' ? 'reject' : 'update',
      oldValue: {'status': from},
      newValue: {'status': toStatus},
      reason: note,
    );
  }

  /// Edits admission info at any stage (Principal). Audited.
  Future<void> updateApplication({
    required User actor,
    required Map<String, dynamic> application,
    required Map<String, dynamic> changes,
  }) async {
    final id = application['id'] as String;
    await _db.update('admissions', id, changes);
    await _audit.logChange(
      user: actor,
      recordType: 'admissions',
      recordId: id,
      action: 'update',
      oldValue: {
        for (final k in changes.keys) k: application[k],
      },
      newValue: changes,
    );
  }

  /// Creates the student account for an approved (`fee_payment`)
  /// application: users row + students row, then marks the application
  /// `enrolled`. Returns the created student row. When [password] is
  /// given, login credentials are also created (demo mode: usable
  /// immediately; Supabase mode: the returned row carries
  /// `credential_guidance` explaining the manual Auth step).
  Future<Map<String, dynamic>> createStudentAccount({
    required User actor,
    required Map<String, dynamic> application,
    required String divisionId,
    required int semesterNumber,
    String? password,
  }) async {
    if (application['status'] != 'fee_payment') {
      throw StateError(
        'Account can only be created for an approved application.',
      );
    }
    final courseId = application['course_id'] as String;
    final courses = await _db.fetchAll('courses', equals: {'id': courseId});
    final courseCode = courses.isEmpty
        ? 'GEN'
        : (courses.first['code'] as String? ?? 'GEN');
    final students = await _db.fetchAll('students');
    final rolls = students
        .map((s) => s['roll_number'] as String?)
        .whereType<String>()
        .toList();
    final rollNumber = StudentService.nextRollNumber(
      courseCode,
      DateTime.now().year,
      rolls,
    );
    final userRow = await _db.insert('users', {
      'email': (application['email'] as String).trim().toLowerCase(),
      'full_name': (application['applicant_name'] as String).trim(),
      'role': 'student',
      'is_active': true,
    });
    final studentRow = await _db.insert('students', {
      'user_id': userRow['id'],
      'roll_number': rollNumber,
      'division_id': divisionId,
      'course_id': courseId,
      'semester_number': semesterNumber,
      'guardian_name': application['guardian_name'],
      'guardian_phone': application['guardian_phone'],
      'admission_status': 'enrolled',
    });
    final credentialGuidance = await AuthService.provisionCredentials(
      email: (application['email'] as String).trim().toLowerCase(),
      password: password,
      role: AppRole.student,
      profileId: userRow['id'] as String,
    );
    await _db.update('admissions', application['id'] as String, {
      'status': 'enrolled',
      'decided_by': actor.id,
    });
    await _audit.logChange(
      user: actor,
      recordType: 'admissions',
      recordId: application['id'] as String,
      action: 'approve',
      oldValue: {'status': 'fee_payment'},
      newValue: {
        'status': 'enrolled',
        'student_id': studentRow['id'],
        'roll_number': rollNumber,
      },
    );
    return credentialGuidance == null
        ? studentRow
        : {...studentRow, 'credential_guidance': credentialGuidance};
  }

  /// Archives an application (soft delete). Audited.
  Future<void> archiveApplication({
    required User actor,
    required Map<String, dynamic> application,
  }) async {
    final id = application['id'] as String;
    await _db.update('admissions', id, {
      'is_deleted': true,
      'deleted_at': DateTime.now().toIso8601String(),
    });
    await _audit.logChange(
      user: actor,
      recordType: 'admissions',
      recordId: id,
      action: 'archive',
      oldValue: {'is_deleted': false},
      newValue: {'is_deleted': true},
    );
  }
}
