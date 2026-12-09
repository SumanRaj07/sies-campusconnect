import '../models/models.dart';
import 'audit_service.dart';
import 'database_service.dart';
import 'notification_service.dart';

/// Session types for a lecture row (`lecture_schedules.session_type`,
/// added by migration 0002; missing value means a plain lecture).
class SessionType {
  static const String lecture = 'lecture';
  static const String practical = 'practical';
  static const String lab = 'lab';

  static const List<String> all = [lecture, practical, lab];

  static String label(String value) {
    switch (value) {
      case practical:
        return 'Practical';
      case lab:
        return 'Lab';
      default:
        return 'Lecture';
    }
  }
}

/// Lecture scheduling: create / edit / cancel / reschedule, with
/// conflict detection for teacher, classroom AND division.
class TimetableService {
  TimetableService._();
  static final TimetableService instance = TimetableService._();

  DatabaseService get _db => DatabaseService.instance;
  AuditService get _audit => AuditService.instance;
  NotificationService get _notifications => NotificationService.instance;

  // ------------------------------------------------------------------
  // Pure helpers (unit-tested, no database access)
  // ------------------------------------------------------------------

  /// True when two `HH:MM` time ranges overlap.
  static bool overlaps(
    String startA,
    String endA,
    String startB,
    String endB,
  ) {
    return startA.compareTo(endB) < 0 && startB.compareTo(endA) < 0;
  }

  /// Conflict descriptions for [candidate] against [existing] lectures
  /// on the same day of week. A lecture conflicts when its time overlaps
  /// another lecture with the same teacher, the same classroom, or the
  /// same division. Cancelled lectures never conflict. [excludeId]
  /// skips the lecture being edited.
  static List<String> findConflicts(
    List<Map<String, dynamic>> existing,
    Map<String, dynamic> candidate, {
    String? excludeId,
  }) {
    final conflicts = <String>[];
    final day = candidate['day_of_week'];
    final start = candidate['start_time'] as String? ?? '';
    final end = candidate['end_time'] as String? ?? '';
    if (start.isEmpty || end.isEmpty) return conflicts;
    for (final row in existing) {
      if (excludeId != null && row['id'] == excludeId) continue;
      if (row['status'] == 'cancelled') continue;
      if (row['day_of_week'] != day) continue;
      final otherStart = row['start_time'] as String? ?? '';
      final otherEnd = row['end_time'] as String? ?? '';
      if (!overlaps(start, end, otherStart, otherEnd)) continue;
      final slot = '$otherStart–$otherEnd';
      if (row['teacher_id'] == candidate['teacher_id']) {
        conflicts.add('Teacher already has a lecture at $slot that day.');
      }
      final room = candidate['classroom_id'];
      if (room != null &&
          room != '' &&
          row['classroom_id'] == room) {
        conflicts.add('Classroom is already booked at $slot that day.');
      }
      if (row['division_id'] == candidate['division_id']) {
        conflicts.add('Division already has a lecture at $slot that day.');
      }
    }
    return conflicts;
  }

  /// Weekday name for [DateTime.weekday] (1 = Monday).
  static String weekdayName(int weekday) {
    const names = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    return names[(weekday - 1) % 7];
  }

