import 'package:csv/csv.dart';

import '../models/models.dart';
import 'audit_service.dart';
import 'database_service.dart';

/// Logbook entry status (`faculty_logbooks.status`, migration 0002):
/// `pending` -> `verified` (HOD) -> `reviewed` (Principal).
class LogbookStatus {
  static const String pending = 'pending';
  static const String verified = 'verified';
  static const String reviewed = 'reviewed';

  static const List<String> all = [pending, verified, reviewed];

  static String label(String status) {
    switch (status) {
      case verified:
        return 'Verified by HOD';
      case reviewed:
        return 'Reviewed by Principal';
      default:
        return 'Pending verification';
    }
  }
}

/// Activity types recorded in a logbook entry
/// (`faculty_logbooks.activity_type`, migration 0002).
class LogbookActivity {
  static const String lecture = 'lecture';
  static const String practical = 'practical';
  static const String activity = 'activity';

  static const List<String> all = [lecture, practical, activity];

  static String label(String value) {
    switch (value) {
      case practical:
        return 'Practical Session';
      case activity:
        return 'Academic Activity';
      default:
        return 'Lecture';
    }
  }
}

/// Faculty logbook: daily lecture records (topics taught, classes
/// conducted, practical sessions, academic activities, remarks), with
/// HOD verification and Principal review.
class LogbookService {
  LogbookService._();
  static final LogbookService instance = LogbookService._();

  DatabaseService get _db => DatabaseService.instance;
  AuditService get _audit => AuditService.instance;

  /// `yyyy-MM-dd` key used by the `faculty_logbooks.date` column.
  static String dateKey(DateTime date) {
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '${date.year}-$m-$d';
  }

  /// CSV text for logbook rows (maps with keys date, teacher_name,
  /// topic_covered, activity_type, status, remarks).
  static String toCsv(List<Map<String, dynamic>> rows) {
    const headers = [
      'Date',
      'Teacher',
      'Topic Covered',
      'Activity',
      'Status',
      'Remarks',
    ];
    final data = <List<dynamic>>[headers];
    for (final r in rows) {
      data.add([
        r['date'] ?? '',
        r['teacher_name'] ?? '',
        r['topic_covered'] ?? '',
        LogbookActivity.label('${r['activity_type'] ?? 'lecture'}'),
        LogbookStatus.label('${r['status'] ?? 'pending'}'),
        r['remarks'] ?? '',
      ]);
    }
    return const ListToCsvConverter().convert(data);
  }

  Future<List<Map<String, dynamic>>> entries({
    String? teacherId,
    String? status,
    DateTime? from,
    DateTime? to,
  }) async {
    final rows = await _db.fetchAll(
      'faculty_logbooks',
      orderBy: 'date',
      ascending: false,
    );
    return rows.where((r) {
      if (teacherId != null && r['teacher_id'] != teacherId) return false;
      if (status != null &&
          (r['status'] as String? ?? LogbookStatus.pending) != status) {
        return false;
      }
      final date = r['date'] as String? ?? '';
      if (from != null && date.compareTo(dateKey(from)) < 0) return false;
      if (to != null && date.compareTo(dateKey(to)) > 0) return false;
      return true;
    }).toList();
  }

  Future<Map<String, dynamic>> createEntry({
    required User createdBy,
    required String teacherId,
    required DateTime date,
    String? lectureScheduleId,
    String? topicCovered,
    String activityType = LogbookActivity.lecture,
    String? remarks,
  }) async {
    if (!LogbookActivity.all.contains(activityType)) {
      throw StateError('Unknown activity type: $activityType.');
    }
    if ((topicCovered ?? '').trim().isEmpty && (remarks ?? '').trim().isEmpty) {
      throw StateError(
        'Enter the topic covered or remarks for this logbook entry.',
      );
    }
    final existing = await _db.fetchAll(
      'faculty_logbooks',
      equals: {
        'teacher_id': teacherId,
        'date': dateKey(date),
        'lecture_schedule_id': lectureScheduleId,
      },
      limit: 1,
    );
    if (existing.isNotEmpty) {
      throw StateError(
        'A logbook entry already exists for this lecture on this date.',
      );
    }
    final saved = await _db.insert('faculty_logbooks', {
      'teacher_id': teacherId,
      'date': dateKey(date),
      'lecture_schedule_id': lectureScheduleId,
      'topic_covered': topicCovered?.trim(),
      'activity_type': activityType,
      'remarks': remarks?.trim(),
      'status': LogbookStatus.pending,
    });
    await _audit.logChange(
      user: createdBy,
      recordType: 'faculty_logbooks',
      recordId: saved['id'] as String,
      action: 'create',
      newValue: saved,
    );
    return saved;
  }

