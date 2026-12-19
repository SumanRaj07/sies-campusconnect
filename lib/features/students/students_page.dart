import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/app_errors.dart';
import '../../core/theme/app_theme.dart';
import '../../models/models.dart';
import '../../services/auth_service.dart';
import '../../services/database_service.dart';
import '../../services/report_service.dart';
import '../../services/student_service.dart';
import '../../widgets/app_shell.dart';
import '../../widgets/scope_guard.dart';

/// Student records.
///
/// Principal edits everything; HOD is scoped to their department;
/// a student sees only their own record. Every number (attendance %,
/// counts) is computed from real records. Archive is a soft delete —
/// archived students stay restorable.
class StudentsPage extends StatefulWidget {
  const StudentsPage({super.key});

  @override
  State<StudentsPage> createState() => _StudentsPageState();
}

class _StudentsPageState extends State<StudentsPage> {
  final _searchController = TextEditingController();
  String _query = '';
  String? _courseFilter;
  String? _divisionFilter;
  int? _semesterFilter;
  bool _showArchived = false;
  bool _loading = true;
  String? _error;

  List<Map<String, dynamic>> _students = [];
  List<Map<String, dynamic>> _courses = [];
  List<Map<String, dynamic>> _divisions = [];
  List<Map<String, dynamic>> _departments = [];
  List<Map<String, dynamic>> _attendance = [];

  /// Student record linked to a parent user (parent scoping).
  String? _ownStudentId;

  User get _user => AuthService.instance.currentUser!;

