import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/app_errors.dart';
import '../../core/theme/app_theme.dart';
import '../../models/models.dart';
import '../../providers/providers.dart';
import '../../services/auth_service.dart';
import '../../services/logbook_service.dart';
import '../../widgets/app_shell.dart';
import '../../widgets/scope_guard.dart';

/// Faculty logbook.
///
/// Daily lecture records: topics taught, classes conducted, practical
/// sessions, academic activities and remarks. Teachers write their own
/// entries; HODs view and verify entries of their own department but
/// never create/edit/delete entries; the Principal reviews verified
/// entries. Exportable to CSV.
class LogbookPage extends ConsumerStatefulWidget {
  const LogbookPage({super.key});

  @override
  ConsumerState<LogbookPage> createState() => _LogbookPageState();
}

class _LogbookPageState extends ConsumerState<LogbookPage> {
  bool _loading = true;
  String? _error;

  List<Map<String, dynamic>> _entries = [];
  List<Map<String, dynamic>> _teachers = [];
  List<Map<String, dynamic>> _users = [];
  List<Map<String, dynamic>> _lectures = [];
  List<Map<String, dynamic>> _subjects = [];

  Map<String, dynamic>? _myTeacher;

  String? _teacherFilterId;
  String? _statusFilter;
  DateTime? _fromDate;
  DateTime? _toDate;
  String _search = '';

