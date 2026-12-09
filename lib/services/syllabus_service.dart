import '../models/models.dart';
import 'audit_service.dart';
import 'database_service.dart';

/// Syllabus progress statuses (`syllabus_progress.status`).
class SyllabusTopicStatus {
  static const String pending = 'pending';
  static const String inProgress = 'in_progress';
  static const String completed = 'completed';

  static const List<String> all = [pending, inProgress, completed];

  static String label(String status) {
    switch (status) {
      case inProgress:
        return 'In Progress';
      case completed:
        return 'Completed';
      default:
        return 'Pending';
    }
  }
}

/// Syllabus tracker: units / chapters / topics per subject, teacher
/// assignments, targets (planned hours) and completion percentages.
class SyllabusService {
  SyllabusService._();
  static final SyllabusService instance = SyllabusService._();

  DatabaseService get _db => DatabaseService.instance;
  AuditService get _audit => AuditService.instance;

  // ------------------------------------------------------------------
  // Pure helpers (unit-tested, no database access)
  // ------------------------------------------------------------------

  /// Completion % = completed topics / total topics * 100.
  /// Returns 0 when there are no topics.
  static double completion(List<Map<String, dynamic>> progressRows) {
    if (progressRows.isEmpty) return 0;
    final done = progressRows
        .where((r) => r['status'] == SyllabusTopicStatus.completed)
        .length;
    return done / progressRows.length * 100;
  }

  /// Completion % from topic ids + the progress rows that cover them.
  /// Topics with no progress row count as pending.
  static double completionForTopics(
    List<String> topicIds,
    List<Map<String, dynamic>> progressRows,
  ) {
    if (topicIds.isEmpty) return 0;
    final byTopic = {
      for (final r in progressRows) r['topic_id'] as String: r,
    };
    var done = 0;
    for (final id in topicIds) {
      if (byTopic[id]?['status'] == SyllabusTopicStatus.completed) done++;
    }
    return done / topicIds.length * 100;
  }

  // ------------------------------------------------------------------
  // Subjects / units / topics
  // ------------------------------------------------------------------

  Future<List<Map<String, dynamic>>> subjects({
    String? courseId,
    int? semesterNumber,
  }) async {
    final rows = await _db.fetchAll('subjects', orderBy: 'code');
    return rows.where((r) {
      if (courseId != null && r['course_id'] != courseId) return false;
      if (semesterNumber != null && r['semester_number'] != semesterNumber) {
        return false;
      }
      return true;
    }).toList();
  }

  Future<List<Map<String, dynamic>>> unitsForSubject(String subjectId) {
    return _db.fetchAll(
      'syllabus_units',
      equals: {'subject_id': subjectId},
      orderBy: 'unit_number',
    );
  }

  Future<List<Map<String, dynamic>>> topicsForUnit(String unitId) {
    return _db.fetchAll(
      'syllabus_topics',
      equals: {'unit_id': unitId},
      orderBy: 'topic_number',
    );
  }

  /// All topics of a subject, in unit order then topic order.
  Future<List<Map<String, dynamic>>> topicsForSubject(
    String subjectId,
  ) async {
    final units = await unitsForSubject(subjectId);
    final topics = <Map<String, dynamic>>[];
    for (final unit in units) {
      final unitTopics = await topicsForUnit(unit['id'] as String);
      for (final t in unitTopics) {
        topics.add({...t, 'unit_title': unit['title']});
      }
    }
    return topics;
  }

  Future<Map<String, dynamic>> createUnit({
    required User createdBy,
    required String subjectId,
    required String title,
    required int unitNumber,
  }) async {
    if (title.trim().isEmpty) {
      throw StateError('Unit title is required.');
    }
    final existing = await _db.fetchAll(
      'syllabus_units',
      equals: {'subject_id': subjectId, 'unit_number': unitNumber},
      limit: 1,
    );
    if (existing.isNotEmpty) {
      throw StateError('Unit $unitNumber already exists for this subject.');
    }
    final saved = await _db.insert('syllabus_units', {
      'subject_id': subjectId,
      'title': title.trim(),
      'unit_number': unitNumber,
    });
    await _audit.logChange(
      user: createdBy,
      recordType: 'syllabus_units',
      recordId: saved['id'] as String,
      action: 'create',
      newValue: saved,
    );
    return saved;
  }

