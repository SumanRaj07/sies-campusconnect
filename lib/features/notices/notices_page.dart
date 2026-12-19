import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/app_errors.dart';
import '../../core/theme/app_theme.dart';
import '../../models/models.dart';
import '../../providers/providers.dart';
import '../../services/auth_service.dart';
import '../../services/notice_service.dart';
import '../../widgets/app_shell.dart';
import '../../widgets/scope_guard.dart';

/// Notice board.
///
/// Categories (General, Examination, Academic, Holiday, Admission,
/// Department, Event, Fee, Emergency); create / edit / delete; PDF or
/// image attachments; publish + expiry dates; targeting by department,
/// course, division, role or everyone; pin important notices; view
/// counts. Expired notices stay visible to staff (marked expired) and
/// are hidden from students and parents.
class NoticesPage extends ConsumerStatefulWidget {
  const NoticesPage({super.key});

  @override
  ConsumerState<NoticesPage> createState() => _NoticesPageState();
}

class _NoticesPageState extends ConsumerState<NoticesPage> {
  bool _loading = true;
  String? _error;

  List<Map<String, dynamic>> _notices = [];
  List<Map<String, dynamic>> _departments = [];
  List<Map<String, dynamic>> _courses = [];
  List<Map<String, dynamic>> _divisions = [];
  List<Map<String, dynamic>> _users = [];
  Map<String, List<Map<String, dynamic>>> _targetsByNotice = {};

  Student? _myStudent;
  String? _categoryFilter;
  String _search = '';