  Future<Map<String, dynamic>> updateEntry({
    required User updatedBy,
    required String entryId,
    required Map<String, dynamic> changes,
  }) async {
    final current = await _db.fetchById('faculty_logbooks', entryId);
    if (current == null) throw StateError('Logbook entry not found.');
    if ((current['status'] as String? ?? LogbookStatus.pending) !=
        LogbookStatus.pending) {
      throw StateError(
        'Verified or reviewed entries cannot be edited. Ask the HOD to '
        'reopen it.',
      );
    }
    final saved = await _db.update('faculty_logbooks', entryId, changes);
    await _audit.logChange(
      user: updatedBy,
      recordType: 'faculty_logbooks',
      recordId: entryId,
      action: 'update',
      oldValue: current,
      newValue: saved,
    );
    return saved;
  }

  Future<void> deleteEntry({
    required User deletedBy,
    required String entryId,
  }) async {
    final current = await _db.fetchById('faculty_logbooks', entryId);
    if (current == null) throw StateError('Logbook entry not found.');
    await _db.delete('faculty_logbooks', entryId);
    await _audit.logChange(
      user: deletedBy,
      recordType: 'faculty_logbooks',
      recordId: entryId,
      action: 'delete',
      oldValue: current,
    );
  }

  /// HOD verification. Only the HOD of the teacher's department (or the
  /// Principal) may verify, and only a pending entry.
  Future<void> verifyEntry({
    required User verifiedBy,
    required String entryId,
  }) async {
    final entry = await _db.fetchById('faculty_logbooks', entryId);
    if (entry == null) throw StateError('Logbook entry not found.');
    if ((entry['status'] as String? ?? LogbookStatus.pending) !=
        LogbookStatus.pending) {
      throw StateError('Only a pending entry can be verified.');
    }
    if (verifiedBy.role == AppRole.hod) {
      // Fail closed: no department on the HOD account means no scope.
      final deptId = verifiedBy.departmentId;
      if (deptId == null) {
        throw StateError(
          'Your account is not assigned to a department. '
          'Contact the administrator.',
        );
      }
      final teacher = await _db.fetchById(
        'teachers',
        entry['teacher_id'] as String,
      );
      if (teacher?['department_id'] != deptId) {
        throw StateError(
          'HODs can only verify logbooks of their own department.',
        );
      }
    } else if (verifiedBy.role != AppRole.principal) {
      throw StateError('Only the HOD or Principal can verify a logbook.');
    }
    await _db.update('faculty_logbooks', entryId, {
      'status': LogbookStatus.verified,
      'reviewed_by': verifiedBy.id,
      'reviewed_at': DateTime.now().toIso8601String(),
    });
    await _audit.logChange(
      user: verifiedBy,
      recordType: 'faculty_logbooks',
      recordId: entryId,
      action: 'verify',
      oldValue: {'status': LogbookStatus.pending},
      newValue: {'status': LogbookStatus.verified},
    );
  }

  /// Principal review of a verified entry.
  Future<void> reviewEntry({
    required User reviewedBy,
    required String entryId,
  }) async {
    if (reviewedBy.role != AppRole.principal) {
      throw StateError('Only the Principal can review a logbook.');
    }
    final entry = await _db.fetchById('faculty_logbooks', entryId);
    if (entry == null) throw StateError('Logbook entry not found.');
    if ((entry['status'] as String? ?? LogbookStatus.pending) !=
        LogbookStatus.verified) {
      throw StateError('Only a verified entry can be reviewed.');
    }
    await _db.update('faculty_logbooks', entryId, {
      'status': LogbookStatus.reviewed,
      'reviewed_by': reviewedBy.id,
      'reviewed_at': DateTime.now().toIso8601String(),
    });
    await _audit.logChange(
      user: reviewedBy,
      recordType: 'faculty_logbooks',
      recordId: entryId,
      action: 'review',
      oldValue: {'status': LogbookStatus.verified},
      newValue: {'status': LogbookStatus.reviewed},
    );
  }
}
