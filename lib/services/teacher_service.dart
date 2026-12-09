import '../models/models.dart';
import '../services/audit_service.dart';
import '../services/auth_service.dart';
import '../services/database_service.dart';

/// Faculty records for SIES CampusConnect.
///
/// Data lives in `teachers` joined with `users` for name/email.
/// Assignments live in `teacher_assignments` (teacher + subject +
/// division + academic year). Workload is computed from
/// `teacher_assignments` + `lecture_schedules`. Leave requests come
/// from `leave_applications` (applicant_type = 'teacher'). Logbook
/// entries come from `faculty_logbooks`. A teacher row with
/// `is_deleted = true` is archived, never hard-deleted.
class TeacherService {
  TeacherService._();
  static final TeacherService instance = TeacherService._();

  final DatabaseService _db = DatabaseService.instance;
  final AuditService _audit = AuditService.instance;

  /// All teacher rows joined with their user row.
  Future<List<Map<String, dynamic>>> listTeachers({
    bool includeArchived = false,
    String? departmentId,
  }) async {
    final teachers = await _db.fetchAll('teachers');
    final users = await _db.fetchAll('users');
    final userById = {for (final u in users) u['id'] as String: u};
    var rows = joinTeachers(teachers, userById);
    if (!includeArchived) {
      rows = rows.where((r) => r['is_deleted'] != true).toList();
    }
    if (departmentId != null) {
      rows = rows.where((r) => r['department_id'] == departmentId).toList();
    }
    rows.sort(
      (a, b) => (a['full_name'] as String).compareTo(b['full_name'] as String),
    );
    return rows;
  }

  /// Joins raw `teachers` rows with a `users` lookup map. Pure function.
  static List<Map<String, dynamic>> joinTeachers(
    List<Map<String, dynamic>> teachers,
    Map<String, Map<String, dynamic>> userById,
  ) {
    return teachers.map((t) {
      final user = userById[t['user_id'] as String];
      return {
        ...t,
        'full_name': user?['full_name'] as String? ?? 'Unknown teacher',
        'email': user?['email'] as String? ?? '',
      };
    }).toList();
  }

  /// Case-insensitive match on name, employee id or email. Pure.
  static bool matchesQuery(Map<String, dynamic> row, String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    final haystack = [
      row['full_name'],
      row['employee_id'],
      row['id'],
      row['email'],
      row['designation'],
    ].whereType<String>().join(' ').toLowerCase();
    return haystack.contains(q);
  }

  /// Creates a faculty account (users row + teachers row). When
  /// [password] is given, login credentials are also created (demo
  /// mode: usable immediately; Supabase mode: the returned row carries
  /// `credential_guidance` explaining the manual Auth step). When
  /// [password] is null no credentials are created.
  Future<Map<String, dynamic>> createTeacher({
    required User actor,
    required String fullName,
    required String email,
    required String employeeId,
    required String departmentId,
    String? designation,
    String? qualification,
    String? phone,
    String? joiningDate,
    String? password,
  }) async {
    final userRow = await _db.insert('users', {
      'email': email.trim().toLowerCase(),
      'full_name': fullName.trim(),
      'role': 'teacher',
      'department_id': departmentId,
      'is_active': true,
    });
    final teacherRow = await _db.insert('teachers', {
      'user_id': userRow['id'],
      'employee_id': employeeId.trim(),
      'department_id': departmentId,
      'designation': designation?.trim(),
      'qualification': qualification?.trim(),
      'phone': phone?.trim(),
      'joining_date': joiningDate,
    });
    final credentialGuidance = await AuthService.provisionCredentials(
      email: email,
      password: password,
      role: AppRole.teacher,
      profileId: userRow['id'] as String,
    );
    await _audit.logChange(
      user: actor,
      recordType: 'teachers',
      recordId: teacherRow['id'] as String,
      action: 'create',
      newValue: {'employee_id': employeeId, 'full_name': fullName},
    );
    return credentialGuidance == null
        ? teacherRow
        : {...teacherRow, 'credential_guidance': credentialGuidance};
  }

  /// Updates a teacher record (and the linked user row for name/email).
  Future<void> updateTeacher({
    required User actor,
    required Map<String, dynamic> teacherRow,
    required Map<String, dynamic> changes,
    String? newFullName,
    String? newEmail,
  }) async {
    final id = teacherRow['id'] as String;
    if (newFullName != null || newEmail != null) {
      final patch = <String, dynamic>{};
      if (newFullName != null) patch['full_name'] = newFullName.trim();
      if (newEmail != null) patch['email'] = newEmail.trim().toLowerCase();
      await _db.update('users', teacherRow['user_id'] as String, patch);
    }
    await _db.update('teachers', id, changes);
    await _audit.logChange(
      user: actor,
      recordType: 'teachers',
      recordId: id,
      action: 'update',
      oldValue: {
        for (final k in changes.keys) k: teacherRow[k],
      },
      newValue: changes,
    );
  }

