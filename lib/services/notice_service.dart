import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../models/models.dart';
import 'audit_service.dart';
import 'auth_service.dart';
import 'database_service.dart';

/// Notice categories. Stored lowercase in `notices.category`; the seed
/// uses `fees`, which is normalised to `fee` here.
class NoticeCategory {
  static const Map<String, String> labels = {
    'general': 'General',
    'examination': 'Examination',
    'academic': 'Academic',
    'holiday': 'Holiday',
    'admission': 'Admission',
    'department': 'Department',
    'event': 'Event',
    'fee': 'Fee',
    'emergency': 'Emergency',
  };

  static const List<String> all = [
    'general',
    'examination',
    'academic',
    'holiday',
    'admission',
    'department',
    'event',
    'fee',
    'emergency',
  ];

  static String label(String value) {
    if (value == 'fees') return 'Fee';
    return labels[value] ?? value;
  }
}

/// Notice targets (`notice_targets.target_type`): `all`, `department`,
/// `course`, `division` or `role`. For `role` targets the target id is
/// the role name (e.g. `student`).
class NoticeTargetType {
  static const String all = 'all';
  static const String department = 'department';
  static const String course = 'course';
  static const String division = 'division';
  static const String role = 'role';
}

/// Notice board: create / edit / delete, pin, publish + expiry dates,
/// PDF/image attachments, targeting and view counts.
class NoticeService {
  NoticeService._();
  static final NoticeService instance = NoticeService._();

  DatabaseService get _db => DatabaseService.instance;
  AuditService get _audit => AuditService.instance;

  // ------------------------------------------------------------------
  // Pure helpers (unit-tested, no database access)
  // ------------------------------------------------------------------

  /// True when the notice has passed its expiry date.
  static bool isExpired(Map<String, dynamic> notice, {DateTime? now}) {
    final raw = notice['expires_at'];
    if (raw == null) return false;
    final expires = DateTime.tryParse(raw.toString());
    if (expires == null) return false;
    return expires.isBefore(now ?? DateTime.now());
  }

  /// True when a notice with [targets] is addressed to [user].
  ///
  /// [student] is the student's own record (or a parent's linked child)
  /// and supplies course / division matching. A notice with no targets,
  /// or an `all` target, reaches everyone. Expired notices are handled
  /// by the caller ([noticesForUser] hides them from students/parents).
  static bool isVisible(
    Map<String, dynamic> notice,
    List<Map<String, dynamic>> targets,
    User user, {
    Student? student,
  }) {
    if (targets.isEmpty) return true;
    for (final t in targets) {
      final type = t['target_type'] as String? ?? '';
      final targetId = t['target_id']?.toString();
      switch (type) {
        case NoticeTargetType.all:
          return true;
        case NoticeTargetType.role:
          if (targetId == user.role.name) return true;
        case NoticeTargetType.department:
          if (targetId != null && targetId == user.departmentId) {
            return true;
          }
          if (student != null) {
            // A student's department is their course's department;
            // stored on the user row for demo accounts.
            if (targetId != null && targetId == user.departmentId) {
              return true;
            }
          }
        case NoticeTargetType.course:
          if (student != null && targetId == student.courseId) return true;
        case NoticeTargetType.division:
          if (student != null && targetId == student.divisionId) {
            return true;
          }
      }
    }
    return false;
  }

  // ------------------------------------------------------------------
  // Reads
  // ------------------------------------------------------------------

  Future<List<Map<String, dynamic>>> targetsFor(String noticeId) {
    return _db.fetchAll('notice_targets', equals: {'notice_id': noticeId});
  }

  Future<Map<String, List<Map<String, dynamic>>>> allTargets() async {
    final rows = await _db.fetchAll('notice_targets');
    final map = <String, List<Map<String, dynamic>>>{};
    for (final row in rows) {
      final id = row['notice_id'] as String;
      map.putIfAbsent(id, () => []).add(row);
    }
    return map;
  }

