import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:go_router/go_router.dart';

import '../../core/app_errors.dart';
import '../../core/theme/app_theme.dart';
import '../../models/models.dart';
import '../../services/audit_service.dart';
import '../../services/auth_service.dart';
import '../../services/database_service.dart';
import '../../widgets/app_shell.dart';

/// Principal Control Center.
///
/// Principal only. 24 control areas, each with view / create / edit /
/// archive / restore. Deletion is always a soft delete (archived,
/// restorable). Every change is written to the audit log, and the
/// audit history is viewable from the Audit History tile.
class AdminPage extends StatefulWidget {
  const AdminPage({super.key});

  @override
  State<AdminPage> createState() => _AdminPageState();
}

class _AreaConfig {
  final String label;
  final IconData icon;
  final String table;
  final String displayField;
  final List<_FieldSpec> fields;
  final bool canCreate;
  final Map<String, dynamic>? filter;
  final String? createHint;

  const _AreaConfig({
    required this.label,
    required this.icon,
    required this.table,
    required this.displayField,
    required this.fields,
    this.canCreate = false,
    this.filter,
    this.createHint,
  });
}

class _FieldSpec {
  final String key;
  final String label;
  final bool isNumber;
  final bool isBool;

  const _FieldSpec(
    this.key,
    this.label, {
    this.isNumber = false,
    this.isBool = false,
  });
}

