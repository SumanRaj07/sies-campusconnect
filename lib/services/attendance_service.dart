import 'package:csv/csv.dart';

import '../models/models.dart';
import 'audit_service.dart';
import 'auth_service.dart';
import 'database_service.dart';
import 'notification_service.dart';

/// Attendance statuses. The database check constraint allows
/// present / absent / late / excused; the UI label "On Leave" maps to
/// the stored value `excused`.
class AttendanceStatus {
  static const String present = 'present';
  static const String absent = 'absent';
  static const String late = 'late';
  static const String excused = 'excused';

  static const List<String> all = [present, absent, late, excused];

  static String label(String status) {
    switch (status) {
      case present:
        return 'Present';
      case absent:
        return 'Absent';
      case late:
        return 'Late';
      case excused:
        return 'On Leave';
      default:
        return status;
    }
  }
}

/// Attendance: marking, locking, percentages, corrections, alerts.
///
/// Data lives in `attendance_sessions` (one row per lecture + date) and
/// `attendance_records` (one row per student per session). A session
/// whose status is `completed` is locked — no further marking is allowed
/// and a second submission for the same lecture + date is rejected.
class AttendanceService {
  AttendanceService._();
  static final AttendanceService instance = AttendanceService._();

  DatabaseService get _db => DatabaseService.instance;
  AuditService get _audit => AuditService.instance;
  NotificationService get _notifications => NotificationService.instance;

  /// `yyyy-MM-dd` key used by the `attendance_sessions.date` column.
  static String dateKey(DateTime date) {
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '${date.year}-$m-$d';
  }

  // ------------------------------------------------------------------
  // Pure helpers (unit-tested, no database access)
  // ------------------------------------------------------------------

  /// Attendance % from [records].
  ///
  /// `present` and `late` count as attended. `excused` (On Leave) is
  /// excluded from the denominator so approved leave does not drag the
  /// percentage down. Returns 0 when there is nothing to count.
  static double percentage(List<Map<String, dynamic>> records) {
    var attended = 0;
    var counted = 0;
    for (final r in records) {
      final status = r['status'] as String? ?? '';
      if (status == AttendanceStatus.excused) continue;
      counted++;
      if (status == AttendanceStatus.present ||
          status == AttendanceStatus.late) {
        attended++;
      }
    }
    if (counted == 0) return 0;
    return attended / counted * 100;
  }

  /// True when [pct] is below the college's 75% alert threshold.
  static bool isLow(double pct) => pct < 75;

  /// CSV text for attendance rows. [rows] are maps with keys
  /// date, student_name, roll_number, subject, status, marked_by,
  /// marked_at — the caller joins the display values.
  static String toCsv(List<Map<String, dynamic>> rows) {
    const headers = [
      'Date',
      'Student',
      'Roll Number',
      'Subject',
      'Status',
      'Marked By',
      'Marked At',
    ];
    final data = <List<dynamic>>[headers];
    for (final r in rows) {
      data.add([
        r['date'] ?? '',
        r['student_name'] ?? '',
        r['roll_number'] ?? '',
        r['subject'] ?? '',
        AttendanceStatus.label('${r['status'] ?? ''}'),
        r['marked_by'] ?? '',
        r['marked_at'] ?? '',
      ]);
    }
    return const ListToCsvConverter().convert(data);
  }

  // ------------------------------------------------------------------
  // Sessions
  // ------------------------------------------------------------------

