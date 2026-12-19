import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/app_errors.dart';
import '../../core/theme/app_theme.dart';
import '../../models/models.dart';
import '../../services/auth_service.dart';
import '../../services/database_service.dart';
import '../../services/notification_service.dart';
import '../../widgets/app_shell.dart';

/// Notifications.
///
/// In-app notification list with read/unread status, mark read / mark
/// all read, per-type preferences (push + email per module) and, for
/// the Principal / Administrator, sending an announcement to all users.
/// History is the full list, newest first.
class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key});

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  bool _loading = true;
  String? _error;
  bool _showUnreadOnly = false;
  bool _sending = false;

  List<AppNotification> _notifications = [];
  Map<String, Map<String, bool>> _preferences = {};

  User get _user => AuthService.instance.currentUser!;

  /// Broadcasting is Principal/Administrator only. HOD, teacher,
  /// student and parent only view and mark-read their own
  /// notifications.
  bool get _canBroadcast => AuthService.canManage(_user.role);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final service = NotificationService.instance;
      final notifications = await service.forUser(_user.id);
      final prefs = await DatabaseService.instance.fetchAll(
        'notification_preferences',
        equals: {'user_id': _user.id},
      );
      final prefMap = <String, Map<String, bool>>{};
      for (final p in prefs) {
        prefMap[p['module'] as String] = {
          'push': p['push_enabled'] as bool? ?? true,
          'email': p['email_enabled'] as bool? ?? false,
        };
      }
      if (!mounted) return;
      setState(() {
        _notifications = notifications;
        _preferences = prefMap;
        _loading = false;
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load notifications: ${friendlyError(e)}';
      });
    }
  }

  int get _unreadCount => _notifications.where((n) => !n.isRead).length;

  List<AppNotification> get _visible {
    var rows = _notifications;
    if (_showUnreadOnly) {
      rows = rows.where((n) => !n.isRead).toList();
    }
    return rows;
  }

  void _snack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? AppTheme.error : AppTheme.textPrimary,
      ),
    );
  }

  Future<void> _markRead(AppNotification notification) async {
    // A user may only mark their own notifications as read.
    if (notification.userId != _user.id) {
      _snack('You can only update your own notifications.', isError: true);
      return;
    }
    if (notification.isRead) return;
    try {
      await NotificationService.instance.markRead(notification.id);
      await _load();
    } on Exception catch (e) {
      _snack('Could not mark as read: ${friendlyError(e)}', isError: true);
    }
  }

  Future<void> _markAllRead() async {
    try {
      await NotificationService.instance.markAllRead(_user.id);
      _snack('All notifications marked as read.');
      await _load();
    } on Exception catch (e) {
      _snack('Could not mark all as read: ${friendlyError(e)}', isError: true);
    }
  }

  Future<void> _setPreference(String module, String key, bool value) async {
    // Preferences are own-account only, and only for modules the
    // role may access.
    final appModule = AppModule.values
        .where((m) => m.name == module)
        .firstOrNull;
    if (appModule == null || !AuthService.canAccess(_user.role, appModule)) {
      _snack(
        'Notification preferences are not available for that module.',
        isError: true,
      );
      return;
    }
    final db = DatabaseService.instance;
    final current = _preferences[module] ?? {'push': true, 'email': false};
    final next = {...current, key: value};
    try {
      final existing = await db.fetchAll(
        'notification_preferences',
        equals: {'user_id': _user.id, 'module': module},
      );
      if (existing.isEmpty) {
        await db.insert('notification_preferences', {
          'user_id': _user.id,
          'module': module,
          'push_enabled': next['push'],
          'email_enabled': next['email'],
        });
      } else {
        await db.update(
          'notification_preferences',
          existing.first['id'] as String,
          {'push_enabled': next['push'], 'email_enabled': next['email']},
        );
      }
      setState(() => _preferences[module] = next);
    } on Exception catch (e) {
      _snack('Could not save preference: ${friendlyError(e)}', isError: true);
    }
  }

  Future<void> _sendAnnouncement() async {
    if (!_canBroadcast) {
      _snack(
        'Only the Principal or Administrator can send announcements.',
        isError: true,
      );
      return;
    }
    final picked = await showDialog<(String, String)>(
      context: context,
      builder: (context) {
        final titleController = TextEditingController();
        final bodyController = TextEditingController();
        String? error;
        return StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('Send announcement'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: titleController,
                  decoration: const InputDecoration(labelText: 'Title *'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: bodyController,
                  decoration: const InputDecoration(labelText: 'Message *'),
                  maxLines: 3,
                ),
                if (error != null) ...[
                  const SizedBox(height: 12),
                  Text(error!, style: const TextStyle(color: AppTheme.error)),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () {
                  if (titleController.text.trim().isEmpty ||
                      bodyController.text.trim().isEmpty) {
                    setDialogState(
                      () => error = 'Title and message are both required.',
                    );
                    return;
                  }
                  Navigator.of(context).pop((
                    titleController.text.trim(),
                    bodyController.text.trim(),
                  ));
                },
                child: const Text('Send to all users'),
              ),
            ],
          ),
        );
      },
    );
    if (picked == null) return;
    setState(() => _sending = true);
    try {
      final users = await DatabaseService.instance.fetchAll('users');
      var sent = 0;
      for (final u in users) {
        if (u['is_active'] != true) continue;
        final result = await NotificationService.instance.send(
          userId: u['id'] as String,
          title: picked.$1,
          body: picked.$2,
          module: 'notices',
        );
        if (result != null) sent++;
      }
      _snack('Announcement sent to $sent user(s).');
    } on Exception catch (e) {
      _snack('Could not send: ${friendlyError(e)}', isError: true);
    } finally {
      if (mounted) setState(() => _sending = false);
      await _load();
    }
  }

  void _showDetails(AppNotification notification) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(notification.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(notification.body),
            const SizedBox(height: 12),
            Text(
              DateFormat('d MMM yyyy, h:mm a').format(notification.createdAt),
              style: const TextStyle(color: AppTheme.textSecondary),
            ),
            if (notification.module != null)
              Text(
                'Module: ${notification.module}',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
          if (!notification.isRead)
            ElevatedButton(
              onPressed: () {
                Navigator.of(context).pop();
                _markRead(notification);
              },
              child: const Text('Mark as read'),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = _visible;
    return AppShell(
      title: 'Notifications',
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: AppTheme.pagePadding,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppTheme.error),
                    ),
                    const SizedBox(height: 12),
                    ElevatedButton(
                      onPressed: _load,
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: AppTheme.pagePadding,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '$_unreadCount unread • ${_notifications.length} total',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed: _unreadCount == 0 ? null : _markAllRead,
                          child: const Text('Mark all read'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        ChoiceChip(
                          label: const Text('All'),
                          selected: !_showUnreadOnly,
                          onSelected: (_) =>
                              setState(() => _showUnreadOnly = false),
                          selectedColor: AppTheme.primary,
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: const Text('Unread only'),
                          selected: _showUnreadOnly,
                          onSelected: (_) =>
                              setState(() => _showUnreadOnly = true),
                          selectedColor: AppTheme.primary,
                        ),
                        const Spacer(),
                        if (_canBroadcast)
                          ElevatedButton.icon(
                            onPressed: _sending ? null : _sendAnnouncement,
                            icon: const Icon(Icons.campaign_outlined),
                            label: const Text('Announce'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (rows.isEmpty)
                      AppTheme.card(
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              _showUnreadOnly
                                  ? 'No unread notifications.'
                                  : 'No notifications here yet.',
                              style: const TextStyle(
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      )
                    else
                      for (final n in rows)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: AppTheme.card(
                            child: InkWell(
                              onTap: () => _showDetails(n),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    width: 10,
                                    height: 10,
                                    margin: const EdgeInsets.only(
                                      top: 6,
                                      right: 12,
                                    ),
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: n.isRead
                                          ? AppTheme.border
                                          : AppTheme.primary,
                                    ),
                                  ),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          n.title,
                                          style: TextStyle(
                                            fontWeight: n.isRead
                                                ? FontWeight.w400
                                                : FontWeight.w700,
                                          ),
                                        ),
                                        Text(
                                          n.body,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: AppTheme.textSecondary,
                                          ),
                                        ),
                                        Text(
                                          DateFormat('d MMM yyyy, h:mm a')
                                              .format(n.createdAt),
                                          style: const TextStyle(
                                            color: AppTheme.textSecondary,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (!n.isRead)
                                    TextButton(
                                      onPressed: () => _markRead(n),
                                      child: const Text('Mark read'),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    const SizedBox(height: 16),
                    Text(
                      'Notification preferences',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Choose which updates reach you, per type. '
                      'Email delivery is off unless the college has '
                      'configured it.',
                      style: TextStyle(color: AppTheme.textSecondary),
                    ),
                    const SizedBox(height: 8),
                    // Only modules this role may access get a
                    // preference row.
                    for (final module in AppModule.values.where(
                      (m) => AuthService.canAccess(_user.role, m),
                    ))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: AppTheme.card(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                module.label,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('In-app notifications'),
                                value:
                                    _preferences[module.name]?['push'] ?? true,
                                onChanged: (v) =>
                                    _setPreference(module.name, 'push', v),
                              ),
                              SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('Email notifications'),
                                value:
                                    _preferences[module.name]?['email'] ??
                                    false,
                                onChanged: (v) =>
                                    _setPreference(module.name, 'email', v),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
    );
  }
}