  /// Notices visible to [user], pinned first then newest first.
  /// Expired notices are hidden from students and parents, but stay
  /// visible (marked expired) to staff so they can be renewed or
  /// deleted. The author and principal/administrator always see a
  /// notice (so they can manage it); everyone else only sees notices
  /// actually addressed to them.
  Future<List<Map<String, dynamic>>> noticesForUser(
    User user, {
    Student? student,
  }) async {
    final notices = await _db.fetchAll(
      'notices',
      orderBy: 'published_at',
      ascending: false,
    );
    final targets = await allTargets();
    final visible = <Map<String, dynamic>>[];
    for (final notice in notices) {
      final expired = isExpired(notice);
      final isStaff = AuthService.isStaff(user.role);
      final canManage = AuthService.canManageOwnContent(
        user,
        notice['author_user_id'] as String?,
      );
      if (expired && !isStaff) continue;
      final noticeTargets = targets[notice['id'] as String] ?? [];
      if (!canManage &&
          !isVisible(notice, noticeTargets, user, student: student)) {
        continue;
      }
      visible.add({...notice, 'is_expired': expired});
    }
    visible.sort((a, b) {
      final aPinned = a['is_pinned'] == true ? 0 : 1;
      final bPinned = b['is_pinned'] == true ? 0 : 1;
      if (aPinned != bPinned) return aPinned - bPinned;
      return (b['published_at'] as String? ?? '').compareTo(
        a['published_at'] as String? ?? '',
      );
    });
    return visible;
  }

  // ------------------------------------------------------------------
  // Writes
  // ------------------------------------------------------------------

