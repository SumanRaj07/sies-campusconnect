import 'dart:convert';

import '../models/models.dart';
import '../services/audit_service.dart';
import '../services/auth_service.dart';
import '../services/database_service.dart';

/// Student records for SIES CampusConnect.
///
/// Data lives in the `students` table joined (in memory) with `users`
/// for name/email. Extended profile fields (date of birth, gender,
/// phone, address, emergency contact, admission date, photo) live on
/// the `students` row — see supabase/migrations/0002_admin_extensions.sql.
/// A student row with `is_deleted = true` is archived, never hard-deleted.
class StudentService {
  StudentService._();
  static final StudentService instance = StudentService._();

  final DatabaseService _db = DatabaseService.instance;
  final AuditService _audit = AuditService.instance;

  static const List<String> statuses = [
    'enrolled',
    'suspended',
    'alumni',
    'transferred',
  ];

  /// All student rows (including archived when [includeArchived] is true),
  /// joined with their user row. Pure join helper, also used by tests via
  /// [joinStudents].
  Future<List<Map<String, dynamic>>> listStudents({
    bool includeArchived = false,
    String? courseId,
    String? divisionId,
    int? semesterNumber,
    String? departmentId,
  }) async {
    final students = await _db.fetchAll('students');
    final users = await _db.fetchAll('users');
    final courses = await _db.fetchAll('courses');
    final userById = {for (final u in users) u['id'] as String: u};
    final courseDept = {
      for (final c in courses) c['id'] as String: c['department_id'] as String,
    };
    var rows = joinStudents(students, userById);
    if (!includeArchived) {
      rows = rows.where((r) => r['is_deleted'] != true).toList();
    }
    if (courseId != null) {
      rows = rows.where((r) => r['course_id'] == courseId).toList();
    }
    if (divisionId != null) {
      rows = rows.where((r) => r['division_id'] == divisionId).toList();
    }
    if (semesterNumber != null) {
      rows = rows.where((r) => r['semester_number'] == semesterNumber).toList();
    }
    if (departmentId != null) {
      rows = rows
          .where((r) => courseDept[r['course_id'] as String] == departmentId)
          .toList();
    }
    rows.sort(
      (a, b) => (a['full_name'] as String).compareTo(b['full_name'] as String),
    );
    return rows;
  }

  /// Joins raw `students` rows with a `users` lookup map. Pure function.
  static List<Map<String, dynamic>> joinStudents(
    List<Map<String, dynamic>> students,
    Map<String, Map<String, dynamic>> userById,
  ) {
    return students.map((s) {
      final user = userById[s['user_id'] as String];
      return {
        ...s,
        'full_name': user?['full_name'] as String? ?? 'Unknown student',
        'email': user?['email'] as String? ?? '',
        'department_id': user?['department_id'] as String?,
      };
    }).toList();
  }

  /// Case-insensitive match on name, roll number, student id or email.
  /// Pure function, used for the search box and by the Search page.
  static bool matchesQuery(Map<String, dynamic> row, String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    final haystack = [
      row['full_name'],
      row['roll_number'],
      row['id'],
      row['email'],
      row['guardian_name'],
    ].whereType<String>().join(' ').toLowerCase();
    return haystack.contains(q);
  }

