import '../models/models.dart';
import 'audit_service.dart';
import 'auth_service.dart';
import 'database_service.dart';

/// Assignments: creation by teachers, submission by students, grading
/// with feedback, pending-submission tracking and reports.
///
/// Scoping (enforced here, not just in the UI):
/// * student — assignments for their own division only; they see only
///   their own submissions.
/// * parent — assignments for their linked child's division.
/// * teacher — assignments they created, or for subjects in their
///   department.
/// * hod — assignments for subjects in their department.
/// * principal / administrator — everything.
///
/// Every write goes through [DatabaseService] and is recorded with
/// [AuditService.logChange]. A write that throws is "not saved" — the
/// caller must show "Pending sync" instead of success.
class AssignmentService {
  AssignmentService._();
  static final AssignmentService instance = AssignmentService._();

  final DatabaseService _db = DatabaseService.instance;
  final AuditService _audit = AuditService.instance;

  // ------------------------------------------------------------------
  // Reads (scoped)
  // ------------------------------------------------------------------

  /// Assignments visible to [user], newest due date first.
  Future<List<Map<String, dynamic>>> assignmentsFor(User user) async {
    final rows = await _db.fetchAll(
      'assignments',
      orderBy: 'due_at',
      ascending: false,
    );
    if (user.role == AppRole.principal ||
        user.role == AppRole.administrator) {
      return rows;
    }
    final subjects = await _db.fetchAll('subjects');
    final courses = await _db.fetchAll('courses');
    final courseDept = {
      for (final c in courses) c['id'] as String: c['department_id'] as String,
    };
    final subjectDept = {
      for (final s in subjects)
        s['id'] as String: courseDept[s['course_id'] as String],
    };

    if (user.role == AppRole.student || user.role == AppRole.parent) {
      final student = await _ownStudent(user);
      if (student == null) return [];
      final divisionId = student['division_id'] as String;
      return rows.where((a) => a['division_id'] == divisionId).toList();
    }
    // hod / teacher: own department's subjects, or assignments they made.
    final deptId = user.departmentId;
    return rows.where((a) {
      if (a['created_by'] == user.id) return true;
      return deptId != null &&
          subjectDept[a['subject_id'] as String] == deptId;
    }).toList();
  }