  User? get _user => ref.watch(currentUserProvider);
  LogbookService get _service => LogbookService.instance;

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
      final results = await Future.wait([
        db.fetchAll('faculty_logbooks', orderBy: 'date', ascending: false),
        db.fetchAll('teachers'),
        db.fetchAll('users'),
        db.fetchAll('lecture_schedules'),
        db.fetchAll('subjects'),
      ]);
      final user = AuthService.instance.currentUser;
      Map<String, dynamic>? myTeacher;
      if (user != null) {
        myTeacher = results[1]
            .where((t) => t['user_id'] == user.id)
            .firstOrNull;
      }
      if (!mounted) return;
      setState(() {
        _entries = results[0];
        _teachers = results[1];
        _users = results[2];
        _lectures = results[3];
        _subjects = results[4];
        _myTeacher = myTeacher;
        _loading = false;
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load the logbook. ${friendlyError(e)}';
      });
    }
  }

  String _userName(String? userId) {
    if (userId == null) return '—';
    final row = _users.where((u) => u['id'] == userId).firstOrNull;
    return row?['full_name'] as String? ?? '—';
  }

  String _teacherName(String? teacherId) {
    if (teacherId == null) return '—';
    final row = _teachers.where((t) => t['id'] == teacherId).firstOrNull;
    if (row == null) return '—';
    return _userName(row['user_id'] as String?);
  }

  String _lectureLabel(String? lectureId) {
    if (lectureId == null) return 'No linked lecture';
    final row = _lectures.where((l) => l['id'] == lectureId).firstOrNull;
    if (row == null) return 'Linked lecture';
    final subject = _subjects
        .where((s) => s['id'] == row['subject_id'])
        .firstOrNull;
    return '${subject?['code'] ?? ''} ${subject?['name'] ?? ''} • '
        '${row['start_time']}–${row['end_time']}';
  }

  /// Create entries: teacher (own), principal, administrator.
  /// HOD is view/verify only; students/parents have no access.
  bool get _canWrite {
    final role = _user?.role;
    return role != null && AuthService.canWrite(role, AppModule.logbook);
  }

  bool _canVerify(Map<String, dynamic> entry) {
    final user = _user;
    if (user == null) return false;
    if ((entry['status'] as String? ?? LogbookStatus.pending) !=
        LogbookStatus.pending) {
      return false;
    }
    if (user.role == AppRole.principal) return true;
    if (user.role != AppRole.hod) return false;
    final teacher = _teachers
        .where((t) => t['id'] == entry['teacher_id'])
        .firstOrNull;
    return teacher?['department_id'] == user.departmentId;
  }

  bool _canReview(Map<String, dynamic> entry) {
    return _user?.role == AppRole.principal &&
        (entry['status'] as String? ?? '') == LogbookStatus.verified;
  }

  /// Edit/delete: principal/administrator, or the entry's own teacher.
  /// HODs never edit or delete entries, even their own.
  bool _canEdit(Map<String, dynamic> entry) {
    final user = _user;
    if (user == null) return false;
    if ((entry['status'] as String? ?? LogbookStatus.pending) !=
        LogbookStatus.pending) {
      return false;
    }
    if (AuthService.canManage(user.role)) return true;
    if (user.role != AppRole.teacher) return false;
    return _myTeacher != null && entry['teacher_id'] == _myTeacher!['id'];
  }

  List<Map<String, dynamic>> get _filteredEntries {
    var rows = _entries;
    final role = _user?.role;
    if (role == null || !AuthService.isStaff(role)) {
      return [];
    }
    if (role == AppRole.teacher) {
      // No linked teacher record -> no entries, never everyone's.
      if (_myTeacher == null) return [];
      rows = rows.where((e) => e['teacher_id'] == _myTeacher!['id']).toList();
    } else if (role == AppRole.hod) {
      if (_user?.departmentId == null) return [];
      final deptTeacherIds = _teachers
          .where((t) => t['department_id'] == _user!.departmentId)
          .map((t) => t['id'] as String)
          .toSet();
      rows = rows
          .where((e) => deptTeacherIds.contains(e['teacher_id']))
          .toList();
    }
    if (_teacherFilterId != null) {
      rows = rows.where((e) => e['teacher_id'] == _teacherFilterId).toList();
    }
    if (_statusFilter != null) {
      rows = rows
          .where(
            (e) =>
                (e['status'] as String? ?? LogbookStatus.pending) ==
                _statusFilter,
          )
          .toList();
    }
    if (_fromDate != null) {
      final from = LogbookService.dateKey(_fromDate!);
      rows = rows
          .where((e) => (e['date'] as String).compareTo(from) >= 0)
          .toList();
    }
    if (_toDate != null) {
      final to = LogbookService.dateKey(_toDate!);
      rows = rows
          .where((e) => (e['date'] as String).compareTo(to) <= 0)
          .toList();
    }
    if (_search.isNotEmpty) {
      final q = _search.toLowerCase();
      rows = rows.where((e) {
        final topic = (e['topic_covered'] as String? ?? '').toLowerCase();
        final remarks = (e['remarks'] as String? ?? '').toLowerCase();
        final teacher = _teacherName(e['teacher_id'] as String).toLowerCase();
        return topic.contains(q) || remarks.contains(q) || teacher.contains(q);
      }).toList();
    }
    return rows;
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
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  Future<void> _openEntryForm({Map<String, dynamic>? existing}) async {
    final user = _user;
    if (user == null) return;
    if (existing == null && !_canWrite) {
      _showMessage(
        'You do not have permission to create logbook entries.',
        isError: true,
      );
      return;
    }
    if (existing != null && !_canEdit(existing)) {
      _showMessage(
        'Only the entry\'s teacher, Principal or Administrator can '
        'edit this entry.',
        isError: true,
      );
      return;
    }
    if (user.role == AppRole.teacher && _myTeacher == null) {
      _showMessage(
        'No teacher record is linked to your account, so entries '
        'cannot be saved.',
        isError: true,
      );
      return;
    }
    if (AuthService.canManage(user.role) && _teachers.isEmpty) {
      _showMessage(
        'No teachers found. A teacher must exist before a logbook '
        'entry can be created.',
        isError: true,
      );
      return;
    }
    // Teachers always write as themselves; principal/administrator
    // pick the teacher in the form.
    String? teacherId;
    if (user.role == AppRole.teacher) {
      teacherId = _myTeacher?['id'] as String?;
    } else if (existing != null) {
      teacherId = existing['teacher_id'] as String?;
    } else {
      teacherId = _myTeacher?['id'] as String?;
    }
    DateTime date = existing == null
        ? DateTime.now()
        : DateTime.tryParse(existing['date'] as String? ?? '') ??
              DateTime.now();
    String? lectureId = existing?['lecture_schedule_id'] as String?;
    String activityType =
        existing?['activity_type'] as String? ?? LogbookActivity.lecture;
    if (!LogbookActivity.all.contains(activityType)) {
      activityType = LogbookActivity.lecture;
    }
    final topicController = TextEditingController(
      text: existing?['topic_covered'] as String? ?? '',
    );
    final remarksController = TextEditingController(
      text: existing?['remarks'] as String? ?? '',
    );
    final formKey = GlobalKey<FormState>();

    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          final myLectures = _lectures
              .where((l) => teacherId != null && l['teacher_id'] == teacherId)
              .toList();
          return AlertDialog(
            title: Text(existing == null ? 'New logbook entry' : 'Edit entry'),
            content: Form(
              key: formKey,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (AuthService.canManage(user.role))
                      DropdownButtonFormField<String>(
                        initialValue: _teachers.any((t) => t['id'] == teacherId)
                            ? teacherId
                            : null,
                        decoration: const InputDecoration(labelText: 'Teacher'),
                        items: _teachers
                            .map(
                              (t) => DropdownMenuItem(
                                value: t['id'] as String,
                                child: Text(_teacherName(t['id'] as String)),
                              ),
                            )
                            .toList(),
                        onChanged: (v) => setDialogState(() {
                          teacherId = v;
                          lectureId = null;
                        }),
                        validator: (v) =>
                            v == null ? 'Select a teacher.' : null,
                      ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Date'),
                      subtitle: Text(
                        DateFormat('EEEE, d MMMM yyyy').format(date),
                      ),
                      trailing: OutlinedButton(
                        onPressed: () async {
                          final first = DateTime.now().subtract(
                            const Duration(days: 180),
                          );
                          final last = DateTime.now().add(
                            const Duration(days: 7),
                          );
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: clampPickerDate(date, first, last),
                            firstDate: first,
                            lastDate: last,
                          );
                          if (picked != null) {
                            setDialogState(() => date = picked);
                          }
                        },
                        child: const Text('Change'),
                      ),
                    ),
                    DropdownButtonFormField<String>(
                      initialValue: myLectures.any((l) => l['id'] == lectureId)
                          ? lectureId
                          : null,
                      decoration: const InputDecoration(
                        labelText: 'Linked lecture (optional)',
                      ),
                      items: [
                        const DropdownMenuItem(
                          value: null,
                          child: Text('No linked lecture'),
                        ),
                        ...myLectures.map(
                          (l) => DropdownMenuItem(
                            value: l['id'] as String,
                            child: Text(_lectureLabel(l['id'] as String)),
                          ),
                        ),
                      ],
                      onChanged: (v) => setDialogState(() => lectureId = v),
                    ),
                    if (myLectures.isEmpty)
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text(
                          'No lectures are scheduled for this teacher, '
                          'so the entry will not be linked to a lecture.',
                          style: TextStyle(color: AppTheme.textSecondary),
                        ),
                      ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: activityType,
                      decoration: const InputDecoration(labelText: 'Activity'),
                      items: LogbookActivity.all
                          .map(
                            (a) => DropdownMenuItem(
                              value: a,
                              child: Text(LogbookActivity.label(a)),
                            ),
                          )
                          .toList(),
                      onChanged: (v) => setDialogState(
                        () => activityType = v ?? LogbookActivity.lecture,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: topicController,
                      decoration: const InputDecoration(
                        labelText: 'Topics taught',
                      ),
                      maxLines: 3,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: remarksController,
                      decoration: const InputDecoration(
                        labelText: 'Remarks / academic activities',
                      ),
                      maxLines: 3,
                      validator: (v) {
                        if ((topicController.text.trim().isEmpty) &&
                            (v == null || v.trim().isEmpty)) {
                          return 'Enter topics taught or remarks.';
                        }
                        return null;
                      },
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
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );
    if (saved != true) return;
    final resolvedTeacherId = teacherId;
    if (resolvedTeacherId == null) {
      _showMessage('Select a teacher for this entry.', isError: true);
      return;
    }
    if (lectureId != null &&
        !_lectures.any(
          (l) => l['id'] == lectureId && l['teacher_id'] == resolvedTeacherId,
        )) {
      lectureId = null;
    }
    try {
      if (existing == null) {
        await _service.createEntry(
          createdBy: user,
          teacherId: resolvedTeacherId,
          date: date,
          lectureScheduleId: lectureId,
          topicCovered: topicController.text,
          activityType: activityType,
          remarks: remarksController.text,
        );
        _showMessage('Logbook entry saved.');
      } else {
        await _service.updateEntry(
          updatedBy: user,
          entryId: existing['id'] as String,
          changes: {
            'date': LogbookService.dateKey(date),
            'lecture_schedule_id': lectureId,
            'topic_covered': topicController.text.trim(),
            'activity_type': activityType,
            'remarks': remarksController.text.trim(),
          },
        );
        _showMessage('Logbook entry updated.');
      }
      await _load();
    } on StateError catch (e) {
      _showMessage(friendlyError(e), isError: true);
    } on Exception catch (e) {
      _showMessage(
        'Could not save the entry. ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  Future<void> _deleteEntry(Map<String, dynamic> entry) async {
    final user = _user;
    if (user == null) return;
    if (!_canEdit(entry)) {
      _showMessage(
        'Only the entry\'s teacher, Principal or Administrator can '
        'delete this entry.',
        isError: true,
      );
      return;
    }
    final ok = await _confirm(
      'Delete logbook entry',
      'Delete the entry for ${entry['date']}? This cannot be undone.',
    );
    if (!ok) return;
    try {
      await _service.deleteEntry(
        deletedBy: user,
        entryId: entry['id'] as String,
      );
      _showMessage('Entry deleted.');
      await _load();
    } on Exception catch (e) {
      _showMessage(
        'Could not delete the entry. ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  Future<void> _verifyEntry(Map<String, dynamic> entry) async {
    final user = _user;
    if (user == null) return;
    if (!_canVerify(entry)) {
      _showMessage(
        'Only the HOD of this department or the Principal can verify '
        'this entry.',
        isError: true,
      );
      return;
    }
    try {
      await _service.verifyEntry(
        verifiedBy: user,
        entryId: entry['id'] as String,
      );
      _showMessage('Entry verified.');
      await _load();
    } on StateError catch (e) {
      _showMessage(friendlyError(e), isError: true);
    } on Exception catch (e) {
      _showMessage(
        'Could not verify the entry. ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  Future<void> _reviewEntry(Map<String, dynamic> entry) async {
    final user = _user;
    if (user == null) return;
    if (!_canReview(entry)) {
      _showMessage(
        'Only the Principal can review a verified entry.',
        isError: true,
      );
      return;
    }
    try {
      await _service.reviewEntry(
        reviewedBy: user,
        entryId: entry['id'] as String,
      );
      _showMessage('Entry reviewed.');
      await _load();
    } on StateError catch (e) {
      _showMessage(friendlyError(e), isError: true);
    } on Exception catch (e) {
      _showMessage(
        'Could not review the entry. ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  Future<void> _exportCsv() async {
    final role = _user?.role;
    if (role == null || !AuthService.isStaff(role)) {
      _showMessage(
        'You do not have permission to export the logbook.',
        isError: true,
      );
      return;
    }
    try {
      final rows = _filteredEntries.map((e) {
        return {
          'date': e['date'],
          'teacher_name': _teacherName(e['teacher_id'] as String),
          'topic_covered': e['topic_covered'],
          'activity_type': e['activity_type'],
          'status': e['status'],
          'remarks': e['remarks'],
        };
      }).toList();
      if (rows.isEmpty) {
        _showMessage('Nothing to export yet.');
        return;
      }
      final csv = LogbookService.toCsv(rows);
      final dir = await getApplicationDocumentsDirectory();
      final stamp = DateFormat('yyyyMMdd').format(DateTime.now());
      final file = File('${dir.path}/logbook_$stamp.csv');
      await file.writeAsString(csv);
      _showMessage('CSV saved to ${file.path}');
    } on Exception catch (e) {
      _showMessage('Could not export CSV. ${friendlyError(e)}', isError: true);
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
        title: 'Faculty Logbook',
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (lacksDepartment(user)) {
      return const AppShell(title: 'Faculty Logbook', body: NoDepartmentView());
    }
    if (!AuthService.canAccess(user.role, AppModule.logbook)) {
      return AppShell(
        title: 'Faculty Logbook',
        body: Padding(
          padding: AppTheme.pagePadding,
          child: AppTheme.card(
            child: const Text('You do not have access to the Faculty Logbook.'),
          ),
        ),
      );
    }
    return AppShell(
      title: 'Faculty Logbook',
      actions: [
        IconButton(
          icon: const Icon(Icons.download_outlined),
          tooltip: 'Export CSV',
          onPressed: _exportCsv,
        ),
        IconButton(
          icon: const Icon(Icons.refresh_outlined),
          tooltip: 'Refresh',
          onPressed: _load,
        ),
      ],
      floatingActionButton: _canWrite
          ? FloatingActionButton(
              onPressed: () => _openEntryForm(),
              tooltip: 'New entry',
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
                  if (user.role == AppRole.hod) ...[
                    AppTheme.card(
                      child: const Text(
                        'You can view and verify logbook entries from '
                        'teachers in your department. Entries are '
                        'created by the teachers themselves.',
                        style: TextStyle(color: AppTheme.textSecondary),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  _filters(),
                  const SizedBox(height: 12),
                  if (_filteredEntries.isEmpty)
                    AppTheme.card(
                      child: Text(
                        _entries.isEmpty
                            ? 'No logbook entries have been recorded yet.'
                            : 'No logbook entries match the current '
                                  'filters.',
                        style: const TextStyle(color: AppTheme.textSecondary),
                      ),
                    ),
                  for (final entry in _filteredEntries) _entryCard(entry),
                ],
              ),
            ),
    );
  }

  Widget _filters() {
    // Teachers only ever see their own entries, so no teacher filter;
    // HODs filter within their own department only.
    final showTeacherFilter = _user?.role != AppRole.teacher;
    final filterTeachers = _user?.role == AppRole.hod
        ? _teachers
              .where((t) => t['department_id'] == _user?.departmentId)
              .toList()
        : _teachers;
    return AppTheme.card(
      child: Column(
        children: [
          TextField(
            decoration: const InputDecoration(
              labelText: 'Search topic, remarks or teacher',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (v) => setState(() => _search = v),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              if (showTeacherFilter) ...[
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue:
                        filterTeachers.any((t) => t['id'] == _teacherFilterId)
                        ? _teacherFilterId
                        : null,
                    decoration: const InputDecoration(labelText: 'Teacher'),
                    items: [
                      const DropdownMenuItem(
                        value: null,
                        child: Text('All teachers'),
                      ),
                      ...filterTeachers.map(
                        (t) => DropdownMenuItem(
                          value: t['id'] as String,
                          child: Text(_teacherName(t['id'] as String)),
                        ),
                      ),
                    ],
                    onChanged: (v) => setState(() => _teacherFilterId = v),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: safeDropdownValue(_statusFilter, [
                    null,
                    ...LogbookStatus.all,
                  ]),
                  decoration: const InputDecoration(
                    labelText: 'Status',
                    hintText: 'Select a status',
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('All statuses'),
                    ),
                    ...LogbookStatus.all.map(
                      (s) => DropdownMenuItem(
                        value: s,
                        child: Text(LogbookStatus.label(s)),
                      ),
                    ),
                  ],
                  onChanged: (v) => setState(() => _statusFilter = v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () async {
                    final first = DateTime.now().subtract(
                      const Duration(days: 365),
                    );
                    final last = DateTime.now();
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: clampPickerDate(
                        _fromDate ?? last,
                        first,
                        last,
                      ),
                      firstDate: first,
                      lastDate: last,
                    );
                    if (picked != null) {
                      setState(() => _fromDate = picked);
                    }
                  },
                  child: Text(
                    _fromDate == null
                        ? 'From date'
                        : DateFormat('d MMM yyyy').format(_fromDate!),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton(
                  onPressed: () async {
                    final first = DateTime.now().subtract(
                      const Duration(days: 365),
                    );
                    final last = DateTime.now();
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: clampPickerDate(
                        _toDate ?? last,
                        first,
                        last,
                      ),
                      firstDate: first,
                      lastDate: last,
                    );
                    if (picked != null) {
                      setState(() => _toDate = picked);
                    }
                  },
                  child: Text(
                    _toDate == null
                        ? 'To date'
                        : DateFormat('d MMM yyyy').format(_toDate!),
                  ),
                ),
              ),
              if (_fromDate != null || _toDate != null)
                TextButton(
                  onPressed: () => setState(() {
                    _fromDate = null;
                    _toDate = null;
                  }),
                  child: const Text('Clear'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _entryCard(Map<String, dynamic> entry) {
    final status = entry['status'] as String? ?? LogbookStatus.pending;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AppTheme.card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _teacherName(entry['teacher_id'] as String),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                AppTheme.statusChip(
                  LogbookStatus.label(status),
                  status == LogbookStatus.reviewed
                      ? AppTheme.success
                      : status == LogbookStatus.verified
                      ? AppTheme.warning
                      : AppTheme.textSecondary,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${entry['date']} • '
              '${LogbookActivity.label(entry['activity_type'] as String? ?? 'lecture')}',
              style: const TextStyle(color: AppTheme.textSecondary),
            ),
            Text(
              _lectureLabel(entry['lecture_schedule_id'] as String?),
              style: const TextStyle(color: AppTheme.textSecondary),
            ),
            if ((entry['topic_covered'] as String?)?.isNotEmpty ?? false) ...[
              const SizedBox(height: 8),
              Text(entry['topic_covered'] as String),
            ],
            if ((entry['remarks'] as String?)?.isNotEmpty ?? false) ...[
              const SizedBox(height: 4),
              Text(
                entry['remarks'] as String,
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                if (_canVerify(entry))
                  ElevatedButton(
                    onPressed: () => _verifyEntry(entry),
                    child: const Text('Verify (HOD)'),
                  ),
                if (_canReview(entry))
                  ElevatedButton(
                    onPressed: () => _reviewEntry(entry),
                    child: const Text('Review (Principal)'),
                  ),
                if (_canEdit(entry))
                  OutlinedButton(
                    onPressed: () => _openEntryForm(existing: entry),
                    child: const Text('Edit'),
                  ),
                if (_canEdit(entry))
                  TextButton(
                    onPressed: () => _deleteEntry(entry),
                    child: const Text(
                      'Delete',
                      style: TextStyle(color: AppTheme.error),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
