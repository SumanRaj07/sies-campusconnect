import '../models/models.dart';
import 'audit_service.dart';
import 'database_service.dart';

/// College events: creation, publishing as notices, participant
/// registration, attendance, photos and participation certificates.
///
/// Visibility: published events are visible to every role; unpublished
/// (draft) events are visible only to staff. Registration is open to
/// students, teachers and parents; parents register for themselves,
/// not for their child.
///
/// Every write goes through [DatabaseService] and is recorded with
/// [AuditService.logChange].
class EventService {
  EventService._();
  static final EventService instance = EventService._();

  final DatabaseService _db = DatabaseService.instance;
  final AuditService _audit = AuditService.instance;

  // ------------------------------------------------------------------
  // Reads
  // ------------------------------------------------------------------

  /// Events visible to [user]: staff see drafts too, students and
  /// parents only published events. Newest first.
  Future<List<Map<String, dynamic>>> eventsFor(User user) async {
    final rows = await _db.fetchAll(
      'events',
      orderBy: 'starts_at',
      ascending: false,
    );
    final isStaff = user.role == AppRole.principal ||
        user.role == AppRole.administrator ||
        user.role == AppRole.hod ||
        user.role == AppRole.teacher;
    if (isStaff) return rows;
    return rows.where((e) => e['is_published'] == true).toList();
  }

  Future<List<Map<String, dynamic>>> registrationsFor(String eventId) {
    return _db.fetchAll(
      'event_registrations',
      equals: {'event_id': eventId},
      orderBy: 'registered_at',
    );
  }

  Future<List<Map<String, dynamic>>> attendanceFor(String eventId) {
    return _db.fetchAll(
      'event_attendance',
      equals: {'event_id': eventId},
      orderBy: 'marked_at',
    );
  }