  /// Principal / Administrator / HOD manage students; teacher, student
  /// and parent are read-only here.
  bool get _canEdit => AuthService.canWrite(_user.role, AppModule.students);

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
      final service = StudentService.instance;
      // HOD and teacher are scoped to their own department.
      final students = await service.listStudents(
        includeArchived: true,
        departmentId: AuthService.isDepartmentScoped(_user.role)
            ? _user.departmentId
            : null,
      );
      String? ownStudentId;
      if (_user.role == AppRole.parent) {
        final child = await AuthService.instance.childOfParent(_user.id);
        ownStudentId = child?.id;
      }
      final db = DatabaseService.instance;
      final courses = await db.fetchAll('courses');
      final divisions = await db.fetchAll('divisions');
      final departments = await db.fetchAll('departments');
      final attendance = await db.fetchAll('attendance_records');
      if (!mounted) return;
      setState(() {
        _students = students;
        _courses = courses;
        _divisions = divisions;
        _departments = departments;
        _attendance = attendance;
        _ownStudentId = ownStudentId;
        _loading = false;
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load students: ${friendlyError(e)}';
      });
    }
  }

  List<Map<String, dynamic>> get _filtered {
    var rows = _students;
    if (_user.role == AppRole.student) {
      rows = rows.where((r) => r['user_id'] == _user.id).toList();
    }
    if (_user.role == AppRole.parent) {
      rows = rows.where((r) => r['id'] == _ownStudentId).toList();
    }
    if (!_showArchived) {
      rows = rows.where((r) => r['is_deleted'] != true).toList();
    }
    if (_courseFilter != null) {
      rows = rows.where((r) => r['course_id'] == _courseFilter).toList();
    }
    if (_divisionFilter != null) {
      rows = rows.where((r) => r['division_id'] == _divisionFilter).toList();
    }
    if (_semesterFilter != null) {
      rows = rows
          .where((r) => r['semester_number'] == _semesterFilter)
          .toList();
    }
    if (_query.isNotEmpty) {
      rows = rows.where((r) => StudentService.matchesQuery(r, _query)).toList();
    }
    return rows;
  }

  String _courseName(String id) {
    final row = _courses.where((c) => c['id'] == id).toList();
    return row.isEmpty ? '—' : row.first['name'] as String;
  }

  String _divisionName(String id) {
    final row = _divisions.where((d) => d['id'] == id).toList();
    if (row.isEmpty) return '—';
    return 'Div ${row.first['name']}';
  }

  String _departmentName(String courseId) {
    final course = _courses.where((c) => c['id'] == courseId).toList();
    if (course.isEmpty) return '—';
    final deptId = course.first['department_id'] as String;
    final dept = _departments.where((d) => d['id'] == deptId).toList();
    return dept.isEmpty ? '—' : dept.first['name'] as String;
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
      'You do not have permission to change student records.',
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

  Future<void> _exportCsv() async {
    if (!_guardWrite()) return;
    try {
      final csv = StudentService.buildExportCsv(_filtered);
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Export students as CSV',
        fileName: ReportService.fileNameFor('students', 'csv'),
        bytes: utf8.encode(csv),
      );
      if (path != null) _snack('Exported ${_filtered.length} student(s).');
    } on Exception catch (e) {
      _snack('Could not export: ${friendlyError(e)}', isError: true);
    }
  }

  Future<void> _importCsv() async {
    if (!_guardWrite()) return;
    final FilePickerResult? result;
    try {
      result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['csv'],
        withData: true,
      );
    } on Exception catch (e) {
      _snack('Could not open the CSV file: ${friendlyError(e)}', isError: true);
      return;
    }
    if (result == null || result.files.single.bytes == null) return;
    final String text;
    try {
      text = utf8.decode(result.files.single.bytes!);
    } on Exception {
      _snack('That file is not a readable CSV file.', isError: true);
      return;
    }
    final parsed = StudentService.parseImportCsv(text);
    if (parsed.isEmpty) {
      _snack('No rows found in the CSV file.', isError: true);
      return;
    }
    var imported = 0;
    var skipped = 0;
    for (final row in parsed) {
      final name = row['full_name'] ?? '';
      final email = row['email'] ?? '';
      final roll = row['roll_number'] ?? '';
      final courseId = row['course_id'] ?? '';
      final divisionId = row['division_id'] ?? '';
      if (name.isEmpty || email.isEmpty || roll.isEmpty || courseId.isEmpty) {
        skipped++;
        continue;
      }
      // Foreign keys in the CSV must reference existing rows, and the
      // division must belong to the course.
      final courseDivisions = _divisions
          .where((d) => d['course_id'] == courseId)
          .toList();
      final courseExists = _courses.any((c) => c['id'] == courseId);
      final resolvedDivisionId = divisionId.isEmpty
          ? (courseDivisions.isEmpty
                ? ''
                : courseDivisions.first['id'] as String)
          : divisionId;
      if (!courseExists ||
          resolvedDivisionId.isEmpty ||
          !courseDivisions.any((d) => d['id'] == resolvedDivisionId)) {
        skipped++;
        continue;
      }
      try {
        await StudentService.instance.createStudent(
          actor: _user,
          fullName: name,
          email: email,
          rollNumber: roll,
          divisionId: resolvedDivisionId,
          courseId: courseId,
          semesterNumber: int.tryParse(row['semester_number'] ?? '1') ?? 1,
          guardianName: row['guardian_name'],
          guardianPhone: row['guardian_phone'],
        );
        imported++;
      } on Exception {
        skipped++;
      }
    }
    _snack('Imported $imported student(s); skipped $skipped row(s).');
    await _load();
  }

  Future<void> _openForm({Map<String, dynamic>? existing}) async {
    if (!_guardWrite()) return;
    // HOD manages only their own department's courses.
    final courses = _user.role == AppRole.hod
        ? _courses
              .where((c) => c['department_id'] == _user.departmentId)
              .toList()
        : _courses;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => _StudentFormDialog(
        existing: existing,
        courses: courses,
        divisions: _divisions,
        existingRolls: _students
            .map((s) => s['roll_number'] as String?)
            .whereType<String>()
            .toList(),
      ),
    );
    if (saved == true) await _load();
  }

  Future<void> _archive(Map<String, dynamic> row) async {
    if (!_guardWrite()) return;
    final ok = await _confirm(
      'Archive student',
      'Archive ${row['full_name']} (${row['roll_number']})? The record '
          'is kept and can be restored later.',
    );
    if (!ok) return;
    try {
      await StudentService.instance.archiveStudent(
        actor: _user,
        studentRow: row,
      );
      _snack('Student archived.');
      await _load();
    } on Exception catch (e) {
      _snack('Could not archive: ${friendlyError(e)}', isError: true);
    }
  }

  Future<void> _restore(Map<String, dynamic> row) async {
    if (!_guardWrite()) return;
    try {
      await StudentService.instance.restoreStudent(
        actor: _user,
        studentRow: row,
      );
      _snack('Student restored.');
      await _load();
    } on Exception catch (e) {
      _snack('Could not restore: ${friendlyError(e)}', isError: true);
    }
  }

  Future<void> _transfer(Map<String, dynamic> row) async {
    if (!_guardWrite()) return;
    final divisions = _divisions
        .where((d) => d['course_id'] == row['course_id'])
        .toList();
    final target = await showDialog<String>(
      context: context,
      builder: (context) {
        String? selected;
        return StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('Transfer division'),
            content: divisions.isEmpty
                ? const Text(
                    'No divisions available for this course — '
                    'add divisions first.',
                    style: TextStyle(color: AppTheme.textSecondary),
                  )
                : DropdownButtonFormField<String>(
                    initialValue: selected,
                    hint: const Text('Select new division'),
                    items: divisions
                        .map(
                          (d) => DropdownMenuItem<String>(
                            value: d['id'] as String,
                            child: Text('Division ${d['name']}'),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => setDialogState(() => selected = v),
                  ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: selected == null
                    ? null
                    : () => Navigator.of(context).pop(selected),
                child: const Text('Transfer'),
              ),
            ],
          ),
        );
      },
    );
    if (target == null || target == row['division_id']) return;
    try {
      await StudentService.instance.transferDivision(
        actor: _user,
        studentRow: row,
        toDivisionId: target,
      );
      _snack('Student transferred.');
      await _load();
    } on Exception catch (e) {
      _snack('Could not transfer: ${friendlyError(e)}', isError: true);
    }
  }

  Future<void> _promote() async {
    if (!_guardWrite()) return;
    final courses = _user.role == AppRole.hod
        ? _courses
              .where((c) => c['department_id'] == _user.departmentId)
              .toList()
        : _courses;
    final picked = await showDialog<(String, int)>(
      context: context,
      builder: (context) {
        String? courseId;
        int semester = 3;
        return StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('Promote to next semester'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (courses.isEmpty)
                  const Text(
                    'No courses available — add courses first.',
                    style: TextStyle(color: AppTheme.textSecondary),
                  )
                else
                  DropdownButtonFormField<String>(
                    initialValue: courseId,
                    hint: const Text('Course'),
                    items: courses
                        .map(
                          (c) => DropdownMenuItem<String>(
                            value: c['id'] as String,
                            child: Text(c['name'] as String),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => setDialogState(() => courseId = v),
                  ),
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  initialValue: semester,
                  decoration: const InputDecoration(labelText: 'From semester'),
                  items: [1, 2, 3, 4, 5, 6]
                      .map(
                        (n) => DropdownMenuItem(
                          value: n,
                          child: Text('Semester $n'),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setDialogState(() => semester = v ?? 3),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: courseId == null
                    ? null
                    : () => Navigator.of(context).pop((courseId!, semester)),
                child: const Text('Promote'),
              ),
            ],
          ),
        );
      },
    );
    if (picked == null) return;
    final ok = await _confirm(
      'Promote students',
      'Promote all enrolled students of the selected course from '
          'semester ${picked.$2} to semester ${picked.$2 + 1}?',
    );
    if (!ok) return;
    try {
      final count = await StudentService.instance.promoteSemester(
        actor: _user,
        courseId: picked.$1,
        fromSemester: picked.$2,
      );
      _snack('Promoted $count student(s).');
      await _load();
    } on Exception catch (e) {
      _snack('Could not promote: ${friendlyError(e)}', isError: true);
    }
  }

  void _showDetails(Map<String, dynamic> row) {
    final pct = StudentService.attendancePercent(
      row['id'] as String,
      _attendance,
    );
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(row['full_name'] as String),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _detail('Roll No.', row['roll_number'] as String? ?? '—'),
              _detail('Email', row['email'] as String? ?? '—'),
              _detail('Course', _courseName(row['course_id'] as String)),
              _detail('Division', _divisionName(row['division_id'] as String)),
              _detail(
                'Department',
                _departmentName(row['course_id'] as String),
              ),
              _detail('Semester', '${row['semester_number']}'),
              _detail('Status', row['admission_status'] as String? ?? '—'),
              // Personal/contact details are not shown to teachers.
              if (_user.role != AppRole.teacher) ...[
                _detail(
                  'Date of birth',
                  row['date_of_birth'] as String? ?? '—',
                ),
                _detail('Gender', row['gender'] as String? ?? '—'),
                _detail('Phone', row['phone'] as String? ?? '—'),
                _detail('Address', row['address'] as String? ?? '—'),
                _detail('Guardian', row['guardian_name'] as String? ?? '—'),
                _detail(
                  'Guardian phone',
                  row['guardian_phone'] as String? ?? '—',
                ),
                _detail(
                  'Emergency contact',
                  '${row['emergency_contact_name'] ?? '—'}'
                      ' (${row['emergency_contact_phone'] ?? '—'})',
                ),
              ],
              _detail(
                'Admission date',
                row['admission_date'] as String? ?? '—',
              ),
              _detail(
                'Attendance',
                pct == null ? 'No records yet' : '${pct.toStringAsFixed(1)}%',
              ),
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
                _openForm(existing: row);
              },
              child: const Text('Edit'),
            ),
          if (_canEdit)
            ElevatedButton(
              onPressed: () async {
                Navigator.of(context).pop();
                await _downloadIdCard(row);
              },
              child: const Text('ID card PDF'),
            ),
        ],
      ),
    );
  }

  Future<void> _downloadIdCard(Map<String, dynamic> row) async {
    // ID cards: principal, administrator or HOD only.
    if (!_canEdit) {
      _snack(
        'Only the Principal, Administrator or HOD can generate ID cards.',
        isError: true,
      );
      return;
    }
    try {
      final bytes = await ReportService.buildIdCardPdf(
        fullName: row['full_name'] as String,
        rollNumber: row['roll_number'] as String,
        courseName: _courseName(row['course_id'] as String),
        divisionName: _divisionName(row['division_id'] as String),
        semesterLabel: 'Semester ${row['semester_number']}',
        guardianName: row['guardian_name'] as String? ?? '—',
        admissionStatus: row['admission_status'] as String? ?? '—',
      );
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Save student ID card',
        fileName: ReportService.fileNameFor(
          'id-card-${row['roll_number']}',
          'pdf',
        ),
        bytes: bytes,
      );
      if (path != null) _snack('ID card saved.');
    } on Exception catch (e) {
      _snack(
        'Could not create the ID card: ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  Widget _detail(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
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
      return const AppShell(title: 'Students', body: NoDepartmentView());
    }
    final rows = _filtered;
    // Filter pickers are department-scoped for HOD/teacher.
    final scopedCourses = AuthService.isDepartmentScoped(_user.role)
        ? _courses
              .where((c) => c['department_id'] == _user.departmentId)
              .toList()
        : _courses;
    final scopedCourseIds = scopedCourses.map((c) => c['id']).toSet();
    final scopedDivisions = _divisions
        .where((d) => scopedCourseIds.contains(d['course_id']))
        .toList();
    return AppShell(
      title: 'Students',
      floatingActionButton: _canEdit
          ? FloatingActionButton(
              onPressed: () => _openForm(),
              tooltip: 'Add student',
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
                        hintText: 'Search name, roll number or email',
                        prefixIcon: Icon(Icons.search),
                      ),
                      onChanged: (v) => setState(() => _query = v),
                    ),
                    const SizedBox(height: 12),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _filterDropdown<String>(
                            hint: 'All courses',
                            value: _courseFilter,
                            items: scopedCourses.map(
                              (c) => DropdownMenuItem<String>(
                                value: c['id'] as String,
                                child: Text(c['name'] as String),
                              ),
                            ),
                            onChanged: (v) => setState(() {
                              _courseFilter = v;
                              _divisionFilter = null;
                            }),
                          ),
                          const SizedBox(width: 8),
                          _filterDropdown<String>(
                            hint: 'All divisions',
                            value: _divisionFilter,
                            items: scopedDivisions
                                .where(
                                  (d) =>
                                      _courseFilter == null ||
                                      d['course_id'] == _courseFilter,
                                )
                                .map(
                                  (d) => DropdownMenuItem<String>(
                                    value: d['id'] as String,
                                    child: Text(
                                      '${_courseName(d['course_id'] as String)} – Div ${d['name']}',
                                    ),
                                  ),
                                ),
                            onChanged: (v) =>
                                setState(() => _divisionFilter = v),
                          ),
                          const SizedBox(width: 8),
                          _filterDropdown<int>(
                            hint: 'All semesters',
                            value: _semesterFilter,
                            items: [1, 2, 3, 4, 5, 6].map(
                              (n) => DropdownMenuItem(
                                value: n,
                                child: Text('Semester $n'),
                              ),
                            ),
                            onChanged: (v) =>
                                setState(() => _semesterFilter = v),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Text(
                          '${rows.length} student(s)',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const Spacer(),
                        if (_canEdit) ...[
                          TextButton.icon(
                            onPressed: _exportCsv,
                            icon: const Icon(Icons.download_outlined),
                            label: const Text('Export CSV'),
                          ),
                          TextButton.icon(
                            onPressed: _importCsv,
                            icon: const Icon(Icons.upload_outlined),
                            label: const Text('Import CSV'),
                          ),
                          TextButton.icon(
                            onPressed: _promote,
                            icon: const Icon(Icons.trending_up_outlined),
                            label: const Text('Promote'),
                          ),
                        ],
                        if (_canEdit)
                          TextButton(
                            onPressed: () =>
                                setState(() => _showArchived = !_showArchived),
                            child: Text(
                              _showArchived ? 'Hide archived' : 'Show archived',
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (rows.isEmpty)
                      AppTheme.card(
                        child: const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Text(
                              'No students match the current filters.',
                              style: TextStyle(color: AppTheme.textSecondary),
                            ),
                          ),
                        ),
                      )
                    else
                      for (final row in rows)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _StudentTile(
                            row: row,
                            courseName: _courseName(row['course_id'] as String),
                            divisionName: _divisionName(
                              row['division_id'] as String,
                            ),
                            attendancePct: StudentService.attendancePercent(
                              row['id'] as String,
                              _attendance,
                            ),
                            canEdit: _canEdit,
                            onTap: () => _showDetails(row),
                            onEdit: () => _openForm(existing: row),
                            onTransfer: () => _transfer(row),
                            onArchive: () => _archive(row),
                            onRestore: () => _restore(row),
                            onIdCard: () => _downloadIdCard(row),
                          ),
                        ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _filterDropdown<T>({
    required String hint,
    required T? value,
    required Iterable<DropdownMenuItem<T>> items,
    required void Function(T?) onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(AppTheme.buttonRadius),
        border: Border.all(color: AppTheme.border),
      ),
      child: DropdownButton<T>(
        value: safeDropdownValue(value, [null, ...items.map((i) => i.value)]),
        hint: Text(hint),
        underline: const SizedBox.shrink(),
        items: [
          DropdownMenuItem<T>(child: Text(hint)),
          ...items,
        ],
        onChanged: onChanged,
      ),
    );
  }
}

class _StudentTile extends StatelessWidget {
  final Map<String, dynamic> row;
  final String courseName;
  final String divisionName;
  final double? attendancePct;
  final bool canEdit;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onTransfer;
  final VoidCallback onArchive;
  final VoidCallback onRestore;
  final VoidCallback onIdCard;

  const _StudentTile({
    required this.row,
    required this.courseName,
    required this.divisionName,
    required this.attendancePct,
    required this.canEdit,
    required this.onTap,
    required this.onEdit,
    required this.onTransfer,
    required this.onArchive,
    required this.onRestore,
    required this.onIdCard,
  });

  @override
  Widget build(BuildContext context) {
    final archived = row['is_deleted'] == true;
    final status = row['admission_status'] as String? ?? 'enrolled';
    final statusColor = archived
        ? AppTheme.textSecondary
        : status == 'enrolled'
        ? AppTheme.success
        : AppTheme.warning;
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
                        '${row['roll_number']} • $courseName • $divisionName',
                        style: const TextStyle(color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                ),
                AppTheme.statusChip(
                  archived ? 'Archived' : status,
                  statusColor,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Text(
                  attendancePct == null
                      ? 'Attendance: no records'
                      : 'Attendance: ${attendancePct!.toStringAsFixed(1)}%',
                  style: const TextStyle(color: AppTheme.textSecondary),
                ),
                const Spacer(),
                if (canEdit && !archived) ...[
                  TextButton(onPressed: onEdit, child: const Text('Edit')),
                  TextButton(
                    onPressed: onTransfer,
                    child: const Text('Transfer'),
                  ),
                  TextButton(onPressed: onIdCard, child: const Text('ID card')),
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

/// Add / edit student form with validation.
class _StudentFormDialog extends StatefulWidget {
  final Map<String, dynamic>? existing;
  final List<Map<String, dynamic>> courses;
  final List<Map<String, dynamic>> divisions;
  final List<String> existingRolls;

  const _StudentFormDialog({
    required this.existing,
    required this.courses,
    required this.divisions,
    required this.existingRolls,
  });

  @override
  State<_StudentFormDialog> createState() => _StudentFormDialogState();
}

class _StudentFormDialogState extends State<_StudentFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _email;
  late final TextEditingController _roll;
  late final TextEditingController _guardianName;
  late final TextEditingController _guardianPhone;
  late final TextEditingController _dob;
  late final TextEditingController _phone;
  late final TextEditingController _address;
  late final TextEditingController _emergencyName;
  late final TextEditingController _emergencyPhone;
  late final TextEditingController _admissionDate;
  late final TextEditingController _password;
  String? _courseId;
  String? _divisionId;
  int _semester = 3;
  String? _gender;
  bool _saving = false;
  String? _saveError;

  User get _user => AuthService.instance.currentUser!;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _name = TextEditingController(text: e?['full_name'] as String? ?? '');
    _email = TextEditingController(text: e?['email'] as String? ?? '');
    _roll = TextEditingController(text: e?['roll_number'] as String? ?? '');
    _guardianName = TextEditingController(
      text: e?['guardian_name'] as String? ?? '',
    );
    _guardianPhone = TextEditingController(
      text: e?['guardian_phone'] as String? ?? '',
    );
    _dob = TextEditingController(text: e?['date_of_birth'] as String? ?? '');
    _phone = TextEditingController(text: e?['phone'] as String? ?? '');
    _address = TextEditingController(text: e?['address'] as String? ?? '');
    _emergencyName = TextEditingController(
      text: e?['emergency_contact_name'] as String? ?? '',
    );
    _emergencyPhone = TextEditingController(
      text: e?['emergency_contact_phone'] as String? ?? '',
    );
    _admissionDate = TextEditingController(
      text: e?['admission_date'] as String? ?? '',
    );
    _password = TextEditingController();
    // Only keep ids that exist in the option lists, otherwise the
    // dropdowns throw on an initial value with no matching item.
    final courseId = e?['course_id'] as String?;
    _courseId = widget.courses.any((c) => c['id'] == courseId)
        ? courseId
        : null;
    final divisionId = e?['division_id'] as String?;
    _divisionId =
        widget.divisions.any(
          (d) => d['id'] == divisionId && d['course_id'] == _courseId,
        )
        ? divisionId
        : null;
    final semester = e?['semester_number'] as int? ?? 3;
    _semester = semester >= 1 && semester <= 6 ? semester : 3;
    final gender = e?['gender'] as String?;
    _gender = const ['male', 'female', 'other'].contains(gender)
        ? gender
        : null;
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _roll.dispose();
    _guardianName.dispose();
    _guardianPhone.dispose();
    _dob.dispose();
    _phone.dispose();
    _address.dispose();
    _emergencyName.dispose();
    _emergencyPhone.dispose();
    _admissionDate.dispose();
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
        role: AppRole.student,
        profileId: created['user_id'] as String? ?? '',
      ),
    );
  }

  Future<void> _save() async {
    if (!AuthService.canWrite(_user.role, AppModule.students)) {
      setState(
        () => _saveError =
            'You do not have permission to change student records.',
      );
      return;
    }
    if (!_formKey.currentState!.validate()) return;
    if (_courseId == null || _divisionId == null) {
      setState(() => _saveError = 'Select a course and division.');
      return;
    }
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      final service = StudentService.instance;
      if (widget.existing == null) {
        final created = await service.createStudent(
          actor: _user,
          fullName: _name.text,
          email: _email.text,
          rollNumber: _roll.text,
          divisionId: _divisionId!,
          courseId: _courseId!,
          semesterNumber: _semester,
          guardianName: _guardianName.text,
          guardianPhone: _guardianPhone.text,
          dateOfBirth: _dob.text.isEmpty ? null : _dob.text,
          gender: _gender,
          phone: _phone.text.isEmpty ? null : _phone.text,
          address: _address.text.isEmpty ? null : _address.text,
          emergencyContactName: _emergencyName.text.isEmpty
              ? null
              : _emergencyName.text,
          emergencyContactPhone: _emergencyPhone.text.isEmpty
              ? null
              : _emergencyPhone.text,
          admissionDate: _admissionDate.text.isEmpty
              ? null
              : _admissionDate.text,
          password: _password.text.isEmpty ? null : _password.text,
        );
        await _showGuidance(created);
      } else {
        await service.updateStudent(
          actor: _user,
          studentRow: widget.existing!,
          changes: {
            'roll_number': _roll.text.trim(),
            'division_id': _divisionId,
            'course_id': _courseId,
            'semester_number': _semester,
            'guardian_name': _guardianName.text.trim(),
            'guardian_phone': _guardianPhone.text.trim(),
            'date_of_birth': _dob.text.isEmpty ? null : _dob.text.trim(),
            'gender': _gender,
            'phone': _phone.text.trim(),
            'address': _address.text.trim(),
            'emergency_contact_name': _emergencyName.text.trim(),
            'emergency_contact_phone': _emergencyPhone.text.trim(),
            'admission_date': _admissionDate.text.isEmpty
                ? null
                : _admissionDate.text.trim(),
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
    final divisionsForCourse = widget.divisions
        .where((d) => d['course_id'] == _courseId)
        .toList();
    return AlertDialog(
      title: Text(isNew ? 'Add student' : 'Edit student'),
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
                      controller: _roll,
                      decoration: const InputDecoration(
                        labelText: 'Roll number *',
                      ),
                      validator: _required,
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (isNew && _courseId != null)
                    TextButton(
                      onPressed: () {
                        final matches = widget.courses
                            .where((c) => c['id'] == _courseId)
                            .toList();
                        if (matches.isEmpty) return;
                        setState(() {
                          _roll.text = StudentService.nextRollNumber(
                            matches.first['code'] as String? ?? '',
                            DateTime.now().year,
                            widget.existingRolls,
                          );
                        });
                      },
                      child: const Text('Auto'),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              if (widget.courses.isEmpty)
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'No courses available — add courses first.',
                    style: TextStyle(color: AppTheme.error),
                  ),
                )
              else
                DropdownButtonFormField<String>(
                  initialValue: _courseId,
                  decoration: const InputDecoration(labelText: 'Course *'),
                  items: widget.courses
                      .map(
                        (c) => DropdownMenuItem<String>(
                          value: c['id'] as String,
                          child: Text(c['name'] as String),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setState(() {
                    _courseId = v;
                    _divisionId = null;
                  }),
                  validator: (v) => v == null ? 'Required' : null,
                ),
              const SizedBox(height: 12),
              if (_courseId == null)
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Select a course first to choose a division.',
                    style: TextStyle(color: AppTheme.textSecondary),
                  ),
                )
              else if (divisionsForCourse.isEmpty)
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'No divisions available for this course — '
                    'add divisions first.',
                    style: TextStyle(color: AppTheme.error),
                  ),
                )
              else
                DropdownButtonFormField<String>(
                  key: ValueKey(_courseId),
                  initialValue: _divisionId,
                  decoration: const InputDecoration(labelText: 'Division *'),
                  items: divisionsForCourse
                      .map(
                        (d) => DropdownMenuItem<String>(
                          value: d['id'] as String,
                          child: Text('Division ${d['name']}'),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setState(() => _divisionId = v),
                  validator: (v) => v == null ? 'Required' : null,
                ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                initialValue: _semester,
                decoration: const InputDecoration(labelText: 'Semester'),
                items: [1, 2, 3, 4, 5, 6]
                    .map(
                      (n) => DropdownMenuItem(
                        value: n,
                        child: Text('Semester $n'),
                      ),
                    )
                    .toList(),
                onChanged: (v) => setState(() => _semester = v ?? 3),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _dob,
                decoration: const InputDecoration(
                  labelText: 'Date of birth (YYYY-MM-DD)',
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _gender,
                decoration: const InputDecoration(labelText: 'Gender'),
                items: const [
                  DropdownMenuItem(value: 'male', child: Text('Male')),
                  DropdownMenuItem(value: 'female', child: Text('Female')),
                  DropdownMenuItem(value: 'other', child: Text('Other')),
                ],
                onChanged: (v) => setState(() => _gender = v),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _phone,
                decoration: const InputDecoration(labelText: 'Phone'),
                keyboardType: TextInputType.phone,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _address,
                decoration: const InputDecoration(labelText: 'Address'),
                maxLines: 2,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _guardianName,
                decoration: const InputDecoration(labelText: 'Guardian name'),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _guardianPhone,
                decoration: const InputDecoration(labelText: 'Guardian phone'),
                keyboardType: TextInputType.phone,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _emergencyName,
                decoration: const InputDecoration(
                  labelText: 'Emergency contact name',
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _emergencyPhone,
                decoration: const InputDecoration(
                  labelText: 'Emergency contact phone',
                ),
                keyboardType: TextInputType.phone,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _admissionDate,
                decoration: const InputDecoration(
                  labelText: 'Admission date (YYYY-MM-DD)',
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
                  'If an initial password is set, the student can sign in '
                  'with it right away (demo mode). Leave it blank to create '
                  'the profile only.',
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
                  widget.courses.isEmpty ||
                  !AuthService.canWrite(_user.role, AppModule.students)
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
