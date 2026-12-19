import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/app_errors.dart';
import '../../core/theme/app_theme.dart';
import '../../models/models.dart';
import '../../services/auth_service.dart';
import '../../services/database_service.dart';
import '../../widgets/app_shell.dart';

/// Settings.
///
/// Profile, change password, notification settings, backup status,
/// app info and the demo-mode indicator. Backup here records a local
/// backup log entry; in demo mode the data lives on this device only.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _currentController = TextEditingController();
  final _newController = TextEditingController();
  final _confirmController = TextEditingController();
  bool _changingPassword = false;
  String? _passwordMessage;
  bool _passwordError = false;

  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _backupLogs = [];
  List<Map<String, dynamic>> _departments = [];
  bool _recordingBackup = false;

  User get _user => AuthService.instance.currentUser!;

  /// Backup recording and demo-data reset are college-wide write
  /// actions: Principal/Administrator only. Every role may change
  /// only their own profile settings and password here.
  bool get _canManageSettings => AuthService.canManage(_user.role);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _currentController.dispose();
    _newController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final db = DatabaseService.instance;
      final backups = _canManageSettings
          ? await db.fetchAll(
              'backup_logs',
              orderBy: 'started_at',
              ascending: false,
              limit: 10,
            )
          : <Map<String, dynamic>>[];
      final departments = await db.fetchAll('departments');
      if (!mounted) return;
      setState(() {
        _backupLogs = backups;
        _departments = departments;
        _loading = false;
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load settings: ${friendlyError(e)}';
      });
    }
  }

  String _departmentName(String? id) {
    final row = _departments.where((d) => d['id'] == id).toList();
    return row.isEmpty ? '—' : row.first['name'] as String;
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

  Future<bool> _confirm(String title, String body) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  Future<void> _changePassword() async {
    final current = _currentController.text;
    final next = _newController.text;
    final confirm = _confirmController.text;
    if (current.isEmpty || next.isEmpty) {
      setState(() {
        _passwordMessage = 'Fill in all password fields.';
        _passwordError = true;
      });
      return;
    }
    if (next != confirm) {
      setState(() {
        _passwordMessage = 'New passwords do not match.';
        _passwordError = true;
      });
      return;
    }
    if (next.length < 8) {
      setState(() {
        _passwordMessage = 'New password must be at least 8 characters.';
        _passwordError = true;
      });
      return;
    }
    setState(() {
      _changingPassword = true;
      _passwordMessage = null;
    });
    final error = await AuthService.instance.changePassword(current, next);
    if (!mounted) return;
    setState(() {
      _changingPassword = false;
      _passwordMessage = error ?? 'Password changed successfully.';
      _passwordError = error != null;
    });
    if (error == null) {
      _currentController.clear();
      _newController.clear();
      _confirmController.clear();
    }
  }

  Future<void> _recordBackup() async {
    if (!_canManageSettings) {
      _snack(
        'Only the Principal or Administrator can record backups.',
        isError: true,
      );
      return;
    }
    setState(() => _recordingBackup = true);
    try {
      final now = DateTime.now().toIso8601String();
      await DatabaseService.instance.insert('backup_logs', {
        'backup_type': 'manual',
        'status': 'success',
        'started_by': _user.id,
        'started_at': now,
        'finished_at': now,
      });
      _snack('Backup recorded.');
      await _load();
    } on Exception catch (e) {
      _snack('Could not record backup: ${friendlyError(e)}', isError: true);
    } finally {
      if (mounted) setState(() => _recordingBackup = false);
    }
  }

  Future<void> _resetDemoData() async {
    if (!_canManageSettings) {
      _snack(
        'Only the Principal or Administrator can reset demo data.',
        isError: true,
      );
      return;
    }
    final ok = await _confirm(
      'Reset demo data',
      'This restores all demo data to the original seed and discards '
          'every change made in demo mode. Continue?',
    );
    if (!ok) return;
    try {
      await DatabaseService.instance.resetDemoData();
      _snack('Demo data reset.');
      await _load();
    } on Exception catch (e) {
      _snack('Could not reset demo data: ${friendlyError(e)}', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final db = DatabaseService.instance;
    return AppShell(
      title: 'Settings',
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
          : SingleChildScrollView(
              padding: AppTheme.pagePadding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppTheme.card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Profile',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 8),
                        _row('Name', _user.fullName),
                        _row('Email', _user.email),
                        _row('Role', _user.role.label),
                        _row('Department', _departmentName(_user.departmentId)),
                        _row(
                          'Account',
                          _user.isActive ? 'Active' : 'Deactivated',
                        ),
                        _row(
                          'Last login',
                          _user.lastLoginAt == null
                              ? '—'
                              : DateFormat('d MMM yyyy, h:mm a')
                                    .format(_user.lastLoginAt!),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  AppTheme.card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Change password',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _currentController,
                          decoration: const InputDecoration(
                            labelText: 'Current password',
                          ),
                          obscureText: true,
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _newController,
                          decoration: const InputDecoration(
                            labelText: 'New password (min 8 characters)',
                          ),
                          obscureText: true,
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _confirmController,
                          decoration: const InputDecoration(
                            labelText: 'Confirm new password',
                          ),
                          obscureText: true,
                        ),
                        if (_passwordMessage != null) ...[
                          const SizedBox(height: 8),
                          Text(
                            _passwordMessage!,
                            style: TextStyle(
                              color: _passwordError
                                  ? AppTheme.error
                                  : AppTheme.success,
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        ElevatedButton(
                          onPressed: _changingPassword ? null : _changePassword,
                          child: _changingPassword
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Text('Change password'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  AppTheme.card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Notification settings',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Choose which updates reach you, per type, '
                          'from the Notifications page.',
                          style: TextStyle(color: AppTheme.textSecondary),
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: () => context.go('/notifications'),
                          icon: const Icon(Icons.notifications_outlined),
                          label: const Text('Open notification settings'),
                        ),
                      ],
                    ),
                  ),
                  if (_canManageSettings) ...[
                    const SizedBox(height: 16),
                    AppTheme.card(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Backup',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 8),
                          if (_backupLogs.isEmpty)
                            const Text(
                              'No backups recorded yet.',
                              style: TextStyle(color: AppTheme.textSecondary),
                            )
                          else
                            for (final b in _backupLogs)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Row(
                                  children: [
                                    AppTheme.statusChip(
                                      b['status'] as String? ?? '',
                                      (b['status'] as String?) == 'success'
                                          ? AppTheme.success
                                          : AppTheme.warning,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        '${b['backup_type']} • '
                                        '${DateFormat('d MMM yyyy, h:mm a').format(DateTime.tryParse(b['started_at'] as String? ?? '') ?? DateTime.now())}',
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          const SizedBox(height: 8),
                          ElevatedButton.icon(
                            onPressed: _recordingBackup ? null : _recordBackup,
                            icon: const Icon(Icons.backup_outlined),
                            label: const Text('Record manual backup'),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'In demo mode the data lives on this device '
                            'only — export reports regularly.',
                            style: TextStyle(
                              color: AppTheme.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  AppTheme.card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'App info',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 8),
                        _row('App', 'SIES CampusConnect 1.0.0+1'),
                        _row(
                          'Mode',
                          db.isDemoMode
                              ? 'Demo mode — data stored locally on this device only'
                              : 'Connected (Supabase)',
                        ),
                        _row('Sync status', switch (db.syncStatus) {
                          SyncStatus.synced => 'Synced',
                          SyncStatus.pending => 'Pending sync',
                          SyncStatus.offline => 'Offline',
                        }),
                        _row(
                          'College',
                          'SIES College of Commerce and Economics, Mumbai',
                        ),
                        if (db.isDemoMode && _canManageSettings) ...[
                          const SizedBox(height: 12),
                          OutlinedButton(
                            onPressed: _resetDemoData,
                            child: const Text('Reset demo data'),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        final ok = await _confirm(
                          'Log out',
                          'Sign out of SIES CampusConnect?',
                        );
                        if (ok) await AuthService.instance.logout();
                      },
                      icon: const Icon(Icons.logout),
                      label: const Text('Log out'),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _row(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(
              label,
              style: const TextStyle(
                color: AppTheme.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(child: Text(value)),
        ],
      ),
    );
  }
}