  Future<Map<String, dynamic>> createTopic({
    required User createdBy,
    required String unitId,
    required String title,
    required int topicNumber,
    double plannedHours = 0,
  }) async {
    if (title.trim().isEmpty) {
      throw StateError('Topic title is required.');
    }
    if (plannedHours < 0) {
      throw StateError('Planned hours cannot be negative.');
    }
    final existing = await _db.fetchAll(
      'syllabus_topics',
      equals: {'unit_id': unitId, 'topic_number': topicNumber},
      limit: 1,
    );
    if (existing.isNotEmpty) {
      throw StateError('Topic $topicNumber already exists in this unit.');
    }
    final saved = await _db.insert('syllabus_topics', {
      'unit_id': unitId,
      'title': title.trim(),
      'topic_number': topicNumber,
      'planned_hours': plannedHours,
    });
    await _audit.logChange(
      user: createdBy,
      recordType: 'syllabus_topics',
      recordId: saved['id'] as String,
      action: 'create',
      newValue: saved,
    );
    return saved;
  }

  Future<void> deleteUnit({
    required User deletedBy,
    required String unitId,
  }) async {
    final unit = await _db.fetchById('syllabus_units', unitId);
    if (unit == null) throw StateError('Unit not found.');
    final topics = await topicsForUnit(unitId);
    for (final topic in topics) {
      await _db.delete('syllabus_topics', topic['id'] as String);
    }
    await _db.delete('syllabus_units', unitId);
    await _audit.logChange(
      user: deletedBy,
      recordType: 'syllabus_units',
      recordId: unitId,
      action: 'delete',
      oldValue: unit,
    );
  }

  Future<void> deleteTopic({
    required User deletedBy,
    required String topicId,
  }) async {
    final topic = await _db.fetchById('syllabus_topics', topicId);
    if (topic == null) throw StateError('Topic not found.');
    await _db.delete('syllabus_topics', topicId);
    await _audit.logChange(
      user: deletedBy,
      recordType: 'syllabus_topics',
      recordId: topicId,
      action: 'delete',
      oldValue: topic,
    );
  }

  // ------------------------------------------------------------------
  // Progress
  // ------------------------------------------------------------------

  Future<List<Map<String, dynamic>>> progressRows({
    String? topicId,
    String? teacherId,
    String? divisionId,
  }) async {
    final rows = await _db.fetchAll('syllabus_progress');
    return rows.where((r) {
      if (topicId != null && r['topic_id'] != topicId) return false;
      if (teacherId != null && r['teacher_id'] != teacherId) return false;
      if (divisionId != null && r['division_id'] != divisionId) {
        return false;
      }
      return true;
    }).toList();
  }

  /// Records a topic's status for one teacher + division (insert or
  /// update — the table is unique on topic + teacher + division).
  Future<Map<String, dynamic>> setTopicStatus({
    required User updatedBy,
    required String topicId,
    required String teacherId,
    required String divisionId,
    required String status,
    String? notes,
  }) async {
    if (!SyllabusTopicStatus.all.contains(status)) {
      throw StateError('Unknown topic status: $status.');
    }
    final existing = await progressRows(
      topicId: topicId,
      teacherId: teacherId,
      divisionId: divisionId,
    );
    final changes = {
      'status': status,
      'notes': notes,
      'completed_at': status == SyllabusTopicStatus.completed
          ? DateTime.now().toIso8601String()
          : null,
    };
    if (existing.isEmpty) {
      final saved = await _db.insert('syllabus_progress', {
        'topic_id': topicId,
        'teacher_id': teacherId,
        'division_id': divisionId,
        ...changes,
      });
      await _audit.logChange(
        user: updatedBy,
        recordType: 'syllabus_progress',
        recordId: saved['id'] as String,
        action: 'create',
        newValue: saved,
      );
      return saved;
    }
    final row = existing.first;
    final saved = await _db.update(
      'syllabus_progress',
      row['id'] as String,
      changes,
    );
    await _audit.logChange(
      user: updatedBy,
      recordType: 'syllabus_progress',
      recordId: row['id'] as String,
      action: 'update',
      oldValue: {'status': row['status']},
      newValue: {'status': status},
    );
    return saved;
  }

