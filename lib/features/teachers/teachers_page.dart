import 'package:flutter/material.dart';

import '../../core/app_errors.dart';
import '../../core/theme/app_theme.dart';
import '../../models/models.dart';
import '../../services/auth_service.dart';
import '../../services/database_service.dart';
import '../../services/teacher_service.dart';
import '../../widgets/app_shell.dart';
import '../../widgets/scope_guard.dart';

/// Faculty directory.
///
/// Principal / Administrator manage all faculty; HOD sees only their
/// department. Workload is computed from teacher_assignments +
/// lecture_schedules; leave from leave_applications; activity from
/// faculty_logbooks. Archive is a soft delete.
class TeachersPage extends StatefulWidget {
  const TeachersPage({super.key});

  @override
  State<TeachersPage> createState() => _TeachersPageState();
}

class _TeachersPageState extends State<TeachersPage> {
  final _searchController = TextEditingController();
  String _query = '';
  String? _departmentFilter;
  bool _showArchived = false;
  bool _loading = true;
  String? _error;

  List<Map<String, dynamic>> _teachers = [];
  List<Map<String, dynamic>> _departments = [];
  List<Map<String, dynamic>> _subjects = [];
  List<Map<String, dynamic>> _courses = [];
  List<Map<String, dynamic>> _divisions = [];
  List<Map<String, dynamic>> _assignments = [];
  List<Map<String, dynamic>> _schedules = [];
  List<Map<String, dynamic>> _leave = [];
  List<Map<String, dynamic>> _logbook = [];
  List<Map<String, dynamic>> _academicYears = [];

  User get _user => AuthService.instance.currentUser!;