  /// `HH:MM` from a [DateTime] or a `HH:MM` string passthrough.
  static String timeKey(DateTime time) {
    final h = time.hour.toString().padLeft(2, '0');
    final m = time.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  // ------------------------------------------------------------------
  // Reads
  // ------------------------------------------------------------------

  Future<List<Map<String, dynamic>>> lectures({
    String? divisionId,
    String? teacherId,
    int? dayOfWeek,
    String? semesterId,
  }) async {
    final rows = await _db.fetchAll(
      'lecture_schedules',
      orderBy: 'day_of_week',
    );
    return rows.where((r) {
      if (divisionId != null && r['division_id'] != divisionId) {
        return false;
      }
      if (teacherId != null && r['teacher_id'] != teacherId) return false;
      if (dayOfWeek != null && r['day_of_week'] != dayOfWeek) return false;
      if (semesterId != null && r['semester_id'] != semesterId) {
        return false;
      }
      return true;
    }).toList();
  }

  /// Active (non-cancelled) lectures for one calendar date, expanding
  /// the weekly pattern onto the date's weekday.
  Future<List<Map<String, dynamic>>> lecturesForDate(
    DateTime date, {
    String? divisionId,
    String? teacherId,
  }) async {
    final rows = await lectures(
      divisionId: divisionId,
      teacherId: teacherId,
      dayOfWeek: date.weekday,
    );
    return rows.where((r) => r['status'] != 'cancelled').toList();
  }

  /// One entry per lecture occurrence in [month], expanding the weekly
  /// pattern onto real dates. Each entry is the lecture row plus a
  /// `date` (`yyyy-MM-dd`) key.
  Future<List<Map<String, dynamic>>> lecturesForMonth(
    DateTime month, {
    String? divisionId,
    String? teacherId,
  }) async {
    final rows = await lectures(divisionId: divisionId, teacherId: teacherId);
    final first = DateTime(month.year, month.month, 1);
    final last = DateTime(month.year, month.month + 1, 0);
    final result = <Map<String, dynamic>>[];
    for (var day = first;
        !day.isAfter(last);
        day = day.add(const Duration(days: 1))) {
      for (final row in rows) {
        if (row['status'] == 'cancelled') continue;
        if (row['day_of_week'] != day.weekday) continue;
        result.add({
          ...row,
          'date':
              '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}',
        });
      }
    }
    result.sort((a, b) {
      final byDate = (a['date'] as String).compareTo(b['date'] as String);
      if (byDate != 0) return byDate;
      return (a['start_time'] as String).compareTo(b['start_time'] as String);
    });
    return result;
  }

  Future<List<Map<String, dynamic>>> classrooms() {
    return _db.fetchAll('classrooms', orderBy: 'name');
  }

  /// Finds a classroom by name, creating it when it does not exist yet
  /// (the seed data has no classroom rows). Returns its id.
  Future<String> classroomIdForName(String name) async {
    final clean = name.trim();
    if (clean.isEmpty) throw StateError('Classroom name is required.');
    final existing = await _db.fetchAll(
      'classrooms',
      equals: {'name': clean},
      limit: 1,
    );
    if (existing.isNotEmpty) return existing.first['id'] as String;
    final created = await _db.insert('classrooms', {'name': clean});
    return created['id'] as String;
  }

  // ------------------------------------------------------------------
  // Writes
  // ------------------------------------------------------------------

  /// Creates a lecture. Throws [StateError] when the time range is
  /// invalid or when a teacher / classroom / division conflict exists —
  /// conflicting lectures are blocked, never saved.
  Future<Map<String, dynamic>> createLecture({
    required User createdBy,
    required String subjectId,
    required String teacherId,
    required String divisionId,
    required String classroomName,
    required int dayOfWeek,
    required String startTime,
    required String endTime,
    String sessionType = SessionType.lecture,
    String? academicYearId,
    String? semesterId,
  }) async {
    if (endTime.compareTo(startTime) <= 0) {
      throw StateError('End time must be after start time.');
    }
    if (!SessionType.all.contains(sessionType)) {
      throw StateError('Unknown session type: $sessionType.');
    }
    final classroomId = await classroomIdForName(classroomName);
    final candidate = {
      'subject_id': subjectId,
      'teacher_id': teacherId,
      'division_id': divisionId,
      'classroom_id': classroomId,
      'day_of_week': dayOfWeek,
      'start_time': startTime,
      'end_time': endTime,
      'session_type': sessionType,
      'status': 'active',
      'academic_year_id': academicYearId,
      'semester_id': semesterId,
    };
    final existing = await lectures();
    final conflicts = findConflicts(existing, candidate);
    if (conflicts.isNotEmpty) {
      throw StateError(conflicts.join('\n'));
    }
    final saved = await _db.insert('lecture_schedules', candidate);
    await _audit.logChange(
      user: createdBy,
      recordType: 'lecture_schedules',
      recordId: saved['id'] as String,
      action: 'create',
      newValue: candidate,
    );
    await _notifyLectureChange(
      saved,
      title: 'New lecture scheduled',
      body:
          'A new ${SessionType.label(sessionType).toLowerCase()} has been '
          'scheduled on ${weekdayName(dayOfWeek)} $startTime–$endTime.',
    );
    return saved;
  }

  /// Updates a lecture (edit / reschedule). Conflict-checked against
  /// every other lecture; throws [StateError] on conflict.
  Future<Map<String, dynamic>> updateLecture({
    required User updatedBy,
    required String lectureId,
    required Map<String, dynamic> changes,
    String? reason,
  }) async {
    final current = await _db.fetchById('lecture_schedules', lectureId);
    if (current == null) {
      throw StateError('Lecture not found.');
    }
    final candidate = {...current, ...changes};
    if ((candidate['end_time'] as String).compareTo(
          candidate['start_time'] as String,
        ) <=
        0) {
      throw StateError('End time must be after start time.');
    }
    final existing = await lectures();
    final conflicts = findConflicts(existing, candidate, excludeId: lectureId);
    if (conflicts.isNotEmpty) {
      throw StateError(conflicts.join('\n'));
    }
    final saved = await _db.update('lecture_schedules', lectureId, changes);
    await _audit.logChange(
      user: updatedBy,
      recordType: 'lecture_schedules',
      recordId: lectureId,
      action: 'update',
      oldValue: current,
      newValue: saved,
      reason: reason,
    );
    await _notifyLectureChange(
      saved,
      title: 'Lecture updated',
      body:
          'A lecture on ${weekdayName(saved['day_of_week'] as int)} '
          '${saved['start_time']}–${saved['end_time']} was updated.',
    );
    return saved;
  }

  /// Cancels a lecture: marks it cancelled (row + audit trail kept),
  /// and notifies the teacher and the division's students.
  Future<void> cancelLecture({
    required User cancelledBy,
    required String lectureId,
    String? reason,
  }) async {
    final current = await _db.fetchById('lecture_schedules', lectureId);
    if (current == null) {
      throw StateError('Lecture not found.');
    }
    final saved = await _db.update('lecture_schedules', lectureId, {
      'status': 'cancelled',
    });
    await _audit.logChange(
      user: cancelledBy,
      recordType: 'lecture_schedules',
      recordId: lectureId,
      action: 'cancel',
      oldValue: {'status': current['status'] ?? 'active'},
      newValue: {'status': 'cancelled'},
      reason: reason,
    );
    await _notifyLectureChange(
      saved,
      title: 'Lecture cancelled',
      body:
          'The lecture on ${weekdayName(saved['day_of_week'] as int)} '
          '${saved['start_time']}–${saved['end_time']} has been cancelled.'
          '${reason != null && reason.isNotEmpty ? ' Reason: $reason' : ''}',
    );
  }

  /// Notifies the lecture's teacher and every student of its division.
  Future<void> _notifyLectureChange(
    Map<String, dynamic> lecture, {
    required String title,
    required String body,
  }) async {
    final lectureId = lecture['id'] as String;
    final teacherId = lecture['teacher_id'] as String?;
    if (teacherId != null) {
      final teacher = await _db.fetchById('teachers', teacherId);
      final userId = teacher?['user_id'] as String?;
      if (userId != null) {
        await _notifications.send(
          userId: userId,
          title: title,
          body: body,
          module: 'timetable',
          recordId: lectureId,
        );
      }
    }
    final divisionId = lecture['division_id'] as String?;
    if (divisionId != null) {
      final students = await _db.fetchAll(
        'students',
        equals: {'division_id': divisionId},
      );
      for (final student in students) {
        final userId = student['user_id'] as String?;
        if (userId == null) continue;
        await _notifications.send(
          userId: userId,
          title: title,
          body: body,
          module: 'timetable',
          recordId: lectureId,
        );
      }
    }
  }
}