  /// Picks an optional PDF/image attachment and returns its stored
  /// metadata (name, size, local path), or null when no file is picked.
  /// The file is copied into the app's documents folder.
  Future<Map<String, dynamic>?> pickAttachment() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf', 'png', 'jpg', 'jpeg'],
      withData: kIsWeb,
    );
    if (result == null || result.files.isEmpty) return null;
    final file = result.files.single;
    var storedPath = '';
    if (!kIsWeb && file.path != null) {
      final dir = await getApplicationDocumentsDirectory();
      final attachDir = Directory('${dir.path}/notice_attachments');
      await attachDir.create(recursive: true);
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final target = File('${attachDir.path}/${stamp}_${file.name}');
      await File(file.path!).copy(target.path);
      storedPath = target.path;
    } else if (kIsWeb && file.bytes != null) {
      final dir = await getApplicationDocumentsDirectory();
      final attachDir = Directory('${dir.path}/notice_attachments');
      await attachDir.create(recursive: true);
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final target = File('${attachDir.path}/${stamp}_${file.name}');
      await target.writeAsBytes(file.bytes!);
      storedPath = target.path;
    }
    return {
      'attachment_name': file.name,
      'attachment_size_bytes': file.size,
      'attachment_url': storedPath.isEmpty
          ? 'local://${file.name}'
          : storedPath,
    };
  }

  // ------------------------------------------------------------------
  // Authorization
  // ------------------------------------------------------------------

  /// Only staff may publish notices; students and parents are view-only.
  void _requireStaff(User user, String action) {
    if (!AuthService.isStaff(user.role)) {
      throw StateError(
        'Only staff can $action notices. Your role (${user.role.label}) '
        'can only view notices.',
      );
    }
  }

  /// Only a staff author, the principal or an administrator may change
  /// a notice. A student/parent id on a notice never grants this.
  void _requireCanManageNotice(
    User user,
    Map<String, dynamic> notice,
    String action,
  ) {
    if (AuthService.canManageOwnContent(
      user,
      notice['author_user_id'] as String?,
    )) {
      return;
    }
    throw StateError(
      'You can only $action your own notices. This notice belongs to '
      'someone else.',
    );
  }

  Future<Map<String, dynamic>> createNotice({
    required User author,
    required String title,
    required String body,
    String category = 'general',
    bool isPinned = false,
    DateTime? expiresAt,
    List<Map<String, String>> targets = const [],
    Map<String, dynamic>? attachment,
  }) async {
    _requireStaff(author, 'publish');
    if (title.trim().isEmpty) throw StateError('Notice title is required.');
    if (body.trim().isEmpty) throw StateError('Notice text is required.');
    if (!NoticeCategory.all.contains(category)) {
      throw StateError('Unknown notice category: $category.');
    }
    final saved = await _db.insert('notices', {
      'title': title.trim(),
      'body': body.trim(),
      'author_user_id': author.id,
      'category': category,
      'is_pinned': isPinned,
      'published_at': DateTime.now().toIso8601String(),
      'expires_at': expiresAt?.toIso8601String(),
      'view_count': 0,
      ...?attachment,
    });
    final noticeId = saved['id'] as String;
    for (final target in targets) {
      await _db.insert('notice_targets', {
        'notice_id': noticeId,
        'target_type': target['type'],
        'target_id': target['id'],
      });
    }
    await _audit.logChange(
      user: author,
      recordType: 'notices',
      recordId: noticeId,
      action: 'create',
      newValue: {
        'title': title.trim(),
        'category': category,
        'is_pinned': isPinned,
        'targets': targets,
      },
    );
    return saved;
  }

  Future<Map<String, dynamic>> updateNotice({
    required User updatedBy,
    required String noticeId,
    required Map<String, dynamic> changes,
    List<Map<String, String>>? targets,
  }) async {
    final current = await _db.fetchById('notices', noticeId);
    if (current == null) throw StateError('Notice not found.');
    _requireCanManageNotice(updatedBy, current, 'edit');
    final saved = await _db.update('notices', noticeId, changes);
    if (targets != null) {
      final old = await targetsFor(noticeId);
      for (final t in old) {
        await _db.delete('notice_targets', t['id'] as String);
      }
      for (final target in targets) {
        await _db.insert('notice_targets', {
          'notice_id': noticeId,
          'target_type': target['type'],
          'target_id': target['id'],
        });
      }
    }
    await _audit.logChange(
      user: updatedBy,
      recordType: 'notices',
      recordId: noticeId,
      action: 'update',
      oldValue: current,
      newValue: saved,
    );
    return saved;
  }

  Future<void> deleteNotice({
    required User deletedBy,
    required String noticeId,
  }) async {
    final current = await _db.fetchById('notices', noticeId);
    if (current == null) throw StateError('Notice not found.');
    _requireCanManageNotice(deletedBy, current, 'delete');
    final targets = await targetsFor(noticeId);
    for (final t in targets) {
      await _db.delete('notice_targets', t['id'] as String);
    }
    await _db.delete('notices', noticeId);
    await _audit.logChange(
      user: deletedBy,
      recordType: 'notices',
      recordId: noticeId,
      action: 'delete',
      oldValue: current,
    );
  }

  Future<void> setPinned({
    required User updatedBy,
    required String noticeId,
    required bool pinned,
  }) async {
    final current = await _db.fetchById('notices', noticeId);
    if (current == null) throw StateError('Notice not found.');
    _requireCanManageNotice(updatedBy, current, 'pin or unpin');
    await _db.update('notices', noticeId, {'is_pinned': pinned});
    await _audit.logChange(
      user: updatedBy,
      recordType: 'notices',
      recordId: noticeId,
      action: 'update',
      oldValue: {'is_pinned': current['is_pinned']},
      newValue: {'is_pinned': pinned},
      reason: pinned ? 'Pinned' : 'Unpinned',
    );
  }

  /// Increments the view count. Best-effort: failures are swallowed,
  /// never flip the sync chip, and are never queued for offline retry.
  Future<void> recordView(String noticeId) async {
    try {
      final row = await _db.fetchById('notices', noticeId, bestEffort: true);
      if (row == null) return;
      final count = (row['view_count'] as num?)?.toInt() ?? 0;
      await _db.update('notices', noticeId, {
        'view_count': count + 1,
      }, bestEffort: true);
    } on Exception {
      // View counting is best-effort.
    }
  }
}