  /// The [Student] row for a student user, or the linked child for a
  /// parent user. Null when there is no linked student record.
  Future<Map<String, dynamic>?> _ownStudent(User user) async {
    if (user.role == AppRole.parent) {
      final child = await AuthService.instance.childOfParent(user.id);
      if (child == null) return null;
      return child.toJson();
    }
    final rows = await _db.fetchAll(
      'students',
      equals: {'user_id': user.id},
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  /// All submissions for one assignment (teacher / HOD view).
  Future<List<Map<String, dynamic>>> submissionsFor(String assignmentId) {
    return _db.fetchAll(
      'assignment_submissions',
      equals: {'assignment_id': assignmentId},
      orderBy: 'submitted_at',
    );
  }

  /// The student's own submission for an assignment, or null.
  Future<Map<String, dynamic>?> mySubmission(
    String assignmentId,
    String studentId,
  ) async {
    final rows = await _db.fetchAll(
      'assignment_submissions',
      equals: {'assignment_id': assignmentId, 'student_id': studentId},
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  /// Students of a division who have NOT submitted an assignment.
  /// Computed from real records — never a hardcoded count.
  Future<List<Map<String, dynamic>>> pendingStudents(
    Map<String, dynamic> assignment,
  ) async {
    final divisionId = assignment['division_id'] as String;
    final students = await _db.fetchAll(
      'students',
      equals: {'division_id': divisionId},
    );
    final submitted = await submissionsFor(assignment['id'] as String);
    final submittedIds = submitted
        .map((s) => s['student_id'] as String)
        .toSet();
    return students
        .where((s) => !submittedIds.contains(s['id'] as String))
        .toList();
  }

  /// Counts for an assignment report, computed from real records.
  Future<Map<String, int>> countsFor(String assignmentId) async {
    final submissions = await submissionsFor(assignmentId);
    final graded = submissions
        .where((s) => s['marks_obtained'] != null)
        .length;
    final assignment = await _db.fetchById('assignments', assignmentId);
    var pending = 0;
    if (assignment != null) {
      pending = (await pendingStudents(assignment)).length;
    }
    return {
      'submitted': submissions.length,
      'graded': graded,
      'pending': pending,
    };
  }

  // ------------------------------------------------------------------
  // Writes
  // ------------------------------------------------------------------

  /// Creates an assignment. Only teachers, HODs, Principal or Admin
  /// may call this (the page enforces it too).
  Future<Map<String, dynamic>> createAssignment({
    required User createdBy,
    required String title,
    required String description,
    required String subjectId,
    required String divisionId,
    required DateTime dueAt,
    required int totalMarks,
    String? attachmentName,
    String? attachmentPath,
  }) async {
    if (title.trim().isEmpty) {
      throw ArgumentError('Title is required.');
    }
    if (totalMarks <= 0) {
      throw ArgumentError('Total marks must be greater than zero.');
    }
    if (dueAt.isBefore(DateTime.now())) {
      throw ArgumentError('The deadline must be in the future.');
    }
    final row = await _db.insert('assignments', {
      'title': title.trim(),
      'description': description.trim(),
      'subject_id': subjectId,
      'division_id': divisionId,
      'created_by': createdBy.id,
      'due_at': dueAt.toIso8601String(),
      'total_marks': totalMarks,
      'attachment_name': attachmentName,
      'attachment_path': attachmentPath,
    });
    final auditId = await _audit.logChange(
      user: createdBy,
      recordType: 'assignments',
      recordId: row['id'] as String,
      action: 'create',
      newValue: {'title': title.trim(), 'subject_id': subjectId},
    );
    if (auditId == null) {
      throw StateError('Assignment saved but the audit log failed.');
    }
    return row;
  }

  /// Deletes an assignment and its submissions. Asks for confirmation
  /// in the UI first; the service only performs the delete.
  Future<void> deleteAssignment(
    Map<String, dynamic> assignment,
    User deletedBy,
  ) async {
    final id = assignment['id'] as String;
    for (final sub in await submissionsFor(id)) {
      await _db.delete('assignment_submissions', sub['id'] as String);
    }
    await _db.delete('assignments', id);
    final auditId = await _audit.logChange(
      user: deletedBy,
      recordType: 'assignments',
      recordId: id,
      action: 'delete',
      oldValue: {'title': assignment['title']},
    );
    if (auditId == null) {
      throw StateError('Assignment deleted but the audit log failed.');
    }
  }

  /// Submits (or re-submits before the deadline) an assignment.
  /// Returns the saved submission. `isLate` is derived from the
  /// deadline at read time, never stored as a judgement.
  Future<Map<String, dynamic>> submitAssignment({
    required User submittedBy,
    required String assignmentId,
    required String studentId,
    String? fileName,
    String? filePath,
    String? textAnswer,
  }) async {
    if ((fileName == null || fileName.isEmpty) &&
        (textAnswer == null || textAnswer.trim().isEmpty)) {
      throw ArgumentError(
        'Attach a file or write an answer before submitting.',
      );
    }
    final existing = await mySubmission(assignmentId, studentId);
    final now = DateTime.now().toIso8601String();
    final Map<String, dynamic> saved;
    if (existing == null) {
      saved = await _db.insert('assignment_submissions', {
        'assignment_id': assignmentId,
        'student_id': studentId,
        'file_url': filePath,
        'file_name': fileName,
        'text_answer': textAnswer?.trim(),
        'submitted_at': now,
      });
    } else {
      saved = await _db.update(
        'assignment_submissions',
        existing['id'] as String,
        {
          'file_url': filePath,
          'file_name': fileName,
          'text_answer': textAnswer?.trim(),
          'submitted_at': now,
        },
      );
    }
    final auditId = await _audit.logChange(
      user: submittedBy,
      recordType: 'assignment_submissions',
      recordId: saved['id'] as String,
      action: existing == null ? 'create' : 'update',
      newValue: {'assignment_id': assignmentId, 'student_id': studentId},
    );
    if (auditId == null) {
      throw StateError('Submission saved but the audit log failed.');
    }
    return saved;
  }

  /// Grades a submission with marks and feedback. [marks] must be
  /// within 0..totalMarks of the assignment.
  Future<Map<String, dynamic>> gradeSubmission({
    required User gradedBy,
    required Map<String, dynamic> submission,
    required Map<String, dynamic> assignment,
    required double marks,
    String? feedback,
  }) async {
    final total = (assignment['total_marks'] as num?)?.toDouble() ?? 0;
    if (marks < 0 || marks > total) {
      throw ArgumentError('Marks must be between 0 and $total.');
    }
    final saved = await _db.update(
      'assignment_submissions',
      submission['id'] as String,
      {
        'marks_obtained': marks,
        'feedback': feedback?.trim(),
        'graded_by': gradedBy.id,
      },
    );
    final auditId = await _audit.logChange(
      user: gradedBy,
      recordType: 'assignment_submissions',
      recordId: submission['id'] as String,
      action: 'grade',
      oldValue: {'marks_obtained': submission['marks_obtained']},
      newValue: {'marks_obtained': marks},
    );
    if (auditId == null) {
      throw StateError('Grade saved but the audit log failed.');
    }
    return saved;
  }

  /// Whether a submission was made after the assignment deadline.
  static bool isLate(
    Map<String, dynamic> submission,
    Map<String, dynamic> assignment,
  ) {
    final submittedAt = submission['submitted_at'] as String?;
    final dueAt = assignment['due_at'] as String?;
    if (submittedAt == null || dueAt == null) return false;
    return DateTime.parse(submittedAt).isAfter(DateTime.parse(dueAt));
  }

  /// CSV text for an assignment report (submissions + pending list).
  /// Pure function — no database access, so it is unit-testable.
  static String reportCsv({
    required Map<String, dynamic> assignment,
    required List<Map<String, dynamic>> submissions,
    required List<Map<String, dynamic>> pendingStudents,
    required Map<String, String> studentNames,
    required Map<String, String> rollNumbers,
  }) {
    final lines = <List<String>>[
      ['Assignment', assignment['title'] as String? ?? ''],
      ['Total marks', '${assignment['total_marks'] ?? ''}'],
      ['Due', '${assignment['due_at'] ?? ''}'],
      [],
      ['Roll number', 'Student', 'Submitted at', 'Late', 'Marks', 'Feedback'],
    ];
    for (final s in submissions) {
      final studentId = s['student_id'] as String;
      lines.add([
        rollNumbers[studentId] ?? '',
        studentNames[studentId] ?? studentId,
        '${s['submitted_at'] ?? ''}',
        isLate(s, assignment) ? 'Yes' : 'No',
        '${s['marks_obtained'] ?? ''}',
        '${s['feedback'] ?? ''}',
      ]);
    }
    lines.add([]);
    lines.add(['Pending submissions']);
    lines.add(['Roll number', 'Student']);
    for (final s in pendingStudents) {
      final id = s['id'] as String;
      lines.add([rollNumbers[id] ?? '', studentNames[id] ?? id]);
    }
    return lines
        .map((row) => row.map((c) => '"${c.replaceAll('"', '""')}"').join(','))
        .join('\n');
  }
}