  Future<Map<String, dynamic>?> myRegistration(
    String eventId,
    String userId,
  ) async {
    final rows = await _db.fetchAll(
      'event_registrations',
      equals: {'event_id': eventId, 'user_id': userId},
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  Future<Map<String, dynamic>?> myAttendance(
    String eventId,
    String userId,
  ) async {
    final rows = await _db.fetchAll(
      'event_attendance',
      equals: {'event_id': eventId, 'user_id': userId},
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  /// Data for a printable participation certificate. Returns null
  /// when the user did not attend the event.
  Future<Map<String, dynamic>?> certificateFor({
    required String eventId,
    required String userId,
  }) async {
    final attendance = await myAttendance(eventId, userId);
    if (attendance == null || attendance['status'] != 'present') {
      return null;
    }
    final event = await _db.fetchById('events', eventId);
    if (event == null) return null;
    final users = await _db.fetchAll(
      'users',
      equals: {'id': userId},
      limit: 1,
    );
    return {
      'event': event,
      'participant_name': users.isEmpty
          ? 'Participant'
          : users.first['full_name'] as String? ?? 'Participant',
      'marked_at': attendance['marked_at'],
    };
  }

  /// Counts for one event, computed from real records.
  Future<Map<String, int>> countsFor(String eventId) async {
    final registrations = await registrationsFor(eventId);
    final attendance = await attendanceFor(eventId);
    final present = attendance
        .where((a) => a['status'] == 'present')
        .length;
    return {
      'registered': registrations.length,
      'attended': present,
      'absent': attendance.length - present,
    };
  }

  // ------------------------------------------------------------------
  // Writes
  // ------------------------------------------------------------------

  Future<Map<String, dynamic>> createEvent({
    required User createdBy,
    required String title,
    required String description,
    required String eventType,
    String? venue,
    required DateTime startsAt,
    DateTime? endsAt,
    String? coordinatorUserId,
    bool publishNow = false,
  }) async {
    if (title.trim().isEmpty) {
      throw ArgumentError('Title is required.');
    }
    if (endsAt != null && endsAt.isBefore(startsAt)) {
      throw ArgumentError('The end time must be after the start time.');
    }
    final row = await _db.insert('events', {
      'title': title.trim(),
      'description': description.trim(),
      'event_type': eventType,
      'venue': venue?.trim(),
      'starts_at': startsAt.toIso8601String(),
      'ends_at': endsAt?.toIso8601String(),
      'organised_by': createdBy.id,
      'coordinator_user_id': coordinatorUserId,
      'is_published': publishNow,
      'photo_names': <String>[],
    });
    final auditId = await _audit.logChange(
      user: createdBy,
      recordType: 'events',
      recordId: row['id'] as String,
      action: 'create',
      newValue: {'title': title.trim(), 'event_type': eventType},
    );
    if (auditId == null) {
      throw StateError('Event saved but the audit log failed.');
    }
    if (publishNow) {
      await publishEvent(event: row, publishedBy: createdBy);
    }
    return row;
  }

  /// Publishes an event and posts it to the notice board (category
  /// `event`) so students see it in Notices too.
  Future<Map<String, dynamic>> publishEvent({
    required Map<String, dynamic> event,
    required User publishedBy,
  }) async {
    final saved = await _db.update('events', event['id'] as String, {
      'is_published': true,
    });
    await _db.insert('notices', {
      'title': event['title'] as String,
      'body':
          '${event['description'] as String? ?? ''}\n\nVenue: ${event['venue'] as String? ?? 'To be announced'}\nStarts: ${event['starts_at'] as String? ?? ''}',
      'author_user_id': publishedBy.id,
      'category': 'event',
      'is_pinned': false,
      'published_at': DateTime.now().toIso8601String(),
      'expires_at': event['ends_at'],
    });
    await _audit.logChange(
      user: publishedBy,
      recordType: 'events',
      recordId: event['id'] as String,
      action: 'publish',
      oldValue: {'is_published': event['is_published']},
      newValue: {'is_published': true},
    );
    return saved;
  }

  Future<void> deleteEvent(
    Map<String, dynamic> event,
    User deletedBy,
  ) async {
    final id = event['id'] as String;
    for (final r in await registrationsFor(id)) {
      await _db.delete('event_registrations', r['id'] as String);
    }
    for (final a in await attendanceFor(id)) {
      await _db.delete('event_attendance', a['id'] as String);
    }
    await _db.delete('events', id);
    final auditId = await _audit.logChange(
      user: deletedBy,
      recordType: 'events',
      recordId: id,
      action: 'delete',
      oldValue: {'title': event['title']},
    );
    if (auditId == null) {
      throw StateError('Event deleted but the audit log failed.');
    }
  }

  /// Registers [user] for an event. Throws when already registered.
  Future<Map<String, dynamic>> register({
    required Map<String, dynamic> event,
    required User user,
  }) async {
    final existing = await myRegistration(
      event['id'] as String,
      user.id,
    );
    if (existing != null) {
      throw StateError('You are already registered for this event.');
    }
    final row = await _db.insert('event_registrations', {
      'event_id': event['id'] as String,
      'user_id': user.id,
    });
    await _audit.logChange(
      user: user,
      recordType: 'event_registrations',
      recordId: row['id'] as String,
      action: 'create',
      newValue: {'event_id': event['id']},
    );
    return row;
  }

  /// Cancels a registration (and any attendance row for it).
  Future<void> unregister({
    required Map<String, dynamic> event,
    required User user,
  }) async {
    final existing = await myRegistration(event['id'] as String, user.id);
    if (existing == null) return;
    final attendance = await myAttendance(event['id'] as String, user.id);
    if (attendance != null) {
      await _db.delete('event_attendance', attendance['id'] as String);
    }
    await _db.delete('event_registrations', existing['id'] as String);
    await _audit.logChange(
      user: user,
      recordType: 'event_registrations',
      recordId: existing['id'] as String,
      action: 'delete',
      oldValue: {'event_id': event['id']},
    );
  }

  /// Marks attendance for one registered participant. The organiser
  /// or coordinator may mark; the page enforces that.
  Future<Map<String, dynamic>> markAttendance({
    required User markedBy,
    required String eventId,
    required String userId,
    required String status,
  }) async {
    if (status != 'present' && status != 'absent') {
      throw ArgumentError('Status must be present or absent.');
    }
    final existing = await myAttendance(eventId, userId);
    final Map<String, dynamic> saved;
    if (existing == null) {
      saved = await _db.insert('event_attendance', {
        'event_id': eventId,
        'user_id': userId,
        'status': status,
      });
    } else {
      saved = await _db.update('event_attendance', existing['id'] as String, {
        'status': status,
        'marked_at': DateTime.now().toIso8601String(),
      });
    }
    final auditId = await _audit.logChange(
      user: markedBy,
      recordType: 'event_attendance',
      recordId: saved['id'] as String,
      action: existing == null ? 'create' : 'update',
      oldValue: existing == null ? null : {'status': existing['status']},
      newValue: {'event_id': eventId, 'user_id': userId, 'status': status},
    );
    if (auditId == null) {
      throw StateError('Attendance saved but the audit log failed.');
    }
    return saved;
  }

  /// Records an uploaded event photo by name. (The file itself stays
  /// on the device; only the name is stored with the event.)
  Future<Map<String, dynamic>> addPhoto({
    required User addedBy,
    required Map<String, dynamic> event,
    required String photoName,
  }) async {
    final photos = List<String>.from(
      (event['photo_names'] as List?)?.cast<String>() ?? [],
    );
    if (!photos.contains(photoName)) photos.add(photoName);
    final saved = await _db.update('events', event['id'] as String, {
      'photo_names': photos,
    });
    await _audit.logChange(
      user: addedBy,
      recordType: 'events',
      recordId: event['id'] as String,
      action: 'add_photo',
      newValue: {'photo_name': photoName},
    );
    return saved;
  }

  /// CSV text for a participation report. Pure function.
  static String participationReportCsv({
    required Map<String, dynamic> event,
    required List<Map<String, dynamic>> registrations,
    required List<Map<String, dynamic>> attendance,
    required Map<String, String> userNames,
  }) {
    final attendanceByUser = {
      for (final a in attendance) a['user_id'] as String: a['status'] as String,
    };
    final lines = <List<String>>[
      ['Event', event['title'] as String? ?? ''],
      ['Venue', event['venue'] as String? ?? ''],
      ['Starts', '${event['starts_at'] ?? ''}'],
      [],
      ['Participant', 'Registered at', 'Attendance'],
    ];
    for (final r in registrations) {
      final userId = r['user_id'] as String;
      lines.add([
        userNames[userId] ?? userId,
        '${r['registered_at'] ?? ''}',
        attendanceByUser[userId] ?? 'not marked',
      ]);
    }
    return lines
        .map((row) => row.map((c) => '"${c.replaceAll('"', '""')}"').join(','))
        .join('\n');
  }
}