const List<_AreaConfig> _areas = [
  _AreaConfig(
    label: 'Student',
    icon: Icons.people_outlined,
    table: 'students',
    displayField: 'roll_number',
    fields: [
      _FieldSpec('roll_number', 'Roll number'),
      _FieldSpec('guardian_name', 'Guardian name'),
      _FieldSpec('guardian_phone', 'Guardian phone'),
      _FieldSpec(
        'admission_status',
        'Status (enrolled/suspended/alumni/transferred)',
      ),
    ],
    createHint: 'Create students from the Students module.',
  ),
  _AreaConfig(
    label: 'Faculty',
    icon: Icons.school_outlined,
    table: 'teachers',
    displayField: 'employee_id',
    fields: [
      _FieldSpec('employee_id', 'Employee ID'),
      _FieldSpec('designation', 'Designation'),
      _FieldSpec('qualification', 'Qualification'),
      _FieldSpec('phone', 'Phone'),
    ],
    createHint: 'Create faculty from the Faculty module.',
  ),
  _AreaConfig(
    label: 'HOD',
    icon: Icons.manage_accounts_outlined,
    table: 'users',
    displayField: 'full_name',
    filter: {'role': 'hod'},
    fields: [
      _FieldSpec('full_name', 'Full name'),
      _FieldSpec('email', 'Email'),
      _FieldSpec('is_active', 'Active', isBool: true),
    ],
    createHint: 'HOD accounts are created by the administrator.',
  ),
  _AreaConfig(
    label: 'Administrator',
    icon: Icons.admin_panel_settings_outlined,
    table: 'users',
    displayField: 'full_name',
    filter: {'role': 'administrator'},
    fields: [
      _FieldSpec('full_name', 'Full name'),
      _FieldSpec('email', 'Email'),
      _FieldSpec('is_active', 'Active', isBool: true),
    ],
    createHint: 'Administrator accounts are created by the principal.',
  ),
  _AreaConfig(
    label: 'Department',
    icon: Icons.account_balance_outlined,
    table: 'departments',
    displayField: 'name',
    fields: [_FieldSpec('name', 'Name'), _FieldSpec('code', 'Code')],
    canCreate: true,
  ),
  _AreaConfig(
    label: 'Course',
    icon: Icons.class_outlined,
    table: 'courses',
    displayField: 'name',
    fields: [
      _FieldSpec('name', 'Name'),
      _FieldSpec('code', 'Code'),
      _FieldSpec('duration_years', 'Duration (years)', isNumber: true),
    ],
    canCreate: true,
  ),
  _AreaConfig(
    label: 'Academic Year',
    icon: Icons.calendar_month_outlined,
    table: 'academic_years',
    displayField: 'label',
    fields: [
      _FieldSpec('label', 'Label (e.g. 2026-27)'),
      _FieldSpec('start_date', 'Start date (YYYY-MM-DD)'),
      _FieldSpec('end_date', 'End date (YYYY-MM-DD)'),
      _FieldSpec('is_current', 'Current year', isBool: true),
    ],
    canCreate: true,
  ),
  _AreaConfig(
    label: 'Attendance',
    icon: Icons.check_circle_outlined,
    table: 'attendance_records',
    displayField: 'status',
    fields: [_FieldSpec('status', 'Status (present/absent/late/excused)')],
  ),
  _AreaConfig(
    label: 'Timetable',
    icon: Icons.schedule_outlined,
    table: 'lecture_schedules',
    displayField: 'start_time',
    fields: [
      _FieldSpec('day_of_week', 'Day of week (1=Mon … 7=Sun)', isNumber: true),
      _FieldSpec('start_time', 'Start time (HH:MM)'),
      _FieldSpec('end_time', 'End time (HH:MM)'),
    ],
  ),
  _AreaConfig(
    label: 'Syllabus',
    icon: Icons.menu_book_outlined,
    table: 'syllabus_units',
    displayField: 'title',
    fields: [
      _FieldSpec('title', 'Unit title'),
      _FieldSpec('unit_number', 'Unit number', isNumber: true),
    ],
    canCreate: true,
  ),
  _AreaConfig(
    label: 'Examination',
    icon: Icons.assignment_outlined,
    table: 'examinations',
    displayField: 'title',
    fields: [
      _FieldSpec('title', 'Title'),
      _FieldSpec('total_marks', 'Total marks', isNumber: true),
      _FieldSpec('duration_minutes', 'Duration (minutes)', isNumber: true),
    ],
  ),
  _AreaConfig(
    label: 'Admission',
    icon: Icons.how_to_reg_outlined,
    table: 'admissions',
    displayField: 'applicant_name',
    fields: [
      _FieldSpec('applicant_name', 'Applicant name'),
      _FieldSpec('email', 'Email'),
      _FieldSpec('phone', 'Phone'),
      _FieldSpec('status', 'Status'),
    ],
    createHint: 'New applications come from the Admissions module.',
  ),
  _AreaConfig(
    label: 'Fee',
    icon: Icons.payment_outlined,
    table: 'fee_structures',
    displayField: 'total_fee',
    fields: [
      _FieldSpec('tuition_fee', 'Tuition fee (Rs)', isNumber: true),
      _FieldSpec('exam_fee', 'Exam fee (Rs)', isNumber: true),
      _FieldSpec('other_fee', 'Other fee (Rs)', isNumber: true),
    ],
    createHint: 'Create fee structures from the Fees module.',
  ),
  _AreaConfig(
    label: 'Notice',
    icon: Icons.campaign_outlined,
    table: 'notices',
    displayField: 'title',
    fields: [
      _FieldSpec('title', 'Title'),
      _FieldSpec('body', 'Body'),
      _FieldSpec('category', 'Category'),
      _FieldSpec('is_pinned', 'Pinned', isBool: true),
    ],
    canCreate: true,
  ),
  _AreaConfig(
    label: 'Notes',
    icon: Icons.note_outlined,
    table: 'study_materials',
    displayField: 'title',
    fields: [
      _FieldSpec('title', 'Title'),
      _FieldSpec('description', 'Description'),
      _FieldSpec('file_name', 'File name'),
    ],
  ),
  _AreaConfig(
    label: 'Feedback',
    icon: Icons.feedback_outlined,
    table: 'feedback_forms',
    displayField: 'title',
    fields: [
      _FieldSpec('title', 'Title'),
      _FieldSpec('description', 'Description'),
      _FieldSpec('is_active', 'Active', isBool: true),
    ],
  ),
  _AreaConfig(
    label: 'Event',
    icon: Icons.event_outlined,
    table: 'events',
    displayField: 'title',
    fields: [
      _FieldSpec('title', 'Title'),
      _FieldSpec('description', 'Description'),
      _FieldSpec('venue', 'Venue'),
      _FieldSpec('event_type', 'Type'),
      _FieldSpec('starts_at', 'Starts at (YYYY-MM-DD HH:MM)'),
    ],
    canCreate: true,
  ),
  _AreaConfig(
    label: 'Assignment',
    icon: Icons.task_outlined,
    table: 'assignments',
    displayField: 'title',
    fields: [
      _FieldSpec('title', 'Title'),
      _FieldSpec('description', 'Description'),
      _FieldSpec('total_marks', 'Total marks', isNumber: true),
    ],
  ),
  _AreaConfig(
    label: 'Leave',
    icon: Icons.time_to_leave_outlined,
    table: 'leave_applications',
    displayField: 'leave_type',
    fields: [
      _FieldSpec('leave_type', 'Leave type'),
      _FieldSpec('reason', 'Reason'),
      _FieldSpec('status', 'Status (pending/approved/rejected)'),
    ],
  ),
  _AreaConfig(
    label: 'Notification',
    icon: Icons.notifications_outlined,
    table: 'notifications',
    displayField: 'title',
    fields: [_FieldSpec('title', 'Title'), _FieldSpec('body', 'Body')],
  ),
  _AreaConfig(
    label: 'Backup',
    icon: Icons.backup_outlined,
    table: 'backup_logs',
    displayField: 'backup_type',
    fields: [],
  ),
  _AreaConfig(
    label: 'App Settings',
    icon: Icons.settings_outlined,
    table: 'app_settings',
    displayField: 'key',
    fields: [
      _FieldSpec('key', 'Key'),
      _FieldSpec('value', 'Value (stored as JSON)'),
    ],
    canCreate: true,
  ),
];