  /// Creates a student record plus its `users` row. Returns the saved
  /// student row. When [password] is given, login credentials are also
  /// created for the new account (demo mode: usable immediately; in
  /// Supabase mode the profile is still created and the returned row
  /// carries `credential_guidance` explaining the manual Auth step).
  /// When [password] is null no credentials are created and the account
  /// cannot sign in until an administrator sets them.
  Future<Map<String, dynamic>> createStudent({
    required User actor,
    required String fullName,
    required String email,
    required String rollNumber,
    required String divisionId,
    required String courseId,
    required int semesterNumber,
    String? guardianName,
    String? guardianPhone,
    String? dateOfBirth,
    String? gender,
    String? phone,
    String? address,
    String? emergencyContactName,
    String? emergencyContactPhone,
    String? admissionDate,
    String? password,
  }) async {
    final userRow = await _db.insert('users', {
      'email': email.trim().toLowerCase(),
      'full_name': fullName.trim(),
      'role': 'student',
      'is_active': true,
    });
    final studentRow = await _db.insert('students', {
      'user_id': userRow['id'],
      'roll_number': rollNumber.trim(),
      'division_id': divisionId,
      'course_id': courseId,
      'semester_number': semesterNumber,
      'guardian_name': guardianName?.trim(),
      'guardian_phone': guardianPhone?.trim(),
      'date_of_birth': dateOfBirth,
      'gender': gender,
      'phone': phone?.trim(),
      'address': address?.trim(),
      'emergency_contact_name': emergencyContactName?.trim(),
      'emergency_contact_phone': emergencyContactPhone?.trim(),
      'admission_date': admissionDate,
      'admission_status': 'enrolled',
    });
    final credentialGuidance = await AuthService.provisionCredentials(
      email: email,
      password: password,
      role: AppRole.student,
      profileId: userRow['id'] as String,
    );
    await _audit.logChange(
      user: actor,
      recordType: 'students',
      recordId: studentRow['id'] as String,
      action: 'create',
      newValue: {'roll_number': rollNumber, 'full_name': fullName},
    );
    return credentialGuidance == null
        ? studentRow
        : {...studentRow, 'credential_guidance': credentialGuidance};
  }

  /// Updates the editable fields of a student record (and the linked
  /// user row for name/email).
  Future<void> updateStudent({
    required User actor,
    required Map<String, dynamic> studentRow,
    required Map<String, dynamic> changes,
    String? newFullName,
    String? newEmail,
  }) async {
    final id = studentRow['id'] as String;
    if (newFullName != null || newEmail != null) {
      final patch = <String, dynamic>{};
      if (newFullName != null) patch['full_name'] = newFullName.trim();
      if (newEmail != null) patch['email'] = newEmail.trim().toLowerCase();
      await _db.update('users', studentRow['user_id'] as String, patch);
    }
    await _db.update('students', id, changes);
    await _audit.logChange(
      user: actor,
      recordType: 'students',
      recordId: id,
      action: 'update',
      oldValue: {
        for (final k in changes.keys) k: studentRow[k],
      },
      newValue: changes,
    );
  }

  /// Moves a student to another division (same course). Audited.
  Future<void> transferDivision({
    required User actor,
    required Map<String, dynamic> studentRow,
    required String toDivisionId,
  }) async {
    final id = studentRow['id'] as String;
    await _db.update('students', id, {'division_id': toDivisionId});
    await _audit.logChange(
      user: actor,
      recordType: 'students',
      recordId: id,
      action: 'transfer',
      oldValue: {'division_id': studentRow['division_id']},
      newValue: {'division_id': toDivisionId},
    );
  }

  /// Promotes every enrolled student in [courseId]/[semesterNumber] to
  /// the next semester. Returns the number promoted.
  Future<int> promoteSemester({
    required User actor,
    required String courseId,
    required int fromSemester,
  }) async {
    final rows = await listStudents(
      courseId: courseId,
      semesterNumber: fromSemester,
    );
    var count = 0;
    for (final row in rows) {
      if (row['admission_status'] != 'enrolled') continue;
      await _db.update('students', row['id'] as String, {
        'semester_number': fromSemester + 1,
      });
      await _audit.logChange(
        user: actor,
        recordType: 'students',
        recordId: row['id'] as String,
        action: 'promote',
        oldValue: {'semester_number': fromSemester},
        newValue: {'semester_number': fromSemester + 1},
      );
      count++;
    }
    return count;
  }