  Future<Map<String, dynamic>?> findSession(
    String lectureScheduleId,
    DateTime date,
  ) async {
    final rows = await _db.fetchAll(
      'attendance_sessions',
      equals: {'lecture_schedule_id': lectureScheduleId, 'date': dateKey(date)},
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  Future<List<Map<String, dynamic>>> sessionsForLecture(
    String lectureScheduleId,
  ) {
    return _db.fetchAll(
      'attendance_sessions',
      equals: {'lecture_schedule_id': lectureScheduleId},
      orderBy: 'date',
      ascending: false,
    );
  }

  Future<List<Map<String, dynamic>>> allSessions() {
    return _db.fetchAll(
      'attendance_sessions',
      orderBy: 'date',
      ascending: false,
    );
  }

  // ------------------------------------------------------------------
  // Marking / submission
  // ------------------------------------------------------------------

  /// Submits attendance for one lecture on one date and locks the
  /// session (`status = completed`).
  ///
  /// Throws [StateError] when a completed session already exists for
  /// this lecture + date (duplicate submission), or when [marks] is
  /// empty. After saving, every student whose overall percentage in
  /// the division drops below 75% is notified, together with their
  /// parent (see [notifyLowAttendance]).
  Future<Map<String, dynamic>> submitAttendance({
    required User markedBy,
    required String lectureScheduleId,
    required DateTime date,
    required Map<String, String> marks,
  }) async {
    if (marks.isEmpty) {
      throw StateError('No students to mark for this lecture.');
    }
    final existing = await findSession(lectureScheduleId, date);
    if (existing != null && existing['status'] == 'completed') {
      throw StateError(
        'Attendance for this lecture on ${dateKey(date)} has already '
        'been submitted and locked.',
      );
    }
    final session =
        existing ??
        await _db.insert('attendance_sessions', {
          'lecture_schedule_id': lectureScheduleId,
          'date': dateKey(date),
          'status': 'scheduled',
        });
    final sessionId = session['id'] as String;
    final already = await recordsForSession(sessionId);
    final existingByStudent = {
      for (final r in already) r['student_id'] as String: r,
    };
    for (final entry in marks.entries) {
      final row = {
        'session_id': sessionId,
        'student_id': entry.key,
        'status': entry.value,
        'marked_by': markedBy.id,
        'marked_at': DateTime.now().toIso8601String(),
      };
      final prev = existingByStudent[entry.key];
      if (prev == null) {
        await _db.insert('attendance_records', row);
      } else {
        await _db.update('attendance_records', prev['id'] as String, row);
      }
    }
    final locked = await _db.update('attendance_sessions', sessionId, {
      'status': 'completed',
    });
    await _audit.logChange(
      user: markedBy,
      recordType: 'attendance_sessions',
      recordId: sessionId,
      action: 'submit',
      newValue: {
        'lecture_schedule_id': lectureScheduleId,
        'date': dateKey(date),
        'present': marks.values
            .where((s) => s == AttendanceStatus.present)
            .length,
        'absent': marks.values
            .where((s) => s == AttendanceStatus.absent)
            .length,
        'total': marks.length,
      },
    );
    // Low-attendance alerts, computed from real records.
    final lecture = await _db.fetchById('lecture_schedules', lectureScheduleId);
    final divisionId = lecture?['division_id'] as String?;
    if (divisionId != null) {
      final students = await _db.fetchAll(
        'students',
        equals: {'division_id': divisionId},
      );
      for (final student in students) {
        final pct = await percentageForStudent(
          student['id'] as String,
          divisionId: divisionId,
        );
        if (isLow(pct)) {
          await notifyLowAttendance(student, pct);
        }
      }
    }
    return locked;
  }

  /// Notifies a low-attendance student and their linked parent.
  Future<void> notifyLowAttendance(
    Map<String, dynamic> student,
    double pct,
  ) async {
    final studentId = student['id'] as String;
    final userId = student['user_id'] as String?;
    final title = 'Low attendance alert';
    final body =
        'Your attendance is ${pct.toStringAsFixed(1)}%, below the required '
        '75%. Please attend lectures regularly.';
    if (userId != null) {
      await _notifications.send(
        userId: userId,
        title: title,
        body: body,
        module: 'attendance',
        recordId: studentId,
      );
    }
    final parents = await _db.fetchAll(
      'parents',
      equals: {'student_id': studentId},
    );
    for (final parent in parents) {
      final parentUserId = parent['user_id'] as String?;
      if (parentUserId == null) continue;
      await _notifications.send(
        userId: parentUserId,
        title: title,
        body:
            'Your ward\'s attendance is ${pct.toStringAsFixed(1)}%, below '
            'the required 75%. Please ensure regular attendance.',
        module: 'attendance',
        recordId: studentId,
      );
    }
  }

  // ------------------------------------------------------------------
  // Reads / percentages
  // ------------------------------------------------------------------

  Future<List<Map<String, dynamic>>> recordsForSession(String sessionId) {
    return _db.fetchAll(
      'attendance_records',
      equals: {'session_id': sessionId},
      orderBy: 'created_at',
    );
  }

  Future<List<Map<String, dynamic>>> recordsForStudent(String studentId) {
    return _db.fetchAll(
      'attendance_records',
      equals: {'student_id': studentId},
      orderBy: 'marked_at',
      ascending: false,
    );
  }

  /// Overall attendance % for one student, optionally limited to one
  /// subject (via its lecture schedules) or one division.
  Future<double> percentageForStudent(
    String studentId, {
    String? subjectId,
    String? divisionId,
  }) async {
    var records = await recordsForStudent(studentId);
    if (subjectId != null || divisionId != null) {
      final sessions = await allSessions();
      final lectures = await _db.fetchAll('lecture_schedules');
      final lectureById = {for (final l in lectures) l['id'] as String: l};
      final wantedSessions = <String>{};
      for (final s in sessions) {
        final lecture = lectureById[s['lecture_schedule_id'] as String? ?? ''];
        if (lecture == null) continue;
        if (subjectId != null && lecture['subject_id'] != subjectId) {
          continue;
        }
        if (divisionId != null && lecture['division_id'] != divisionId) {
          continue;
        }
        wantedSessions.add(s['id'] as String);
      }
      records = records
          .where((r) => wantedSessions.contains(r['session_id']))
          .toList();
    }
    return percentage(records);
  }

  /// Per-student percentages for a division, keyed by student id.
  Future<Map<String, double>> percentagesForDivision(String divisionId) async {
    final students = await _db.fetchAll(
      'students',
      equals: {'division_id': divisionId},
    );
    final result = <String, double>{};
    for (final student in students) {
      result[student['id'] as String] = await percentageForStudent(
        student['id'] as String,
        divisionId: divisionId,
      );
    }
    return result;
  }

  /// Students in [divisionId] (or every division when null) whose
  /// attendance is below [threshold] (default 75%).
  Future<List<Map<String, dynamic>>> lowAttendanceStudents({
    String? divisionId,
    double threshold = 75,
  }) async {
    final students = divisionId == null
        ? await _db.fetchAll('students')
        : await _db.fetchAll('students', equals: {'division_id': divisionId});
    final result = <Map<String, dynamic>>[];
    for (final student in students) {
      final pct = await percentageForStudent(
        student['id'] as String,
        divisionId: divisionId,
      );
      if (pct < threshold) {
        result.add({...student, 'attendance_pct': pct});
      }
    }
    result.sort(
      (a, b) => (a['attendance_pct'] as double).compareTo(
        b['attendance_pct'] as double,
      ),
    );
    return result;
  }

  // ------------------------------------------------------------------
  // Corrections
  // ------------------------------------------------------------------

  /// A student or parent asks for one record to be corrected.
  Future<Map<String, dynamic>> requestCorrection({
    required User requestedBy,
    required String attendanceRecordId,
    required String requestedStatus,
    required String reason,
  }) async {
    if (reason.trim().isEmpty) {
      throw StateError('A reason is required for a correction request.');
    }
    if (!AttendanceStatus.all.contains(requestedStatus)) {
      throw StateError('Unknown attendance status: $requestedStatus.');
    }
    final row = await _db.insert('attendance_corrections', {
      'attendance_record_id': attendanceRecordId,
      'requested_by': requestedBy.id,
      'requested_status': requestedStatus,
      'reason': reason.trim(),
      'status': 'pending',
    });
    await _audit.logChange(
      user: requestedBy,
      recordType: 'attendance_corrections',
      recordId: row['id'] as String,
      action: 'create',
      newValue: {
        'attendance_record_id': attendanceRecordId,
        'requested_status': requestedStatus,
        'reason': reason.trim(),
      },
      approvalStatus: AuditApprovalStatus.pending,
    );
    return row;
  }

  /// Correction requests, newest first.
  ///
  /// Pass [viewer] to scope the list: principal/administrator see all,
  /// an HOD only their own department (empty when the HOD account has
  /// no department — fail closed), everyone else only requests they
  /// made themselves.
  Future<List<Map<String, dynamic>>> corrections({
    String? status,
    String? requestedBy,
    User? viewer,
  }) async {
    final equals = <String, dynamic>{};
    if (status != null) equals['status'] = status;
    if (requestedBy != null) equals['requested_by'] = requestedBy;
    final rows = await _db.fetchAll(
      'attendance_corrections',
      equals: equals.isEmpty ? null : equals,
      orderBy: 'created_at',
      ascending: false,
    );
    if (viewer == null || AuthService.canManage(viewer.role)) return rows;
    if (viewer.role == AppRole.hod) {
      final deptId = viewer.departmentId;
      if (deptId == null) return [];
      final scoped = <Map<String, dynamic>>[];
      for (final row in rows) {
        if (await _correctionDepartmentId(row) == deptId) scoped.add(row);
      }
      return scoped;
    }
    return rows.where((r) => r['requested_by'] == viewer.id).toList();
  }

  /// Department a correction belongs to, via record -> session ->
  /// lecture -> subject -> course. Null when any link is missing.
  Future<String?> _correctionDepartmentId(
    Map<String, dynamic> correction,
  ) async {
    final record = await _db.fetchById(
      'attendance_records',
      correction['attendance_record_id'] as String,
    );
    if (record == null) return null;
    final session = await _db.fetchById(
      'attendance_sessions',
      record['session_id'] as String,
    );
    if (session == null) return null;
    final lecture = await _db.fetchById(
      'lecture_schedules',
      session['lecture_schedule_id'] as String,
    );
    if (lecture == null) return null;
    final subject = await _db.fetchById(
      'subjects',
      lecture['subject_id'] as String,
    );
    if (subject == null) return null;
    final course = await _db.fetchById(
      'courses',
      subject['course_id'] as String,
    );
    return course?['department_id'] as String?;
  }

  /// Approves or rejects a pending correction. Approving updates the
  /// attendance record to the requested status and audits old → new.
  Future<void> reviewCorrection({
    required User reviewedBy,
    required String correctionId,
    required bool approve,
    String? reason,
  }) async {
    final correction = await _db.fetchById(
      'attendance_corrections',
      correctionId,
    );
    if (correction == null) {
      throw StateError('Correction request not found.');
    }
    if (correction['status'] != 'pending') {
      throw StateError('This correction request has already been reviewed.');
    }
    // Only the Principal/Administrator, or the HOD of the correction's
    // own department, may review. Fail closed when the HOD account
    // has no department.
    if (!AuthService.canManage(reviewedBy.role)) {
      if (reviewedBy.role != AppRole.hod) {
        throw StateError(
          'Only the HOD or Principal can review correction requests.',
        );
      }
      final deptId = AuthService.requireDepartmentId(reviewedBy);
      if (await _correctionDepartmentId(correction) != deptId) {
        throw StateError(
          'HODs can only review corrections from their own department.',
        );
      }
    }
    final recordId = correction['attendance_record_id'] as String;
    final record = await _db.fetchById('attendance_records', recordId);
    if (approve) {
      if (record == null) {
        throw StateError('The attendance record no longer exists.');
      }
      final oldStatus = record['status'] as String? ?? '';
      final newStatus = correction['requested_status'] as String;
      await _db.update('attendance_records', recordId, {'status': newStatus});
      await _audit.logChange(
        user: reviewedBy,
        recordType: 'attendance_records',
        recordId: recordId,
        action: 'correct',
        oldValue: {'status': oldStatus},
        newValue: {'status': newStatus},
        reason: correction['reason'] as String?,
      );
    }
    await _db.update('attendance_corrections', correctionId, {
      'status': approve ? 'approved' : 'rejected',
      'reviewed_by': reviewedBy.id,
      'reviewed_at': DateTime.now().toIso8601String(),
    });
    await _audit.logChange(
      user: reviewedBy,
      recordType: 'attendance_corrections',
      recordId: correctionId,
      action: approve ? 'approve' : 'reject',
      oldValue: {'status': 'pending'},
      newValue: {'status': approve ? 'approved' : 'rejected'},
      reason: reason,
    );
  }

  /// Principal-only correction of ANY attendance entry. The old value,
  /// new value, reason, editor and timestamp are all in the audit log.
  Future<void> principalCorrect({
    required User principal,
    required String recordId,
    required String newStatus,
    required String reason,
  }) async {
    if (principal.role != AppRole.principal) {
      throw StateError('Only the Principal can correct any entry.');
    }
    if (!AttendanceStatus.all.contains(newStatus)) {
      throw StateError('Unknown attendance status: $newStatus.');
    }
    if (reason.trim().isEmpty) {
      throw StateError('A reason is required for a correction.');
    }
    final record = await _db.fetchById('attendance_records', recordId);
    if (record == null) {
      throw StateError('Attendance record not found.');
    }
    final oldStatus = record['status'] as String? ?? '';
    await _db.update('attendance_records', recordId, {'status': newStatus});
    await _audit.logChange(
      user: principal,
      recordType: 'attendance_records',
      recordId: recordId,
      action: 'correct',
      oldValue: {'status': oldStatus},
      newValue: {'status': newStatus},
      reason: reason.trim(),
    );
  }
}