  /// Principal / Administrator / HOD manage faculty; teacher, student
  /// and parent are read-only here.
  bool get _canEdit => AuthService.canWrite(_user.role, AppModule.faculty);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final db = DatabaseService.instance;
      final teachers = await TeacherService.instance.listTeachers(
        includeArchived: true,
        departmentId: _user.role == AppRole.hod ? _user.departmentId : null,
      );
      final departments = await db.fetchAll('departments');
      final subjects = await db.fetchAll('subjects');
      final courses = await db.fetchAll('courses');
      final divisions = await db.fetchAll('divisions');
      final assignments = await db.fetchAll('teacher_assignments');
      final schedules = await db.fetchAll('lecture_schedules');
      final leave = await TeacherService.instance.leaveRequests();
      final logbook = await TeacherService.instance.logbook();
      final academicYears = await db.fetchAll('academic_years');
      if (!mounted) return;
      setState(() {
        _teachers = teachers;
        _departments = departments;
        _subjects = subjects;
        _courses = courses;
        _divisions = divisions;
        _assignments = assignments;
        _schedules = schedules;
        _leave = leave;
        _logbook = logbook;
        _academicYears = academicYears;
        _loading = false;
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load faculty: ${friendlyError(e)}';
      });
    }
  }

  List<Map<String, dynamic>> get _filtered {
    var rows = _teachers;
    if (!_showArchived) {
      rows = rows.where((r) => r['is_deleted'] != true).toList();
    }
    if (_departmentFilter != null) {
      rows = rows
          .where((r) => r['department_id'] == _departmentFilter)
          .toList();
    }
    if (_query.isNotEmpty) {
      rows = rows.where((r) => TeacherService.matchesQuery(r, _query)).toList();
    }
    return rows;
  }

  String _departmentName(String? id) {
    final row = _departments.where((d) => d['id'] == id).toList();
    return row.isEmpty ? '—' : row.first['name'] as String;
  }

  String _subjectName(String id) {
    final row = _subjects.where((s) => s['id'] == id).toList();
    return row.isEmpty ? '—' : '${row.first['code']} — ${row.first['name']}';
  }

  String _divisionLabel(String id) {
    final row = _divisions.where((d) => d['id'] == id).toList();
    return row.isEmpty ? '—' : 'Div ${row.first['name']}';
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

  /// Defence in depth: write handlers re-check permission even though
  /// their buttons are already hidden for read-only roles.
  bool _guardWrite() {
    if (_canEdit) return true;
    _snack(
      'You do not have permission to change faculty records.',
      isError: true,
    );
    return false;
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

  Future<void> _openForm({Map<String, dynamic>? existing}) async {
    if (!_guardWrite()) return;
    // HOD manages only their own department.
    final departments = _user.role == AppRole.hod
        ? _departments.where((d) => d['id'] == _user.departmentId).toList()
        : _departments;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => _TeacherFormDialog(
        existing: existing,
        departments: departments,
        existingEmployeeIds: _teachers
            .map((t) => t['employee_id'] as String?)
            .whereType<String>()
            .toList(),
        defaultDepartmentId: _user.role == AppRole.hod
            ? _user.departmentId
            : null,
      ),
    );
    if (saved == true) await _load();
  }

  Future<void> _archive(Map<String, dynamic> row) async {
    if (!_guardWrite()) return;
    final ok = await _confirm(
      'Archive faculty member',
      'Archive ${row['full_name']} (${row['employee_id']})? The record '
          'is kept and can be restored later.',
    );
    if (!ok) return;
    try {
      await TeacherService.instance.archiveTeacher(
        actor: _user,
        teacherRow: row,
      );
      _snack('Faculty member archived.');
      await _load();
    } on Exception catch (e) {
      _snack('Could not archive: ${friendlyError(e)}', isError: true);
    }
  }

  Future<void> _restore(Map<String, dynamic> row) async {
    if (!_guardWrite()) return;
    try {
      await TeacherService.instance.restoreTeacher(
        actor: _user,
        teacherRow: row,
      );
      _snack('Faculty member restored.');
      await _load();
    } on Exception catch (e) {
      _snack('Could not restore: ${friendlyError(e)}', isError: true);
    }
  }

  Future<void> _assignSubject(Map<String, dynamic> teacher) async {
    if (!_guardWrite()) return;
    if (_academicYears.isEmpty) {
      _snack(
        'No academic year available — add an academic year first.',
        isError: true,
      );
      return;
    }
    final currentYear = _academicYears
        .where((y) => y['is_current'] == true)
        .toList();
    final yearId = currentYear.isEmpty
        ? _academicYears.first['id'] as String
        : currentYear.first['id'] as String;
    // Only subjects/divisions of the teacher's own department.
    final deptCourseIds = _courses
        .where((c) => c['department_id'] == teacher['department_id'])
        .map((c) => c['id'])
        .toSet();
    final scopedSubjects = _subjects
        .where((s) => deptCourseIds.contains(s['course_id']))
        .toList();
    final scopedDivisions = _divisions
        .where((d) => deptCourseIds.contains(d['course_id']))
        .toList();
    final picked = await showDialog<(String, String)>(
      context: context,
      builder: (context) {
        String? subjectId;
        String? divisionId;
        String? formError;
        return StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text('Assign subject — ${teacher['full_name']}'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (scopedSubjects.isEmpty)
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'No subjects in this teacher\'s department — add subjects first.',
                      style: TextStyle(color: AppTheme.error),
                    ),
                  )
                else
                  DropdownButtonFormField<String>(
                    initialValue: subjectId,
                    hint: const Text('Subject'),
                    items: scopedSubjects
                        .map(
                          (s) => DropdownMenuItem<String>(
                            value: s['id'] as String,
                            child: Text('${s['code']} — ${s['name']}'),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => setDialogState(() => subjectId = v),
                  ),
                const SizedBox(height: 12),
                if (scopedDivisions.isEmpty)
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'No divisions in this teacher\'s department — add divisions first.',
                      style: TextStyle(color: AppTheme.error),
                    ),
                  )
                else
                  DropdownButtonFormField<String>(
                    initialValue: divisionId,
                    hint: const Text('Division'),
                    items: scopedDivisions
                        .map(
                          (d) => DropdownMenuItem<String>(
                            value: d['id'] as String,
                            child: Text(_divisionLabel(d['id'] as String)),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => setDialogState(() => divisionId = v),
                  ),
                if (formError != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    formError!,
                    style: const TextStyle(color: AppTheme.error),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: subjectId == null || divisionId == null
                    ? null
                    : () {
                        final subject = _subjects
                            .where((s) => s['id'] == subjectId)
                            .firstOrNull;
                        final division = _divisions
                            .where((d) => d['id'] == divisionId)
                            .firstOrNull;
                        if (subject != null &&
                            division != null &&
                            subject['course_id'] != division['course_id']) {
                          setDialogState(
                            () => formError =
                                'The selected subject does not belong '
                                'to the selected division\'s course. '
                                'Pick a subject and division from the '
                                'same course.',
                          );
                          return;
                        }
                        Navigator.of(context).pop((subjectId!, divisionId!));
                      },
                child: const Text('Assign'),
              ),
            ],
          ),
        );
      },
    );
    if (picked == null) return;
    try {
      await TeacherService.instance.assignSubject(
        actor: _user,
        teacherId: teacher['id'] as String,
        subjectId: picked.$1,
        divisionId: picked.$2,
        academicYearId: yearId,
      );
      _snack('Subject assigned.');
      await _load();
    } on Exception catch (e) {
      _snack('Could not assign: ${friendlyError(e)}', isError: true);
    }
  }

  Future<void> _removeAssignment(String assignmentId) async {
    if (!_guardWrite()) return;
    final ok = await _confirm(
      'Remove assignment',
      'Remove this subject assignment from the teacher?',
    );
    if (!ok) return;
    try {
      await TeacherService.instance.removeAssignment(
        actor: _user,
        assignmentId: assignmentId,
      );
      _snack('Assignment removed.');
      await _load();
    } on Exception catch (e) {
      _snack('Could not remove: ${friendlyError(e)}', isError: true);
    }
  }

  void _showDetails(Map<String, dynamic> teacher) {
    final teacherId = teacher['id'] as String;
    final workload = TeacherService.workloadFor(
      teacherId,
      _assignments,
      _schedules,
    );
    final myAssignments = _assignments
        .where((a) => a['teacher_id'] == teacherId)
        .toList();
    final myLeave = _leave
        .where((l) => l['applicant_user_id'] == teacher['user_id'])
        .toList();
    final myLogbook = _logbook
        .where((l) => l['teacher_id'] == teacherId)
        .take(10)
        .toList();
    final logbookDays = _logbook
        .where((l) => l['teacher_id'] == teacherId)
        .map((l) => l['date'] as String?)
        .whereType<String>()
        .toSet()
        .length;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(teacher['full_name'] as String),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _detail('Employee ID', teacher['employee_id'] as String? ?? '—'),
              _detail('Email', teacher['email'] as String? ?? '—'),
              _detail(
                'Department',
                _departmentName(teacher['department_id'] as String?),
              ),
              _detail('Designation', teacher['designation'] as String? ?? '—'),
              _detail(
                'Qualification',
                teacher['qualification'] as String? ?? '—',
              ),
              _detail('Phone', teacher['phone'] as String? ?? '—'),
              _detail(
                'Joining date',
                teacher['joining_date'] as String? ?? '—',
              ),
              const SizedBox(height: 12),
              Text('Workload', style: Theme.of(context).textTheme.titleMedium),
              _detail('Assigned subjects', '${workload['subjects']}'),
              _detail('Lectures per week', '${workload['weekly_lectures']}'),
              _detail(
                'Teaching hours per week',
                (workload['weekly_hours'] as double).toStringAsFixed(1),
              ),
              _detail(
                'Logbook days recorded',
                '$logbookDays day(s) in the records',
              ),
              const SizedBox(height: 12),
              Text(
                'Assignments',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (myAssignments.isEmpty)
                const Text(
                  'No subject assignments yet.',
                  style: TextStyle(color: AppTheme.textSecondary),
                )
              else
                for (final a in myAssignments)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${_subjectName(a['subject_id'] as String)} • '
                          '${_divisionLabel(a['division_id'] as String)}',
                        ),
                      ),
                      if (_canEdit)
                        IconButton(
                          icon: const Icon(Icons.close, size: 18),
                          tooltip: 'Remove assignment',
                          onPressed: () {
                            Navigator.of(context).pop();
                            _removeAssignment(a['id'] as String);
                          },
                        ),
                    ],
                  ),
              // Leave and logbook are private: only faculty managers
              // (principal / administrator / HOD) or the teacher
              // themselves may see them.
              if (_canEdit || teacher['user_id'] == _user.id) ...[
                const SizedBox(height: 12),
                Text(
                  'Leave requests',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (myLeave.isEmpty)
                  const Text(
                    'No leave requests.',
                    style: TextStyle(color: AppTheme.textSecondary),
                  )
                else
                  for (final l in myLeave)
                    Text(
                      '${l['leave_type']} • ${l['start_date']} to ${l['end_date']} '
                      '• ${l['status']}',
                    ),
                const SizedBox(height: 12),
                Text(
                  'Recent logbook',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (myLogbook.isEmpty)
                  const Text(
                    'No logbook entries yet.',
                    style: TextStyle(color: AppTheme.textSecondary),
                  )
                else
                  for (final l in myLogbook)
                    Text(
                      '${l['date']}: ${l['topic_covered'] ?? '—'}',
                      style: const TextStyle(color: AppTheme.textSecondary),
                    ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
          if (_canEdit)
            ElevatedButton(
              onPressed: () {
                Navigator.of(context).pop();
                _assignSubject(teacher);
              },
              child: const Text('Assign subject'),
            ),
        ],
      ),
    );
  }

  Widget _detail(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 140,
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

  @override
  Widget build(BuildContext context) {
    if (lacksDepartment(_user)) {
      return const AppShell(title: 'Faculty', body: NoDepartmentView());
    }
    final rows = _filtered;
    final scopedDepartments = _user.role == AppRole.hod
        ? _departments.where((d) => d['id'] == _user.departmentId).toList()
        : _departments;
    return AppShell(
      title: 'Faculty',
      floatingActionButton: _canEdit
          ? FloatingActionButton(
              onPressed: () => _openForm(),
              tooltip: 'Add faculty',
              child: const Icon(Icons.add),
            )
          : null,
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
                    TextField(
                      controller: _searchController,
                      decoration: const InputDecoration(
                        hintText: 'Search name, employee ID or email',
                        prefixIcon: Icon(Icons.search),
                      ),
                      onChanged: (v) => setState(() => _query = v),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(
                            color: AppTheme.surface,
                            borderRadius: BorderRadius.circular(
                              AppTheme.buttonRadius,
                            ),
                            border: Border.all(color: AppTheme.border),
                          ),
                          child: DropdownButton<String>(
                            value: safeDropdownValue(_departmentFilter, [
                              null,
                              ...scopedDepartments.map(
                                (d) => d['id'] as String?,
                              ),
                            ]),
                            hint: const Text('All departments'),
                            underline: const SizedBox.shrink(),
                            items: [
                              const DropdownMenuItem<String>(
                                child: Text('All departments'),
                              ),
                              ...scopedDepartments.map(
                                (d) => DropdownMenuItem<String>(
                                  value: d['id'] as String,
                                  child: Text(d['name'] as String),
                                ),
                              ),
                            ],
                            onChanged: (v) =>
                                setState(() => _departmentFilter = v),
                          ),
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed: () =>
                              setState(() => _showArchived = !_showArchived),
                          child: Text(
                            _showArchived ? 'Hide archived' : 'Show archived',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '${rows.length} faculty member(s)',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    if (rows.isEmpty)
                      AppTheme.card(
                        child: const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Text(
                              'No faculty match the current filters.',
                              style: TextStyle(color: AppTheme.textSecondary),
                            ),
                          ),
                        ),
                      )
                    else
                      for (final row in rows)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _TeacherTile(
                            row: row,
                            departmentName: _departmentName(
                              row['department_id'] as String?,
                            ),
                            workload: TeacherService.workloadFor(
                              row['id'] as String,
                              _assignments,
                              _schedules,
                            ),
                            canEdit: _canEdit,
                            archived: row['is_deleted'] == true,
                            onTap: () => _showDetails(row),
                            onEdit: () => _openForm(existing: row),
                            onAssign: () => _assignSubject(row),
                            onArchive: () => _archive(row),
                            onRestore: () => _restore(row),
                          ),
                        ),
                  ],
                ),
              ),
            ),
    );
  }
}