  /// Completion % for one subject, optionally for one teacher and/or
  /// division. Topics with no progress row count as pending.
  Future<double> completionForSubject(
    String subjectId, {
    String? teacherId,
    String? divisionId,
  }) async {
    final topics = await topicsForSubject(subjectId);
    if (topics.isEmpty) return 0;
    final progress = await progressRows(
      teacherId: teacherId,
      divisionId: divisionId,
    );
    return completionForTopics(
      topics.map((t) => t['id'] as String).toList(),
      progress,
    );
  }

  /// Completion % per subject for a department (subjects of the
  /// department's courses), keyed by subject id.
  Future<Map<String, double>> completionByDepartment(
    String departmentId,
  ) async {
    final courses = await _db.fetchAll(
      'courses',
      equals: {'department_id': departmentId},
    );
    final courseIds = courses.map((c) => c['id'] as String).toSet();
    final allSubjects = await _db.fetchAll('subjects');
    final result = <String, double>{};
    for (final subject in allSubjects) {
      if (!courseIds.contains(subject['course_id'])) continue;
      result[subject['id'] as String] =
          await completionForSubject(subject['id'] as String);
    }
    return result;
  }

  /// Completion % per subject for one teacher, keyed by subject id.
  Future<Map<String, double>> completionByTeacher(String teacherId) async {
    final assignments = await assignmentsForTeacher(teacherId);
    final subjectIds = assignments
        .map((a) => a['subject_id'] as String)
        .toSet();
    final result = <String, double>{};
    for (final subjectId in subjectIds) {
      result[subjectId] = await completionForSubject(
        subjectId,
        teacherId: teacherId,
      );
    }
    return result;
  }

  // ------------------------------------------------------------------
  // Teacher assignments
  // ------------------------------------------------------------------

  Future<List<Map<String, dynamic>>> assignmentsForTeacher(
    String teacherId,
  ) {
    return _db.fetchAll(
      'teacher_assignments',
      equals: {'teacher_id': teacherId},
    );
  }

  Future<List<Map<String, dynamic>>> assignmentsForSubject(
    String subjectId,
  ) {
    return _db.fetchAll(
      'teacher_assignments',
      equals: {'subject_id': subjectId},
    );
  }

  Future<Map<String, dynamic>> assignSubject({
    required User assignedBy,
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
        'academic_year_id': academicYearId,
      },
      limit: 1,
    );
    if (existing.isNotEmpty) {
      throw StateError('This subject is already assigned to this teacher.');
    }
    final saved = await _db.insert('teacher_assignments', {
      'teacher_id': teacherId,
      'subject_id': subjectId,
      'division_id': divisionId,
      'academic_year_id': academicYearId,
    });
    await _audit.logChange(
      user: assignedBy,
      recordType: 'teacher_assignments',
      recordId: saved['id'] as String,
      action: 'create',
      newValue: saved,
    );
    return saved;
  }

  Future<void> unassignSubject({
    required User removedBy,
    required String assignmentId,
  }) async {
    final row = await _db.fetchById('teacher_assignments', assignmentId);
    if (row == null) throw StateError('Assignment not found.');
    await _db.delete('teacher_assignments', assignmentId);
    await _audit.logChange(
      user: removedBy,
      recordType: 'teacher_assignments',
      recordId: assignmentId,
      action: 'delete',
      oldValue: row,
    );
  }
}
