import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/supabase_config.dart';
import 'database_service.dart';

/// One in-app notification.
class AppNotification {
  final String id;
  final String userId;
  final String title;
  final String body;
  final String? module;
  final String? recordId;
  final bool isRead;
  final DateTime createdAt;

  const AppNotification({
    required this.id,
    required this.userId,
    required this.title,
    required this.body,
    this.module,
    this.recordId,
    this.isRead = false,
    required this.createdAt,
  });

  factory AppNotification.fromJson(Map<String, dynamic> json) =>
      AppNotification(
        id: json['id'] as String,
        userId: json['user_id'] as String,
        title: json['title'] as String,
        body: json['body'] as String,
        module: json['module'] as String?,
        recordId: json['record_id'] as String?,
        isRead: json['is_read'] as bool? ?? false,
        createdAt: DateTime.parse(json['created_at'] as String),
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'user_id': userId,
    'title': title,
    'body': body,
    'module': module,
    'record_id': recordId,
    'is_read': isRead,
    'created_at': createdAt.toIso8601String(),
  };

  AppNotification copyWith({bool? isRead}) => AppNotification(
    id: id,
    userId: userId,
    title: title,
    body: body,
    module: module,
    recordId: recordId,
    isRead: isRead ?? this.isRead,
    createdAt: createdAt,
  );
}

/// Notifications for SIES CampusConnect.
///
/// Two layers:
/// * **In-app store** — always available. Kept in the `notifications`
///   table (Supabase mode) or the local demo store (demo mode), and
///   mirrored to SharedPreferences so the bell badge survives restarts.
/// * **FCM push** — initialised ONLY when `google-services.json` exists
///   in android/app (checked at runtime). Without it the app is in-app
///   only; nothing crashes and nothing is silently faked.
///
/// Feature agents: call [send] to notify a user, [forUser] to list a
/// user's notifications, [markRead] / [markAllRead] from the UI.
class NotificationService extends ChangeNotifier {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  static const String _kLocalMirror = 'notifications_local_mirror';

  final StreamController<AppNotification> _incoming =
      StreamController<AppNotification>.broadcast();

  /// Fires for every notification that arrives while the app is open.
  Stream<AppNotification> get incoming => _incoming.stream;

  bool _fcmReady = false;
  bool get fcmReady => _fcmReady;
  bool get isDemoMode => SupabaseConfig.isDemoMode;

  /// Call once from main(). Safe to call when Firebase is not set up:
  /// FCM is skipped and in-app notifications still work.
  ///
  /// Firebase is only initialised when the app was built with
  /// `google-services.json` bundled: [Firebase.initializeApp] throws
  /// without it, and the throw is caught here so the app stays in-app
  /// only. Nothing crashes and nothing is silently faked.
  Future<void> init() async {
    if (kIsWeb) {
      notifyListeners();
      return;
    }
    try {
      await Firebase.initializeApp();
      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission();
      FirebaseMessaging.onMessage.listen((message) {
        final n = message.notification;
        if (n == null) return;
        _incoming.add(
          AppNotification(
            id: newUuid(),
            userId: '',
            title: n.title ?? '',
            body: n.body ?? '',
            module: message.data['module'],
            recordId: message.data['record_id'],
            createdAt: DateTime.now(),
          ),
        );
      });
      _fcmReady = true;
    } on Exception {
      // No google-services.json bundled (or Firebase unavailable):
      // in-app notifications only.
      _fcmReady = false;
    }
    notifyListeners();
  }

  /// Sends a notification to [userId]. Returns the saved notification,
  /// or null if the write could not be confirmed.
  Future<AppNotification?> send({
    required String userId,
    required String title,
    required String body,
    String? module,
    String? recordId,
  }) async {
    final notification = AppNotification(
      id: newUuid(),
      userId: userId,
      title: title,
      body: body,
      module: module,
      recordId: recordId,
      createdAt: DateTime.now(),
    );
    try {
      await DatabaseService.instance.insert(
        'notifications',
        notification.toJson(),
      );
    } on Exception {
      return null;
    }
    await _mirrorLocally(notification);
    _incoming.add(notification);
    notifyListeners();
    return notification;
  }

  /// Notifications for [userId], newest first.
  Future<List<AppNotification>> forUser(String userId) async {
    try {
      final rows = await DatabaseService.instance.fetchAll(
        'notifications',
        equals: {'user_id': userId},
        orderBy: 'created_at',
        ascending: false,
        limit: 100,
      );
      return rows.map(AppNotification.fromJson).toList();
    } on Exception {
      return _readLocalMirror(userId);
    }
  }

  Future<int> unreadCount(String userId) async {
    final all = await forUser(userId);
    return all.where((n) => !n.isRead).length;
  }

  /// Marks one notification read. Best-effort: a failure never flips
  /// the sync chip and is never queued for offline retry; the local
  /// mirror is flipped instead.
  Future<void> markRead(String notificationId) async {
    try {
      await DatabaseService.instance.update('notifications', notificationId, {
        'is_read': true,
      }, bestEffort: true);
    } on Exception {
      // Mirror-only fallback: flip the flag locally.
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kLocalMirror);
      if (raw == null) return;
      final list = (jsonDecode(raw) as List)
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      for (final item in list) {
        if (item['id'] == notificationId) item['is_read'] = true;
      }
      await prefs.setString(_kLocalMirror, jsonEncode(list));
    }
    notifyListeners();
  }

  Future<void> markAllRead(String userId) async {
    final unread = (await forUser(userId)).where((n) => !n.isRead);
    for (final n in unread) {
      await markRead(n.id);
    }
  }

  Future<void> _mirrorLocally(AppNotification notification) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kLocalMirror);
    final list = raw == null
        ? <Map<String, dynamic>>[]
        : (jsonDecode(raw) as List)
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
    list.insert(0, notification.toJson());
    final trimmed = list.take(100).toList();
    await prefs.setString(_kLocalMirror, jsonEncode(trimmed));
  }

  Future<List<AppNotification>> _readLocalMirror(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kLocalMirror);
    if (raw == null) return [];
    final list = (jsonDecode(raw) as List)
        .map((e) => AppNotification.fromJson(Map<String, dynamic>.from(e)))
        .where((n) => n.userId == userId)
        .toList();
    list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return list;
  }
}