class _TeacherTile extends StatelessWidget {
  final Map<String, dynamic> row;
  final String departmentName;
  final Map<String, dynamic> workload;
  final bool canEdit;
  final bool archived;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onAssign;
  final VoidCallback onArchive;
  final VoidCallback onRestore;

  const _TeacherTile({
    required this.row,
    required this.departmentName,
    required this.workload,
    required this.canEdit,
    required this.archived,
    required this.onTap,
    required this.onEdit,
    required this.onAssign,
    required this.onArchive,
    required this.onRestore,
  });

  @override
  Widget build(BuildContext context) {
    return AppTheme.card(
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: AppTheme.secondary,
                  child: Text(
                    (row['full_name'] as String).isEmpty
                        ? '?'
                        : (row['full_name'] as String)[0].toUpperCase(),
                    style: const TextStyle(
                      color: AppTheme.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        row['full_name'] as String,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        '${row['employee_id']} • ${row['designation'] ?? 'Faculty'}',
                        style: const TextStyle(color: AppTheme.textSecondary),
                      ),
                      Text(
                        departmentName,
                        style: const TextStyle(color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                ),
                AppTheme.statusChip(
                  archived ? 'Archived' : 'Active',
                  archived ? AppTheme.textSecondary : AppTheme.success,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Text(
                  '${workload['subjects']} subject(s) • '
                  '${workload['weekly_lectures']} lecture(s)/week • '
                  '${(workload['weekly_hours'] as double).toStringAsFixed(1)} hrs/week',
                  style: const TextStyle(color: AppTheme.textSecondary),
                ),
                const Spacer(),
                if (canEdit && !archived) ...[
                  TextButton(onPressed: onEdit, child: const Text('Edit')),
                  TextButton(onPressed: onAssign, child: const Text('Assign')),
                  TextButton(
                    onPressed: onArchive,
                    child: const Text(
                      'Archive',
                      style: TextStyle(color: AppTheme.error),
                    ),
                  ),
                ],
                if (canEdit && archived)
                  TextButton(
                    onPressed: onRestore,
                    child: const Text('Restore'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Add / edit faculty form with validation.
class _TeacherFormDialog extends StatefulWidget {
  final Map<String, dynamic>? existing;
  final List<Map<String, dynamic>> departments;
  final List<String> existingEmployeeIds;
  final String? defaultDepartmentId;

  const _TeacherFormDialog({
    required this.existing,
    required this.departments,
    required this.existingEmployeeIds,
    required this.defaultDepartmentId,
  });

  @override
  State<_TeacherFormDialog> createState() => _TeacherFormDialogState();
}

class _TeacherFormDialogState extends State<_TeacherFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _email;
  late final TextEditingController _employeeId;
  late final TextEditingController _designation;
  late final TextEditingController _qualification;
  late final TextEditingController _phone;
  late final TextEditingController _joiningDate;
  late final TextEditingController _password;
  String? _departmentId;
  bool _saving = false;
  String? _saveError;

  User get _user => AuthService.instance.currentUser!;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _name = TextEditingController(text: e?['full_name'] as String? ?? '');
    _email = TextEditingController(text: e?['email'] as String? ?? '');
    _employeeId = TextEditingController(
      text: e?['employee_id'] as String? ?? '',
    );
    _designation = TextEditingController(
      text: e?['designation'] as String? ?? '',
    );
    _qualification = TextEditingController(
      text: e?['qualification'] as String? ?? '',
    );
    _phone = TextEditingController(text: e?['phone'] as String? ?? '');
    _joiningDate = TextEditingController(
      text: e?['joining_date'] as String? ?? '',
    );
    _password = TextEditingController();
    // Only keep an id that exists in the option list, otherwise the
    // dropdown throws on an initial value with no matching item.
    final departmentId =
        e?['department_id'] as String? ?? widget.defaultDepartmentId;
    _departmentId = widget.departments.any((d) => d['id'] == departmentId)
        ? departmentId
        : null;
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _employeeId.dispose();
    _designation.dispose();
    _qualification.dispose();
    _phone.dispose();
    _joiningDate.dispose();
    _password.dispose();
    super.dispose();
  }

  String? _required(String? v) =>
      v == null || v.trim().isEmpty ? 'Required' : null;

  String? _emailCheck(String? v) {
    if (v == null || v.trim().isEmpty) return 'Required';
    if (!v.contains('@') || !v.contains('.')) return 'Enter a valid email';
    return null;
  }

  /// Partial save: profile created but sign-in account missing —
  /// surface it clearly with a retry for the sign-in setup only.
  Future<void> _showGuidance(Map<String, dynamic> created) async {
    final guidance = created['credential_guidance'] as String?;
    if (guidance == null || !mounted) return;
    await showPartialSaveDialog(
      context,
      guidance: guidance,
      onRetry: () => AuthService.instance.createLoginCredentials(
        email: _email.text,
        password: _password.text,
        role: AppRole.teacher,
        profileId: created['user_id'] as String? ?? '',
      ),
    );
  }

  Future<void> _save() async {
    if (!AuthService.canWrite(_user.role, AppModule.faculty)) {
      setState(
        () => _saveError =
            'You do not have permission to change faculty records.',
      );
      return;
    }
    if (!_formKey.currentState!.validate()) return;
    if (_departmentId == null) {
      setState(() => _saveError = 'Select a department.');
      return;
    }
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      final service = TeacherService.instance;
      if (widget.existing == null) {
        final created = await service.createTeacher(
          actor: _user,
          fullName: _name.text,
          email: _email.text,
          employeeId: _employeeId.text,
          departmentId: _departmentId!,
          designation: _designation.text.isEmpty ? null : _designation.text,
          qualification: _qualification.text.isEmpty
              ? null
              : _qualification.text,
          phone: _phone.text.isEmpty ? null : _phone.text,
          joiningDate: _joiningDate.text.isEmpty ? null : _joiningDate.text,
          password: _password.text.isEmpty ? null : _password.text,
        );
        await _showGuidance(created);
      } else {
        await service.updateTeacher(
          actor: _user,
          teacherRow: widget.existing!,
          changes: {
            'employee_id': _employeeId.text.trim(),
            'department_id': _departmentId,
            'designation': _designation.text.trim(),
            'qualification': _qualification.text.trim(),
            'phone': _phone.text.trim(),
            'joining_date': _joiningDate.text.isEmpty
                ? null
                : _joiningDate.text.trim(),
          },
          newFullName: _name.text,
          newEmail: _email.text,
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
      title: Text(isNew ? 'Add faculty' : 'Edit faculty'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _name,
                decoration: const InputDecoration(labelText: 'Full name *'),
                validator: _required,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _email,
                decoration: const InputDecoration(labelText: 'Email *'),
                validator: _emailCheck,
                keyboardType: TextInputType.emailAddress,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _employeeId,
                      decoration: const InputDecoration(
                        labelText: 'Employee ID *',
                      ),
                      validator: _required,
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (isNew)
                    TextButton(
                      onPressed: () => setState(() {
                        _employeeId.text = TeacherService.nextEmployeeId(
                          widget.existingEmployeeIds,
                        );
                      }),
                      child: const Text('Auto'),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              if (widget.departments.isEmpty)
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'No departments available — add departments first.',
                    style: TextStyle(color: AppTheme.error),
                  ),
                )
              else
                DropdownButtonFormField<String>(
                  initialValue: _departmentId,
                  decoration: const InputDecoration(labelText: 'Department *'),
                  items: widget.departments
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
              const SizedBox(height: 12),
              TextFormField(
                controller: _designation,
                decoration: const InputDecoration(labelText: 'Designation'),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _qualification,
                decoration: const InputDecoration(labelText: 'Qualification'),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _phone,
                decoration: const InputDecoration(labelText: 'Phone'),
                keyboardType: TextInputType.phone,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _joiningDate,
                decoration: const InputDecoration(
                  labelText: 'Joining date (YYYY-MM-DD)',
                ),
              ),
              if (isNew) ...[
                const SizedBox(height: 12),
                TextFormField(
                  controller: _password,
                  decoration: const InputDecoration(
                    labelText: 'Initial password (optional, min 8 characters)',
                  ),
                  obscureText: true,
                  validator: (v) => v != null && v.isNotEmpty && v.length < 8
                      ? 'Password must be at least 8 characters'
                      : null,
                ),
                const SizedBox(height: 12),
                const Text(
                  'If an initial password is set, the faculty member can '
                  'sign in with it right away (demo mode). Leave it blank '
                  'to create the profile only.',
                  style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
                ),
              ],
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
          onPressed:
              _saving ||
                  widget.departments.isEmpty ||
                  !AuthService.canWrite(_user.role, AppModule.faculty)
              ? null
              : _save,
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