  /// Assigns a subject + division to a teacher for an academic year.
  Future<void> assignSubject({
    required User actor,
    required String teacherId,
    required String subjectId,
    required String divisionId,
    required String academicYearId,
  }) async {
    final existing = await _db.fetchAll(
      'teacher_assignments',
      equals: {
        'teacher_id': teacherId,
        'subject_id': subjectId,
        'division_id': divisionId,
      },
    );
    if (existing.isNotEmpty) return;
    final row = await _db.insert('teacher_assignments', {
      'teacher_id': teacherId,
      'subject_id': subjectId,
      'division_id': divisionId,
      'academic_year_id': academicYearId,
    });
    await _audit.logChange(
      user: actor,
      recordType: 'teacher_assignments',
      recordId: row['id'] as String,
      action: 'create',
      newValue: {
        'teacher_id': teacherId,
        'subject_id': subjectId,
        'division_id': divisionId,
      },
    );
  }

  /// Removes a subject assignment. Audited.
  Future<void> removeAssignment({
    required User actor,
    required String assignmentId,
  }) async {
    final row = await _db.fetchById('teacher_assignments', assignmentId);
    await _db.delete('teacher_assignments', assignmentId);
    await _audit.logChange(
      user: actor,
      recordType: 'teacher_assignments',
      recordId: assignmentId,
      action: 'delete',
      oldValue: row,
    );
  }

  /// Workload for one teacher: assigned subjects, weekly lecture count
  /// and weekly lecture hours, computed from real records. Pure over
  /// the fetched rows.
  static Map<String, dynamic> workloadFor(
    String teacherId,
    List<Map<String, dynamic>> assignments,
    List<Map<String, dynamic>> schedules,
  ) {
    final mine = assignments
        .where((a) => a['teacher_id'] == teacherId)
        .toList();
    final mySchedules = schedules
        .where((s) => s['teacher_id'] == teacherId)
        .toList();
    var minutes = 0;
    for (final s in mySchedules) {
      minutes += _minutesBetween(
        s['start_time'] as String? ?? '00:00',
        s['end_time'] as String? ?? '00:00',
      );
    }
    return {
      'subjects': mine.length,
      'weekly_lectures': mySchedules.length,
      'weekly_hours': minutes / 60,
    };
  }

  static int _minutesBetween(String start, String end) {
    int parse(String t) {
      final parts = t.split(':');
      return (int.tryParse(parts[0]) ?? 0) * 60 +
          (int.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0);
    }

    return parse(end) - parse(start);
  }

  /// Leave requests for teachers (optionally one teacher). Newest first.
  Future<List<Map<String, dynamic>>> leaveRequests({String? teacherUserId}) async {
    final rows = await _db.fetchAll(
      'leave_applications',
      equals: {'applicant_type': 'teacher'},
      orderBy: 'created_at',
      ascending: false,
    );
    if (teacherUserId == null) return rows;
    return rows.where((r) => r['applicant_user_id'] == teacherUserId).toList();
  }

  /// Logbook entries for one teacher (or all). Newest first.
  Future<List<Map<String, dynamic>>> logbook({
    String? teacherId,
    int limit = 50,
  }) async {
    final rows = await _db.fetchAll(
      'faculty_logbooks',
      orderBy: 'date',
      ascending: false,
      limit: limit,
    );
    if (teacherId == null) return rows;
    return rows.where((r) => r['teacher_id'] == teacherId).toList();
  }

  /// Archives a teacher (soft delete). Audited.
  Future<void> archiveTeacher({
    required User actor,
    required Map<String, dynamic> teacherRow,
    String? reason,
  }) async {
    final id = teacherRow['id'] as String;
    await _db.update('teachers', id, {
      'is_deleted': true,
      'deleted_at': DateTime.now().toIso8601String(),
    });
    await _audit.logChange(
      user: actor,
      recordType: 'teachers',
      recordId: id,
      action: 'archive',
      oldValue: {'is_deleted': false},
      newValue: {'is_deleted': true},
      reason: reason,
    );
  }

  /// Restores an archived teacher.
  Future<void> restoreTeacher({
    required User actor,
    required Map<String, dynamic> teacherRow,
  }) async {
    final id = teacherRow['id'] as String;
    await _db.update('teachers', id, {
      'is_deleted': false,
      'deleted_at': null,
    });
    await _audit.logChange(
      user: actor,
      recordType: 'teachers',
      recordId: id,
      action: 'restore',
      oldValue: {'is_deleted': true},
      newValue: {'is_deleted': false},
    );
  }

  /// Next employee id, e.g. SIES-T-104. Pure over existing ids.
  static String nextEmployeeId(List<String> existingIds) {
    var maxSeq = 100;
    for (final id in existingIds) {
      final seq = int.tryParse(id.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
      if (seq > maxSeq) maxSeq = seq;
    }
    return 'SIES-T-${maxSeq + 1}';
  }
}