  /// Archives a student (soft delete). The row stays restorable.
  Future<void> archiveStudent({
    required User actor,
    required Map<String, dynamic> studentRow,
    String? reason,
  }) async {
    final id = studentRow['id'] as String;
    await _db.update('students', id, {
      'is_deleted': true,
      'deleted_at': DateTime.now().toIso8601String(),
      'admission_status': 'alumni',
    });
    await _audit.logChange(
      user: actor,
      recordType: 'students',
      recordId: id,
      action: 'archive',
      oldValue: {'admission_status': studentRow['admission_status']},
      newValue: {'admission_status': 'alumni', 'is_deleted': true},
      reason: reason,
    );
  }

  /// Restores an archived student.
  Future<void> restoreStudent({
    required User actor,
    required Map<String, dynamic> studentRow,
  }) async {
    final id = studentRow['id'] as String;
    await _db.update('students', id, {
      'is_deleted': false,
      'deleted_at': null,
      'admission_status': 'enrolled',
    });
    await _audit.logChange(
      user: actor,
      recordType: 'students',
      recordId: id,
      action: 'restore',
      oldValue: {'is_deleted': true},
      newValue: {'is_deleted': false},
    );
  }

  /// Next roll number for a course code, e.g. BSCIT-2026-013.
  /// Pure function over existing roll numbers.
  static String nextRollNumber(
    String courseCode,
    int year,
    List<String> existingRolls,
  ) {
    var maxSeq = 0;
    final prefix = '$courseCode-$year-';
    for (final roll in existingRolls) {
      if (!roll.startsWith(prefix)) continue;
      final seq = int.tryParse(roll.substring(prefix.length)) ?? 0;
      if (seq > maxSeq) maxSeq = seq;
    }
    return '$prefix${(maxSeq + 1).toString().padLeft(3, '0')}';
  }

  /// Builds the CSV text for an export of [rows]. Pure function.
  static String buildExportCsv(List<Map<String, dynamic>> rows) {
    const header = [
      'roll_number',
      'full_name',
      'email',
      'course_id',
      'division_id',
      'semester_number',
      'guardian_name',
      'guardian_phone',
      'admission_status',
    ];
    final lines = <String>[header.join(',')];
    for (final row in rows) {
      lines.add(
        header
            .map((h) => _csvCell(row[h]?.toString() ?? ''))
            .join(','),
      );
    }
    return lines.join('\n');
  }

  static String _csvCell(String value) {
    if (value.contains(',') || value.contains('"') || value.contains('\n')) {
      return '"${value.replaceAll('"', '""')}"';
    }
    return value;
  }

  /// Parses a CSV export back into row maps. Pure function; tolerant of
  /// quoted cells. Returns rows keyed by the header names.
  static List<Map<String, String>> parseImportCsv(String csvText) {
    final lines = const LineSplitter().convert(csvText.trim());
    if (lines.length < 2) return [];
    final header = _splitCsvLine(lines.first);
    final rows = <Map<String, String>>[];
    for (final line in lines.skip(1)) {
      if (line.trim().isEmpty) continue;
      final cells = _splitCsvLine(line);
      final row = <String, String>{};
      for (var i = 0; i < header.length && i < cells.length; i++) {
        row[header[i].trim()] = cells[i].trim();
      }
      rows.add(row);
    }
    return rows;
  }

  static List<String> _splitCsvLine(String line) {
    final cells = <String>[];
    final buf = StringBuffer();
    var inQuotes = false;
    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (ch == '"') {
        if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
          buf.write('"');
          i++;
        } else {
          inQuotes = !inQuotes;
        }
      } else if (ch == ',' && !inQuotes) {
        cells.add(buf.toString());
        buf.clear();
      } else {
        buf.write(ch);
      }
    }
    cells.add(buf.toString());
    return cells;
  }

  /// Attendance % for one student from raw attendance rows. Pure.
  static double? attendancePercent(
    String studentId,
    List<Map<String, dynamic>> records,
  ) {
    final mine = records.where((r) => r['student_id'] == studentId).toList();
    if (mine.isEmpty) return null;
    final present = mine.where((r) => r['status'] == 'present').length;
    return present * 100 / mine.length;
  }
}