class _AdminPageState extends State<AdminPage> {
  int _selectedArea = -1; // -1 = grid, -2 = audit history, -3 = security

  @override
  Widget build(BuildContext context) {
    // Principal only by design — administrators do not get this page.
    if (AuthService.instance.currentUser?.role != AppRole.principal) {
      return AppShell(
        title: 'Admin',
        body: Padding(
          padding: AppTheme.pagePadding,
          child: Center(
            child: AppTheme.card(
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.lock_outlined,
                    size: 48,
                    color: AppTheme.textSecondary,
                  ),
                  SizedBox(height: 16),
                  Text(
                    'Principal only',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                  SizedBox(height: 8),
                  Text(
                    'The Principal Control Center is only available to the Principal.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppTheme.textSecondary),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (_selectedArea == -2) {
      return AppShell(
        title: 'Audit History',
        body: _AuditHistoryView(
          onBack: () => setState(() => _selectedArea = -1),
        ),
      );
    }
    if (_selectedArea == -3) {
      return AppShell(
        title: 'Security',
        body: _SecurityView(onBack: () => setState(() => _selectedArea = -1)),
      );
    }
    if (_selectedArea >= 0) {
      final area = _areas[_selectedArea];
      return AppShell(
        title: area.label,
        body: _AreaManager(
          area: area,
          onBack: () => setState(() => _selectedArea = -1),
        ),
      );
    }

    return AppShell(
      title: 'Principal Control Center',
      body: SingleChildScrollView(
        padding: AppTheme.pagePadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'All control areas. Deleting archives a record — '
              'nothing is permanently removed, and archived records can '
              'be restored.',
              style: TextStyle(color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 16),
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              childAspectRatio: 1.5,
              children: [
                for (var i = 0; i < _areas.length; i++)
                  _AreaTile(
                    area: _areas[i],
                    onTap: () => setState(() => _selectedArea = i),
                  ),
                _SimpleTile(
                  label: 'Reports',
                  icon: Icons.bar_chart_outlined,
                  onTap: () => context.go('/reports'),
                ),
                _SimpleTile(
                  label: 'Security',
                  icon: Icons.security_outlined,
                  onTap: () => setState(() => _selectedArea = -3),
                ),
                _SimpleTile(
                  label: 'Audit History',
                  icon: Icons.history_outlined,
                  onTap: () => setState(() => _selectedArea = -2),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AreaTile extends StatelessWidget {
  final _AreaConfig area;
  final VoidCallback onTap;

  const _AreaTile({required this.area, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return AppTheme.card(
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(area.icon, size: 28, color: AppTheme.textSecondary),
            const SizedBox(height: 8),
            Text(
              area.label,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ],
        ),
      ),
    );
  }
}

class _SimpleTile extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  const _SimpleTile({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AppTheme.card(
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 28, color: AppTheme.textSecondary),
            const SizedBox(height: 8),
            Text(
              label,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ],
        ),
      ),
    );
  }
}

/// Generic manager for one control area: list, view, create, edit,
/// archive, restore.
class _AreaManager extends StatefulWidget {
  final _AreaConfig area;
  final VoidCallback onBack;

  const _AreaManager({required this.area, required this.onBack});

  @override
  State<_AreaManager> createState() => _AreaManagerState();
}

class _AreaManagerState extends State<_AreaManager> {
  bool _loading = true;
  String? _error;
  bool _showArchived = false;
  List<Map<String, dynamic>> _rows = [];
  Map<String, Map<String, dynamic>> _usersById = {};

  User get _user => AuthService.instance.currentUser!;
  bool get _isPrincipal =>
      AuthService.instance.currentUser?.role == AppRole.principal;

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
      final db = DatabaseService.instance;
      final rows = await db.fetchAll(
        widget.area.table,
        equals: widget.area.filter,
        orderBy: 'created_at',
        ascending: false,
      );
      final users = await db.fetchAll('users');
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _usersById = {for (final u in users) u['id'] as String: u};
        _loading = false;
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load ${widget.area.label}: ${friendlyError(e)}';
      });
    }
  }

  List<Map<String, dynamic>> get _visible {
    var rows = _rows;
    if (!_showArchived) {
      rows = rows.where((r) => r['is_deleted'] != true).toList();
    }
    return rows;
  }

  String _displayFor(Map<String, dynamic> row) {
    // Students / teachers show the linked person's name.
    if (widget.area.table == 'students' || widget.area.table == 'teachers') {
      final user = _usersById[row['user_id'] as String?];
      final name = user?['full_name'] as String? ?? 'Unknown';
      return '$name (${row[widget.area.displayField] ?? ''})';
    }
    if (widget.area.table == 'attendance_records') {
      return '${row['status']} — student ${row['student_id']}';
    }
    if (widget.area.table == 'fee_structures') {
      return 'Total fee Rs ${row['total_fee'] ?? row[widget.area.displayField]}';
    }
    if (widget.area.table == 'backup_logs') {
      return '${row['backup_type']} — ${row['status']}';
    }
    final value = row[widget.area.displayField];
    return value == null ? (row['id'] as String? ?? '') : value.toString();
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

  Future<void> _archive(Map<String, dynamic> row) async {
    if (!_isPrincipal) {
      _snack('Only the Principal can archive records.', isError: true);
      return;
    }
    final ok = await _confirm(
      'Archive record',
      'Archive "${_displayFor(row)}"? It stays restorable.',
    );
    if (!ok) return;
    try {
      await DatabaseService.instance.update(
        widget.area.table,
        row['id'] as String,
        {'is_deleted': true, 'deleted_at': DateTime.now().toIso8601String()},
      );
      await AuditService.instance.logChange(
        user: _user,
        recordType: widget.area.table,
        recordId: row['id'] as String,
        action: 'archive',
        oldValue: {'is_deleted': false},
        newValue: {'is_deleted': true},
      );
      _snack('Record archived.');
      await _load();
    } on Exception catch (e) {
      _snack('Could not archive: ${friendlyError(e)}', isError: true);
    }
  }

  Future<void> _restore(Map<String, dynamic> row) async {
    if (!_isPrincipal) {
      _snack('Only the Principal can restore records.', isError: true);
      return;
    }
    try {
      await DatabaseService.instance.update(
        widget.area.table,
        row['id'] as String,
        {'is_deleted': false, 'deleted_at': null},
      );
      await AuditService.instance.logChange(
        user: _user,
        recordType: widget.area.table,
        recordId: row['id'] as String,
        action: 'restore',
        oldValue: {'is_deleted': true},
        newValue: {'is_deleted': false},
      );
      _snack('Record restored.');
      await _load();
    } on Exception catch (e) {
      _snack('Could not restore: ${friendlyError(e)}', isError: true);
    }
  }

  Future<void> _openEditor({Map<String, dynamic>? existing}) async {
    if (!_isPrincipal) {
      _snack('Only the Principal can edit records here.', isError: true);
      return;
    }
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) =>
          _RecordEditorDialog(area: widget.area, existing: existing),
    );
    if (saved == true) await _load();
  }

  void _showDetails(Map<String, dynamic> row) {
    final entries = row.entries
        .where((e) => e.value != null)
        .map((e) => MapEntry(e.key, e.value.toString()))
        .toList();
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_displayFor(row)),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final e in entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 130,
                        child: Text(
                          e.key,
                          style: const TextStyle(
                            color: AppTheme.textSecondary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Expanded(child: Text(e.value)),
                    ],
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
          if (_isPrincipal &&
              row['is_deleted'] != true &&
              widget.area.fields.isNotEmpty)
            ElevatedButton(
              onPressed: () {
                Navigator.of(context).pop();
                _openEditor(existing: row);
              },
              child: const Text('Edit'),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = _visible;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Row(
            children: [
              TextButton.icon(
                onPressed: widget.onBack,
                icon: const Icon(Icons.arrow_back),
                label: const Text('All areas'),
              ),
              const Spacer(),
              Text(
                '${rows.length} record(s)',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              TextButton(
                onPressed: () => setState(() => _showArchived = !_showArchived),
                child: Text(_showArchived ? 'Hide archived' : 'Show archived'),
              ),
            ],
          ),
        ),
        if (widget.area.createHint != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              widget.area.createHint!,
              style: const TextStyle(color: AppTheme.textSecondary),
            ),
          ),
        if (_isPrincipal && widget.area.canCreate)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () => _openEditor(),
                icon: const Icon(Icons.add),
                label: Text('Add ${widget.area.label}'),
              ),
            ),
          ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
              ? Center(
                  child: Padding(
                    padding: AppTheme.pagePadding,
                    child: Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppTheme.error),
                    ),
                  ),
                )
              : rows.isEmpty
              ? const Center(
                  child: Text(
                    'No records in this area yet.',
                    style: TextStyle(color: AppTheme.textSecondary),
                  ),
                )
              : ListView.builder(
                  padding: AppTheme.pagePadding,
                  itemCount: rows.length,
                  itemBuilder: (context, index) {
                    final row = rows[index];
                    final archived = row['is_deleted'] == true;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: AppTheme.card(
                        child: InkWell(
                          onTap: () => _showDetails(row),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _displayFor(row),
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium,
                                    ),
                                    Text(
                                      'ID: ${row['id']}',
                                      style: const TextStyle(
                                        color: AppTheme.textSecondary,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (archived)
                                AppTheme.statusChip(
                                  'Archived',
                                  AppTheme.textSecondary,
                                ),
                              if (_isPrincipal &&
                                  !archived &&
                                  widget.area.fields.isNotEmpty)
                                TextButton(
                                  onPressed: () => _openEditor(existing: row),
                                  child: const Text('Edit'),
                                ),
                              if (_isPrincipal && !archived)
                                TextButton(
                                  onPressed: () => _archive(row),
                                  child: const Text(
                                    'Archive',
                                    style: TextStyle(color: AppTheme.error),
                                  ),
                                )
                              else if (_isPrincipal)
                                TextButton(
                                  onPressed: () => _restore(row),
                                  child: const Text('Restore'),
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// Generic create/edit dialog for one record, driven by the area's
/// field specs. Bool fields render as switches; number fields are
/// validated as numbers.
class _RecordEditorDialog extends StatefulWidget {
  final _AreaConfig area;
  final Map<String, dynamic>? existing;

  const _RecordEditorDialog({required this.area, required this.existing});

  @override
  State<_RecordEditorDialog> createState() => _RecordEditorDialogState();
}

class _RecordEditorDialogState extends State<_RecordEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final Map<String, TextEditingController> _controllers;
  late final Map<String, bool> _bools;
  bool _saving = false;
  String? _saveError;
  List<Map<String, dynamic>> _departments = [];
  List<Map<String, dynamic>> _subjects = [];
  String? _departmentId;
  String? _subjectId;

  User get _user => AuthService.instance.currentUser!;
  bool get _isNew => widget.existing == null;

  @override
  void initState() {
    super.initState();
    _controllers = {};
    _bools = {};
    for (final field in widget.area.fields) {
      if (field.isBool) {
        _bools[field.key] = widget.existing?[field.key] as bool? ?? false;
      } else {
        _controllers[field.key] = TextEditingController(
          text: widget.existing?[field.key]?.toString() ?? '',
        );
      }
    }
    _departmentId = widget.existing?['department_id'] as String?;
    _subjectId = widget.existing?['subject_id'] as String?;
    _loadReferences();
  }

  Future<void> _loadReferences() async {
    if (widget.area.table != 'courses' &&
        widget.area.table != 'syllabus_units') {
      return;
    }
    try {
      final db = DatabaseService.instance;
      final departments = await db.fetchAll('departments');
      final subjects = await db.fetchAll('subjects');
      if (!mounted) return;
      setState(() {
        _departments = departments;
        _subjects = subjects;
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(
        () => _saveError = 'Could not load options: ${friendlyError(e)}',
      );
    }
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (AuthService.instance.currentUser?.role != AppRole.principal) {
      setState(() => _saveError = 'Only the Principal can save records here.');
      return;
    }
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _saveError = null;
    });
    final changes = <String, dynamic>{};
    for (final field in widget.area.fields) {
      if (field.isBool) {
        changes[field.key] = _bools[field.key];
      } else if (field.isNumber) {
        final text = _controllers[field.key]!.text.trim();
        changes[field.key] = text.isEmpty ? null : num.tryParse(text);
      } else if (widget.area.table == 'app_settings' && field.key == 'value') {
        final text = _controllers[field.key]!.text.trim();
        try {
          changes[field.key] = jsonDecode(text);
        } on FormatException {
          setState(() {
            _saving = false;
            _saveError = 'Value must be valid JSON, e.g. "text", 123 or true.';
          });
          return;
        }
      } else {
        changes[field.key] = _controllers[field.key]!.text.trim();
      }
    }
    // Required references that the generic field list does not cover.
    if (widget.area.table == 'courses') {
      if (_departmentId == null) {
        setState(() {
          _saving = false;
          _saveError = 'Select a department for the course.';
        });
        return;
      }
      changes['department_id'] = _departmentId;
    }
    if (widget.area.table == 'syllabus_units') {
      if (_subjectId == null) {
        setState(() {
          _saving = false;
          _saveError = 'Select a subject for the unit.';
        });
        return;
      }
      changes['subject_id'] = _subjectId;
    }
    if (widget.area.table == 'notices' && _isNew) {
      changes['author_user_id'] = _user.id;
    }
    try {
      final db = DatabaseService.instance;
      if (widget.existing == null) {
        // New rows need the table's required references filled by the
        // owning module where they exist; here only self-contained
        // areas offer create, so the field set is complete.
        final saved = await db.insert(widget.area.table, changes);
        await AuditService.instance.logChange(
          user: _user,
          recordType: widget.area.table,
          recordId: saved['id'] as String,
          action: 'create',
          newValue: changes,
        );
      } else {
        await db.update(
          widget.area.table,
          widget.existing!['id'] as String,
          changes,
        );
        await AuditService.instance.logChange(
          user: _user,
          recordType: widget.area.table,
          recordId: widget.existing!['id'] as String,
          action: 'update',
          oldValue: {for (final k in changes.keys) k: widget.existing![k]},
          newValue: changes,
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = 'Could not save: ${friendlyError(e)}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isNew = widget.existing == null;
    return AlertDialog(
      title: Text('${isNew ? 'Add' : 'Edit'} ${widget.area.label}'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.area.table == 'courses') ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: DropdownButtonFormField<String>(
                    // Only pass a value that exists in the loaded items;
                    // options load asynchronously.
                    key: ValueKey('dept-${_departments.length}'),
                    initialValue:
                        _departments.any((d) => d['id'] == _departmentId)
                        ? _departmentId
                        : null,
                    decoration: const InputDecoration(
                      labelText: 'Department *',
                      hintText: 'Select a department',
                    ),
                    items: _departments
                        .map(
                          (d) => DropdownMenuItem<String>(
                            value: d['id'] as String,
                            child: Text(d['name'] as String),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => setState(() => _departmentId = v),
                    validator: (v) => v == null ? 'Required' : null,
                  ),
                ),
                if (_departments.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: Text(
                      'No departments yet — create a department first, '
                      'then add the course.',
                      style: TextStyle(color: AppTheme.textSecondary),
                    ),
                  ),
              ],
              if (widget.area.table == 'syllabus_units') ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: DropdownButtonFormField<String>(
                    key: ValueKey('subj-${_subjects.length}'),
                    initialValue: _subjects.any((s) => s['id'] == _subjectId)
                        ? _subjectId
                        : null,
                    decoration: const InputDecoration(
                      labelText: 'Subject *',
                      hintText: 'Select a subject',
                    ),
                    items: _subjects
                        .map(
                          (s) => DropdownMenuItem<String>(
                            value: s['id'] as String,
                            child: Text('${s['code']} — ${s['name']}'),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => setState(() => _subjectId = v),
                    validator: (v) => v == null ? 'Required' : null,
                  ),
                ),
                if (_subjects.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: Text(
                      'No subjects yet — subjects must exist before a '
                      'syllabus unit can be added.',
                      style: TextStyle(color: AppTheme.textSecondary),
                    ),
                  ),
              ],
              for (final field in widget.area.fields)
                if (field.isBool)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(field.label),
                    value: _bools[field.key] ?? false,
                    onChanged: (v) => setState(() => _bools[field.key] = v),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: TextFormField(
                      controller: _controllers[field.key],
                      decoration: InputDecoration(labelText: field.label),
                      keyboardType: field.isNumber
                          ? const TextInputType.numberWithOptions(decimal: true)
                          : TextInputType.text,
                      maxLines:
                          field.key == 'body' || field.key == 'description'
                          ? 3
                          : 1,
                      validator: (v) {
                        final text = v?.trim() ?? '';
                        // Fields the database requires (NOT NULL) must
                        // not be saved empty.
                        const requiredKeys = {
                          'name',
                          'code',
                          'label',
                          'start_date',
                          'end_date',
                          'title',
                          'body',
                          'key',
                          'value',
                          'starts_at',
                          'full_name',
                          'email',
                          'roll_number',
                          'employee_id',
                          'unit_number',
                        };
                        if (requiredKeys.contains(field.key) && text.isEmpty) {
                          return 'Required';
                        }
                        if (field.isNumber &&
                            text.isNotEmpty &&
                            num.tryParse(text) == null) {
                          return 'Enter a valid number';
                        }
                        if (field.key == 'email' &&
                            text.isNotEmpty &&
                            !text.contains('@')) {
                          return 'Enter a valid email';
                        }
                        return null;
                      },
                    ),
                  ),
              if (_saveError != null) ...[
                const SizedBox(height: 12),
                Text(
                  _saveError!,
                  style: const TextStyle(color: AppTheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Save'),
        ),
      ],
    );
  }
}

/// Audit history view: recent audit entries across the college.
class _AuditHistoryView extends StatefulWidget {
  final VoidCallback onBack;

  const _AuditHistoryView({required this.onBack});

  @override
  State<_AuditHistoryView> createState() => _AuditHistoryViewState();
}

class _AuditHistoryViewState extends State<_AuditHistoryView> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _entries = [];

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
      final entries = await AuditService.instance.recent(limit: 100);
      if (!mounted) return;
      setState(() {
        _entries = entries;
        _loading = false;
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load audit history: ${friendlyError(e)}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Row(
            children: [
              TextButton.icon(
                onPressed: widget.onBack,
                icon: const Icon(Icons.arrow_back),
                label: const Text('All areas'),
              ),
              const Spacer(),
              Text(
                '${_entries.length} entr(ies)',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ],
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
              ? Center(
                  child: Padding(
                    padding: AppTheme.pagePadding,
                    child: Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppTheme.error),
                    ),
                  ),
                )
              : _entries.isEmpty
              ? const Center(
                  child: Text(
                    'No audit entries yet. Changes made in the '
                    'app appear here.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppTheme.textSecondary),
                  ),
                )
              : ListView.builder(
                  padding: AppTheme.pagePadding,
                  itemCount: _entries.length,
                  itemBuilder: (context, index) {
                    final e = _entries[index];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: AppTheme.card(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${e['action']} • ${e['record_type']}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium,
                                  ),
                                ),
                                AppTheme.statusChip(
                                  e['approval_status'] as String? ?? 'approved',
                                  AppTheme.success,
                                ),
                              ],
                            ),
                            Text(
                              'Record: ${e['record_id']}',
                              style: const TextStyle(
                                color: AppTheme.textSecondary,
                              ),
                            ),
                            Text(
                              'By ${e['user_role'] ?? '—'} '
                              '(${e['user_id'] ?? '—'}) • '
                              '${(e['created_at'] as String? ?? '').split('T').first}',
                              style: const TextStyle(
                                color: AppTheme.textSecondary,
                              ),
                            ),
                            if (e['reason'] != null)
                              Text('Reason: ${e['reason']}'),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// Security view: user accounts (activate/deactivate) + login history.
class _SecurityView extends StatefulWidget {
  final VoidCallback onBack;

  const _SecurityView({required this.onBack});

  @override
  State<_SecurityView> createState() => _SecurityViewState();
}

class _SecurityViewState extends State<_SecurityView> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _users = [];
  List<LoginHistoryEntry> _history = [];

  User get _user => AuthService.instance.currentUser!;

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
      final users = await DatabaseService.instance.fetchAll('users');
      final history = await AuthService.instance.loginHistory();
      if (!mounted) return;
      setState(() {
        _users = users;
        _history = history;
        _loading = false;
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load security data: ${friendlyError(e)}';
      });
    }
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

  Future<void> _toggleActive(Map<String, dynamic> userRow) async {
    if (AuthService.instance.currentUser?.role != AppRole.principal) {
      _snack('Only the Principal can change account status.', isError: true);
      return;
    }
    if (userRow['id'] == _user.id) {
      _snack('You cannot deactivate your own account.', isError: true);
      return;
    }
    final active = userRow['is_active'] == true;
    try {
      final error = await AuthService.instance.setAccountActive(
        userRow['id'] as String,
        !active,
      );
      if (error != null) {
        _snack(error, isError: true);
        return;
      }
      await AuditService.instance.logChange(
        user: _user,
        recordType: 'users',
        recordId: userRow['id'] as String,
        action: active ? 'deactivate' : 'activate',
        oldValue: {'is_active': active},
        newValue: {'is_active': !active},
      );
      _snack('Account ${active ? 'deactivated' : 'activated'}.');
      await _load();
    } on Exception catch (e) {
      _snack(
        'Could not update the account: ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return _loading
        ? const Center(child: CircularProgressIndicator())
        : _error != null
        ? Center(
            child: Padding(
              padding: AppTheme.pagePadding,
              child: Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppTheme.error),
              ),
            ),
          )
        : SingleChildScrollView(
            padding: AppTheme.pagePadding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    TextButton.icon(
                      onPressed: widget.onBack,
                      icon: const Icon(Icons.arrow_back),
                      label: const Text('All areas'),
                    ),
                  ],
                ),
                Text(
                  'User accounts (${_users.length})',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                if (_users.isEmpty)
                  const Text(
                    'No user accounts found.',
                    style: TextStyle(color: AppTheme.textSecondary),
                  ),
                for (final u in _users)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: AppTheme.card(
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  u['full_name'] as String? ?? '',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium,
                                ),
                                Text(
                                  '${u['email']} • ${u['role']}',
                                  style: const TextStyle(
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          AppTheme.statusChip(
                            u['is_active'] == true ? 'Active' : 'Deactivated',
                            u['is_active'] == true
                                ? AppTheme.success
                                : AppTheme.error,
                          ),
                          const SizedBox(width: 8),
                          TextButton(
                            onPressed: u['id'] == _user.id
                                ? null
                                : () => _toggleActive(u),
                            child: Text(
                              u['is_active'] == true
                                  ? 'Deactivate'
                                  : 'Activate',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 16),
                Text(
                  'Login history (${_history.length})',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                if (_history.isEmpty)
                  const Text(
                    'No login attempts recorded yet.',
                    style: TextStyle(color: AppTheme.textSecondary),
                  )
                else
                  for (final h in _history.take(20))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: AppTheme.card(
                        child: Row(
                          children: [
                            Icon(
                              h.success
                                  ? Icons.check_circle
                                  : Icons.cancel_outlined,
                              color: h.success
                                  ? AppTheme.success
                                  : AppTheme.error,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(h.email),
                                  Text(
                                    DateFormat('d MMM yyyy, h:mm a')
                                        .format(h.at),
                                    style: const TextStyle(
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
                                  if (h.reason != null)
                                    Text(
                                      h.reason!,
                                      style: const TextStyle(
                                        color: AppTheme.textSecondary,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
              ],
            ),
          );
  }
}