  User? get _user => ref.watch(currentUserProvider);
  NoticeService get _service => NoticeService.instance;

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
      final db = ref.read(databaseServiceProvider);
      final user = AuthService.instance.currentUser;
      Student? myStudent;
      if (user != null && user.role == AppRole.student) {
        final rows = await db.fetchAll(
          'students',
          equals: {'user_id': user.id},
        );
        if (rows.isNotEmpty) myStudent = Student.fromJson(rows.first);
      } else if (user != null && user.role == AppRole.parent) {
        myStudent = await AuthService.instance.childOfParent(user.id);
      }
      final results = await Future.wait([
        db.fetchAll('departments', orderBy: 'name'),
        db.fetchAll('courses', orderBy: 'name'),
        db.fetchAll('divisions'),
        db.fetchAll('users'),
      ]);
      if (!mounted) return;
      setState(() {
        _departments = results[0];
        _courses = results[1];
        _divisions = results[2];
        _users = results[3];
        _myStudent = myStudent;
        _loading = false;
      });
      await _loadNotices();
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load notices. ${friendlyError(e)}';
      });
    }
  }

  Future<void> _loadNotices() async {
    final user = _user;
    if (user == null) return;
    try {
      final notices = await _service.noticesForUser(user, student: _myStudent);
      final targets = await _service.allTargets();
      if (!mounted) return;
      setState(() {
        _notices = notices;
        _targetsByNotice = targets;
      });
    } on Exception catch (e) {
      _showMessage(
        'Could not load notices. ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  String _userName(String? userId) {
    if (userId == null) return '—';
    final row = _users.where((u) => u['id'] == userId).firstOrNull;
    return row?['full_name'] as String? ?? '—';
  }

  String _divisionLabel(String divisionId) {
    final row = _divisions.where((d) => d['id'] == divisionId).firstOrNull;
    if (row == null) return divisionId;
    final course = _courses
        .where((c) => c['id'] == row['course_id'])
        .firstOrNull;
    return '${course?['code'] ?? ''} Div ${row['name']}';
  }

  /// Staff may publish notices; students and parents are view-only.
  bool get _canPublish {
    final role = _user?.role;
    return role != null && AuthService.canWrite(role, AppModule.notices);
  }

  /// Only a staff author, the principal or the administrator may edit,
  /// delete or pin a notice. A notice left over from a student/parent
  /// account is never editable by that account.
  bool _canManageNotice(Map<String, dynamic> notice) {
    final user = _user;
    if (user == null) return false;
    return AuthService.canManageOwnContent(
      user,
      notice['author_user_id'] as String?,
    );
  }

  List<Map<String, dynamic>> get _filteredNotices {
    var rows = _notices;
    if (_categoryFilter != null) {
      rows = rows.where((n) {
        final category = n['category'] as String? ?? 'general';
        return category == _categoryFilter ||
            (_categoryFilter == 'fee' && category == 'fees');
      }).toList();
    }
    if (_search.isNotEmpty) {
      final q = _search.toLowerCase();
      rows = rows.where((n) {
        final title = (n['title'] as String? ?? '').toLowerCase();
        final body = (n['body'] as String? ?? '').toLowerCase();
        return title.contains(q) || body.contains(q);
      }).toList();
    }
    return rows;
  }

  String _formatDate(String? iso) {
    if (iso == null) return '';
    final parsed = DateTime.tryParse(iso);
    if (parsed == null) return '';
    return DateFormat('d MMM yyyy').format(parsed);
  }

  String _targetsSummary(String noticeId) {
    final targets = _targetsByNotice[noticeId] ?? [];
    if (targets.isEmpty) return 'Everyone';
    final parts = <String>[];
    for (final t in targets) {
      final type = t['target_type'] as String? ?? '';
      final id = t['target_id']?.toString() ?? '';
      switch (type) {
        case 'all':
          return 'Everyone';
        case 'role':
          parts.add(AppRole.fromString(id).label);
        case 'department':
          final dept = _departments.where((d) => d['id'] == id).firstOrNull;
          parts.add(dept?['name'] as String? ?? id);
        case 'course':
          final course = _courses.where((c) => c['id'] == id).firstOrNull;
          parts.add(course?['name'] as String? ?? id);
        case 'division':
          parts.add(_divisionLabel(id));
        default:
          parts.add(type);
      }
    }
    return parts.join(', ');
  }

  // ------------------------------------------------------------------
  // Actions
  // ------------------------------------------------------------------

  void _showMessage(String message, {bool isError = false}) {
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
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  Future<void> _openNoticeDetail(Map<String, dynamic> notice) async {
    await _service.recordView(notice['id'] as String);
    await _loadNotices();
    if (!mounted) return;
    final attachmentName = notice['attachment_name'] as String?;
    final attachmentSize = (notice['attachment_size_bytes'] as num?)?.toInt();
    final views = (notice['view_count'] as num?)?.toInt() ?? 0;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(notice['title'] as String? ?? ''),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  AppTheme.statusChip(
                    NoticeCategory.label(
                      notice['category'] as String? ?? 'general',
                    ),
                    AppTheme.warning,
                  ),
                  if (notice['is_pinned'] == true) ...[
                    const SizedBox(width: 8),
                    AppTheme.statusChip('Pinned', AppTheme.success),
                  ],
                ],
              ),
              const SizedBox(height: 12),
              Text(notice['body'] as String? ?? ''),
              const SizedBox(height: 12),
              Text(
                'By ${_userName(notice['author_user_id'] as String?)} • '
                '${_formatDate(notice['published_at'] as String?)}',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
              if (notice['expires_at'] != null)
                Text(
                  'Expires ${_formatDate(notice['expires_at'] as String?)}',
                  style: const TextStyle(color: AppTheme.textSecondary),
                ),
              Text(
                'Shown to: ${_targetsSummary(notice['id'] as String)}',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
              Text(
                'Views: ${views + 1}',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
              if (attachmentName != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Attachment: $attachmentName'
                  '${attachmentSize != null ? ' (${(attachmentSize / 1024).toStringAsFixed(1)} KB)' : ''}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ],
            ],
          ),
        ),
        actions: [
          if (_canManageNotice(notice))
            TextButton(
              onPressed: () {
                Navigator.of(context).pop();
                _openNoticeForm(existing: notice);
              },
              child: const Text('Edit'),
            ),
          if (_canManageNotice(notice))
            TextButton(
              onPressed: () {
                Navigator.of(context).pop();
                _deleteNotice(notice);
              },
              child: const Text(
                'Delete',
                style: TextStyle(color: AppTheme.error),
              ),
            ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteNotice(Map<String, dynamic> notice) async {
    final user = _user;
    if (user == null || !_canManageNotice(notice)) return;
    final ok = await _confirm(
      'Delete notice',
      'Delete "${notice['title']}"? This cannot be undone.',
    );
    if (!ok) return;
    try {
      await _service.deleteNotice(
        deletedBy: user,
        noticeId: notice['id'] as String,
      );
      _showMessage('Notice deleted.');
      await _loadNotices();
    } on Exception catch (e) {
      _showMessage(
        'Could not delete the notice. ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  Future<void> _togglePin(Map<String, dynamic> notice) async {
    final user = _user;
    if (user == null || !_canManageNotice(notice)) return;
    try {
      await _service.setPinned(
        updatedBy: user,
        noticeId: notice['id'] as String,
        pinned: notice['is_pinned'] != true,
      );
      await _loadNotices();
    } on Exception catch (e) {
      _showMessage(
        'Could not update the pin. ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  Future<void> _openNoticeForm({Map<String, dynamic>? existing}) async {
    final user = _user;
    if (user == null || !_canPublish) return;
    if (existing != null && !_canManageNotice(existing)) return;
    final titleController = TextEditingController(
      text: existing?['title'] as String? ?? '',
    );
    final bodyController = TextEditingController(
      text: existing?['body'] as String? ?? '',
    );
    String category = existing?['category'] as String? ?? 'general';
    if (category == 'fees') category = 'fee';
    if (!NoticeCategory.all.contains(category)) category = 'general';
    // HOD/teacher target only their own department's courses/divisions.
    final scopedDepartments = AuthService.isDepartmentScoped(user.role)
        ? _departments.where((d) => d['id'] == user.departmentId).toList()
        : _departments;
    final scopedCourses = AuthService.isDepartmentScoped(user.role)
        ? _courses
              .where((c) => c['department_id'] == user.departmentId)
              .toList()
        : _courses;
    final scopedCourseIds = scopedCourses.map((c) => c['id']).toSet();
    final scopedDivisions = AuthService.isDepartmentScoped(user.role)
        ? _divisions
              .where((d) => scopedCourseIds.contains(d['course_id']))
              .toList()
        : _divisions;
    bool isPinned = existing?['is_pinned'] == true;
    DateTime? expiresAt;
    final expiresRaw = existing?['expires_at'] as String?;
    if (expiresRaw != null) expiresAt = DateTime.tryParse(expiresRaw);
    Map<String, dynamic>? attachment;
    String? attachmentLabel = existing?['attachment_name'] as String?;
    final selectedTargets = <String>{};
    if (existing != null) {
      final targets = await _service.targetsFor(existing['id'] as String);
      for (final t in targets) {
        final type = t['target_type'] as String? ?? '';
        final id = t['target_id']?.toString();
        selectedTargets.add(id == null ? type : '$type:$id');
      }
      if (selectedTargets.isEmpty) selectedTargets.add('all');
    } else {
      selectedTargets.add('all');
    }
    final formKey = GlobalKey<FormState>();
    if (!mounted) return;

    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          void toggleTarget(String key) {
            setDialogState(() {
              if (key == 'all') {
                selectedTargets
                  ..clear()
                  ..add('all');
                return;
              }
              selectedTargets.remove('all');
              if (selectedTargets.contains(key)) {
                selectedTargets.remove(key);
              } else {
                selectedTargets.add(key);
              }
              if (selectedTargets.isEmpty) selectedTargets.add('all');
            });
          }

          return AlertDialog(
            title: Text(existing == null ? 'New notice' : 'Edit notice'),
            content: Form(
              key: formKey,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextFormField(
                      controller: titleController,
                      decoration: const InputDecoration(labelText: 'Title'),
                      validator: (v) => (v == null || v.trim().isEmpty)
                          ? 'Enter a title.'
                          : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: bodyController,
                      decoration: const InputDecoration(labelText: 'Notice'),
                      maxLines: 5,
                      validator: (v) => (v == null || v.trim().isEmpty)
                          ? 'Enter the notice text.'
                          : null,
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: category,
                      decoration: const InputDecoration(labelText: 'Category'),
                      items: NoticeCategory.all
                          .map(
                            (c) => DropdownMenuItem(
                              value: c,
                              child: Text(NoticeCategory.label(c)),
                            ),
                          )
                          .toList(),
                      onChanged: (v) =>
                          setDialogState(() => category = v ?? 'general'),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            expiresAt == null
                                ? 'No expiry date'
                                : 'Expires ${DateFormat('d MMM yyyy').format(expiresAt!)}',
                          ),
                        ),
                        OutlinedButton(
                          onPressed: () async {
                            final first = DateTime.now();
                            final last = first.add(const Duration(days: 365));
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: clampPickerDate(
                                expiresAt ??
                                    first.add(const Duration(days: 30)),
                                first,
                                last,
                              ),
                              firstDate: first,
                              lastDate: last,
                            );
                            if (picked != null) {
                              setDialogState(() => expiresAt = picked);
                            }
                          },
                          child: const Text('Set expiry'),
                        ),
                        if (expiresAt != null)
                          TextButton(
                            onPressed: () =>
                                setDialogState(() => expiresAt = null),
                            child: const Text('Clear'),
                          ),
                      ],
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Pin this notice'),
                      value: isPinned,
                      onChanged: (v) => setDialogState(() => isPinned = v),
                    ),
                    OutlinedButton(
                      onPressed: () async {
                        final picked = await _service.pickAttachment();
                        if (picked != null) {
                          setDialogState(() {
                            attachment = picked;
                            attachmentLabel =
                                picked['attachment_name'] as String?;
                          });
                        }
                      },
                      child: Text(
                        attachmentLabel == null
                            ? 'Attach PDF / image (optional)'
                            : 'Attachment: $attachmentLabel',
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Show to',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Everyone'),
                      value: selectedTargets.contains('all'),
                      onChanged: (_) => toggleTarget('all'),
                    ),
                    Text(
                      'Roles',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    for (final role in AppRole.values)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(role.label),
                        value: selectedTargets.contains('role:${role.name}'),
                        onChanged: (_) => toggleTarget('role:${role.name}'),
                      ),
                    Text(
                      'Departments',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    for (final dept in scopedDepartments)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(dept['name'] as String),
                        value: selectedTargets.contains(
                          'department:${dept['id']}',
                        ),
                        onChanged: (_) =>
                            toggleTarget('department:${dept['id']}'),
                      ),
                    Text(
                      'Courses',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    for (final course in scopedCourses)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(course['name'] as String),
                        value: selectedTargets.contains(
                          'course:${course['id']}',
                        ),
                        onChanged: (_) =>
                            toggleTarget('course:${course['id']}'),
                      ),
                    Text(
                      'Divisions',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    for (final division in scopedDivisions)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(_divisionLabel(division['id'] as String)),
                        value: selectedTargets.contains(
                          'division:${division['id']}',
                        ),
                        onChanged: (_) =>
                            toggleTarget('division:${division['id']}'),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () {
                  if (formKey.currentState?.validate() ?? false) {
                    Navigator.of(context).pop(true);
                  }
                },
                child: const Text('Publish'),
              ),
            ],
          );
        },
      ),
    );
    if (saved != true) return;
    final targets = selectedTargets.map((key) {
      if (key == 'all') return {'type': 'all'};
      final split = key.indexOf(':');
      return {'type': key.substring(0, split), 'id': key.substring(split + 1)};
    }).toList();
    try {
      if (existing == null) {
        await _service.createNotice(
          author: user,
          title: titleController.text,
          body: bodyController.text,
          category: category,
          isPinned: isPinned,
          expiresAt: expiresAt,
          targets: targets,
          attachment: attachment,
        );
        _showMessage('Notice published.');
      } else {
        final changes = <String, dynamic>{
          'title': titleController.text.trim(),
          'body': bodyController.text.trim(),
          'category': category,
          'is_pinned': isPinned,
          'expires_at': expiresAt?.toIso8601String(),
        };
        if (attachment != null) changes.addAll(attachment!);
        await _service.updateNotice(
          updatedBy: user,
          noticeId: existing['id'] as String,
          changes: changes,
          targets: targets,
        );
        _showMessage('Notice updated.');
      }
      await _loadNotices();
    } on StateError catch (e) {
      _showMessage(friendlyError(e), isError: true);
    } on Exception catch (e) {
      _showMessage(
        'Could not save the notice. ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  // ------------------------------------------------------------------
  // Build
  // ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final user = _user;
    if (user == null) {
      return AppShell(
        title: 'Notice Board',
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (!AuthService.canAccess(user.role, AppModule.notices)) {
      return AppShell(
        title: 'Notice Board',
        body: Padding(
          padding: AppTheme.pagePadding,
          child: AppTheme.card(
            child: const Text('You do not have access to the Notice Board.'),
          ),
        ),
      );
    }
    return AppShell(
      title: 'Notice Board',
      actions: [
        IconButton(
          icon: const Icon(Icons.refresh_outlined),
          tooltip: 'Refresh',
          onPressed: _load,
        ),
      ],
      floatingActionButton: _canPublish
          ? FloatingActionButton(
              onPressed: () => _openNoticeForm(),
              tooltip: 'New notice',
              child: const Icon(Icons.add),
            )
          : null,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Padding(
              padding: AppTheme.pagePadding,
              child: AppTheme.card(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_error!),
                    const SizedBox(height: 12),
                    ElevatedButton(
                      onPressed: _load,
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            )
          : Padding(
              padding: AppTheme.pagePadding,
              child: ListView(
                children: [
                  AppTheme.card(
                    child: Column(
                      children: [
                        TextField(
                          decoration: const InputDecoration(
                            labelText: 'Search notices',
                            prefixIcon: Icon(Icons.search),
                          ),
                          onChanged: (v) => setState(() => _search = v),
                        ),
                        const SizedBox(height: 12),
                        DropdownButtonFormField<String>(
                          initialValue: safeDropdownValue(_categoryFilter, [
                            null,
                            ...NoticeCategory.all,
                          ]),
                          decoration: const InputDecoration(
                            labelText: 'Category',
                            hintText: 'Select a category',
                          ),
                          items: [
                            const DropdownMenuItem(
                              value: null,
                              child: Text('All categories'),
                            ),
                            ...NoticeCategory.all.map(
                              (c) => DropdownMenuItem(
                                value: c,
                                child: Text(NoticeCategory.label(c)),
                              ),
                            ),
                          ],
                          onChanged: (v) => setState(() => _categoryFilter = v),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_filteredNotices.isEmpty)
                    AppTheme.card(
                      child: const Text(
                        'No notices match the current filters.',
                        style: TextStyle(color: AppTheme.textSecondary),
                      ),
                    ),
                  for (final notice in _filteredNotices) _noticeCard(notice),
                ],
              ),
            ),
    );
  }

  Widget _noticeCard(Map<String, dynamic> notice) {
    final expired = notice['is_expired'] == true;
    final views = (notice['view_count'] as num?)?.toInt() ?? 0;
    final body = notice['body'] as String? ?? '';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        onTap: () => _openNoticeDetail(notice),
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        child: AppTheme.card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (notice['is_pinned'] == true)
                    const Padding(
                      padding: EdgeInsets.only(right: 6),
                      child: Icon(
                        Icons.push_pin_outlined,
                        size: 18,
                        color: AppTheme.warning,
                      ),
                    ),
                  Expanded(
                    child: Text(
                      notice['title'] as String? ?? '',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  AppTheme.statusChip(
                    NoticeCategory.label(
                      notice['category'] as String? ?? 'general',
                    ),
                    AppTheme.warning,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                body.length > 140 ? '${body.substring(0, 140)}…' : body,
                style: const TextStyle(color: AppTheme.textSecondary),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  Text(
                    _formatDate(notice['published_at'] as String?),
                    style: const TextStyle(color: AppTheme.textSecondary),
                  ),
                  Text(
                    '$views views',
                    style: const TextStyle(color: AppTheme.textSecondary),
                  ),
                  if (notice['attachment_name'] != null)
                    const Text(
                      'Has attachment',
                      style: TextStyle(color: AppTheme.textSecondary),
                    ),
                  if (expired) AppTheme.statusChip('Expired', AppTheme.error),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Audience: ${_targetsSummary(notice['id'] as String)}',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
              if (_canManageNotice(notice)) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    TextButton(
                      onPressed: () => _togglePin(notice),
                      child: Text(
                        notice['is_pinned'] == true ? 'Unpin' : 'Pin',
                      ),
                    ),
                    TextButton(
                      onPressed: () => _openNoticeForm(existing: notice),
                      child: const Text('Edit'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
