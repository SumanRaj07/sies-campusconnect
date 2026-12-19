import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_errors.dart';
import '../../core/theme/app_theme.dart';
import '../../models/models.dart';
import '../../providers/providers.dart';
import '../../services/auth_service.dart';
import '../../services/syllabus_service.dart';
import '../../widgets/app_shell.dart';
import '../../widgets/scope_guard.dart';

/// Syllabus tracker.
///
/// Subjects with units, chapters and topics; teacher assignment;
/// planned-hour targets; completed vs pending topics; completion %
/// per subject / teacher / department / semester; progress views and
/// completion reports. Students see their own subjects read-only.
class SyllabusPage extends ConsumerStatefulWidget {
  const SyllabusPage({super.key});

  @override
  ConsumerState<SyllabusPage> createState() => _SyllabusPageState();
}

class _SyllabusPageState extends ConsumerState<SyllabusPage> {
  bool _loading = true;
  String? _error;

  List<Map<String, dynamic>> _subjects = [];
  List<Map<String, dynamic>> _courses = [];
  List<Map<String, dynamic>> _departments = [];
  List<Map<String, dynamic>> _divisions = [];
  List<Map<String, dynamic>> _teachers = [];
  List<Map<String, dynamic>> _users = [];
  List<Map<String, dynamic>> _academicYears = [];
  List<Map<String, dynamic>> _units = [];
  List<Map<String, dynamic>> _topics = [];
  List<Map<String, dynamic>> _progress = [];
  List<Map<String, dynamic>> _assignments = [];

  Map<String, double> _subjectCompletion = {};
  Map<String, double> _teacherCompletion = {};

  String? _deptId;
  int? _semesterNumber;
  String _search = '';
  String? _selectedSubjectId;
  String? _statusDivisionId;
  String? _statusTeacherId;

  Map<String, dynamic>? _myTeacher;
  Map<String, dynamic>? _myStudent;

  User? get _user => ref.watch(currentUserProvider);
  SyllabusService get _service => SyllabusService.instance;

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
        db.fetchAll('subjects', orderBy: 'code'),
        db.fetchAll('courses', orderBy: 'name'),
        db.fetchAll('departments', orderBy: 'name'),
        db.fetchAll('divisions'),
        db.fetchAll('teachers'),
        db.fetchAll('users'),
        db.fetchAll('academic_years'),
        db.fetchAll('teacher_assignments'),
      ]);
      final user = AuthService.instance.currentUser;
      Map<String, dynamic>? myTeacher;
      Map<String, dynamic>? myStudent;
      if (user != null) {
        myTeacher = results[4]
            .where((t) => t['user_id'] == user.id)
            .firstOrNull;
        if (user.role == AppRole.student) {
          final students = await db.fetchAll(
            'students',
            equals: {'user_id': user.id},
          );
          myStudent = students.firstOrNull;
        }
      }
      if (!mounted) return;
      setState(() {
        _subjects = results[0];
        _courses = results[1];
        _departments = results[2];
        _divisions = results[3];
        _teachers = results[4];
        _users = results[5];
        _academicYears = results[6];
        _assignments = results[7];
        _myTeacher = myTeacher;
        _myStudent = myStudent;
        if (user?.role == AppRole.hod || user?.role == AppRole.teacher) {
          _deptId = user?.departmentId;
        }
        _loading = false;
      });
      await _loadCompletion();
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load the syllabus. ${friendlyError(e)}';
      });
    }
  }

  Future<void> _loadCompletion() async {
    try {
      final completion = <String, double>{};
      for (final subject in _subjects) {
        completion[subject['id'] as String] = await _service
            .completionForSubject(subject['id'] as String);
      }
      var teacherCompletion = <String, double>{};
      final role = _user?.role;
      if (role == AppRole.principal ||
          role == AppRole.administrator ||
          role == AppRole.hod) {
        final reportTeachers = role == AppRole.hod
            ? _teachers
                  .where((t) => t['department_id'] == _user?.departmentId)
                  .toList()
            : _teachers;
        for (final teacher in reportTeachers) {
          teacherCompletion[teacher['id'] as String] =
              await _completionForTeacher(teacher['id'] as String);
        }
      }
      if (!mounted) return;
      setState(() {
        _subjectCompletion = completion;
        _teacherCompletion = teacherCompletion;
      });
    } on Exception {
      // Completion numbers are a convenience; the list still renders.
    }
  }

  /// Average completion across a teacher's assigned subjects.
  Future<double> _completionForTeacher(String teacherId) async {
    final bySubject = await _service.completionByTeacher(teacherId);
    if (bySubject.isEmpty) return 0;
    final sum = bySubject.values.fold<double>(0, (a, b) => a + b);
    return sum / bySubject.length;
  }

  Future<void> _selectSubject(String subjectId) async {
    setState(() {
      _selectedSubjectId = subjectId;
      _statusDivisionId = null;
      _statusTeacherId = _myTeacher?['id'] as String?;
    });
    await _loadSubjectDetail(subjectId);
  }

  Future<void> _loadSubjectDetail(String subjectId) async {
    try {
      final units = await _service.unitsForSubject(subjectId);
      final topics = await _service.topicsForSubject(subjectId);
      final progress = await _service.progressRows();
      final assignments = await _service.assignmentsForSubject(subjectId);
      if (!mounted) return;
      setState(() {
        _units = units;
        _topics = topics;
        _progress = progress;
        _assignments = [
          ..._assignments.where((a) => a['subject_id'] != subjectId),
          ...assignments,
        ];
      });
    } on Exception catch (e) {
      _showMessage(
        'Could not load subject detail. ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  // ------------------------------------------------------------------
  // Lookups / scoping
  // ------------------------------------------------------------------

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

  String _subjectLabel(Map<String, dynamic> subject) {
    return '${subject['code']} — ${subject['name']}';
  }

  String _divisionLabel(String divisionId) {
    final row = _divisions.where((d) => d['id'] == divisionId).firstOrNull;
    if (row == null) return '—';
    final course = _courses
        .where((c) => c['id'] == row['course_id'])
        .firstOrNull;
    return '${course?['code'] ?? ''} Div ${row['name']}';
  }

  String _currentAcademicYearId() {
    final current = _academicYears
        .where((y) => y['is_current'] == true)
        .firstOrNull;
    if (current != null) return current['id'] as String;
    if (_academicYears.isNotEmpty) return _academicYears.first['id'] as String;
    return '';
  }

  List<Map<String, dynamic>> get _filteredSubjects {
    var rows = _subjects;
    final role = _user?.role;
    if (role == AppRole.student) {
      // No linked student record -> no subjects, never all subjects.
      if (_myStudent == null) return [];
      rows = rows
          .where((s) => s['course_id'] == _myStudent!['course_id'])
          .toList();
    } else if (role == AppRole.hod || role == AppRole.teacher) {
      // Pinned to their own department; the filter cannot widen it.
      final deptId = _user?.departmentId;
      if (deptId == null) return [];
      final deptCourseIds = _courses
          .where((c) => c['department_id'] == deptId)
          .map((c) => c['id'] as String)
          .toSet();
      rows = rows.where((s) => deptCourseIds.contains(s['course_id'])).toList();
    } else if (_deptId != null) {
      final deptCourseIds = _courses
          .where((c) => c['department_id'] == _deptId)
          .map((c) => c['id'] as String)
          .toSet();
      rows = rows.where((s) => deptCourseIds.contains(s['course_id'])).toList();
    }
    if (_semesterNumber != null) {
      rows = rows
          .where((s) => s['semester_number'] == _semesterNumber)
          .toList();
    }
    if (_search.isNotEmpty) {
      final q = _search.toLowerCase();
      rows = rows.where((s) {
        return (s['name'] as String).toLowerCase().contains(q) ||
            (s['code'] as String).toLowerCase().contains(q);
      }).toList();
    }
    return rows;
  }

  /// Add/delete units and topics: principal, administrator, HOD.
  /// Teachers only update progress; students are view-only.
  bool get _canEditStructure {
    final role = _user?.role;
    return role != null && (AuthService.canManage(role) || role == AppRole.hod);
  }

  /// Assign a subject to a teacher: principal, administrator, HOD.
  bool get _canAssign => _canEditStructure;

  /// Record topic progress (principal, administrator, HOD, teacher).
  bool get _canMarkProgress {
    final role = _user?.role;
    return role != null && AuthService.canWrite(role, AppModule.syllabus);
  }

  Widget _dropdownHint(String message) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        message,
        style: const TextStyle(color: AppTheme.textSecondary),
      ),
    );
  }

  /// Divisions this subject is taught in for the current teacher (or
  /// all divisions of the subject's course for HOD / Principal).
  List<Map<String, dynamic>> _statusDivisions(String subjectId) {
    final subject = _subjects.where((s) => s['id'] == subjectId).firstOrNull;
    if (subject == null) return [];
    final courseDivisions = _divisions
        .where((d) => d['course_id'] == subject['course_id'])
        .toList();
    if (_user?.role == AppRole.teacher && _myTeacher != null) {
      final assigned = _assignments
          .where(
            (a) =>
                a['subject_id'] == subjectId &&
                a['teacher_id'] == _myTeacher!['id'],
          )
          .map((a) => a['division_id'] as String)
          .toSet();
      return courseDivisions.where((d) => assigned.contains(d['id'])).toList();
    }
    return courseDivisions;
  }

  String? _progressStatusFor(String topicId) {
    final rows = _progress.where((p) => p['topic_id'] == topicId).toList();
    if (_statusTeacherId != null) {
      rows.retainWhere((p) => p['teacher_id'] == _statusTeacherId);
    }
    if (_statusDivisionId != null) {
      rows.retainWhere((p) => p['division_id'] == _statusDivisionId);
    }
    if (rows.isEmpty) return SyllabusTopicStatus.pending;
    return rows.first['status'] as String? ?? SyllabusTopicStatus.pending;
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

  Future<void> _addUnit(String subjectId) async {
    final user = _user;
    if (user == null) return;
    if (!_canEditStructure) {
      _showMessage(
        'Only the HOD, Principal or Administrator can add units.',
        isError: true,
      );
      return;
    }
    final titleController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final nextNumber = _units.length + 1;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Add Unit $nextNumber'),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: titleController,
            decoration: const InputDecoration(labelText: 'Unit title'),
            validator: (v) =>
                (v == null || v.trim().isEmpty) ? 'Enter a title.' : null,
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
            child: const Text('Add'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _service.createUnit(
        createdBy: user,
        subjectId: subjectId,
        title: titleController.text,
        unitNumber: nextNumber,
      );
      _showMessage('Unit added.');
      await _loadSubjectDetail(subjectId);
      await _loadCompletion();
    } on StateError catch (e) {
      _showMessage(friendlyError(e), isError: true);
    } on Exception catch (e) {
      _showMessage(
        'Could not add the unit. ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  Future<void> _addTopic(String unitId, String subjectId) async {
    final user = _user;
    if (user == null) return;
    if (!_canEditStructure) {
      _showMessage(
        'Only the HOD, Principal or Administrator can add topics.',
        isError: true,
      );
      return;
    }
    final titleController = TextEditingController();
    final hoursController = TextEditingController(text: '1');
    final formKey = GlobalKey<FormState>();
    final nextNumber = _topics.where((t) => t['unit_id'] == unitId).length + 1;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Add Topic $nextNumber'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: titleController,
                decoration: const InputDecoration(labelText: 'Topic title'),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Enter a title.' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: hoursController,
                decoration: const InputDecoration(
                  labelText: 'Planned hours (target)',
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: (v) {
                  final parsed = double.tryParse(v ?? '');
                  if (parsed == null || parsed < 0) {
                    return 'Enter valid planned hours.';
                  }
                  return null;
                },
              ),
            ],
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
            child: const Text('Add'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _service.createTopic(
        createdBy: user,
        unitId: unitId,
        title: titleController.text,
        topicNumber: nextNumber,
        plannedHours: double.parse(hoursController.text),
      );
      _showMessage('Topic added.');
      await _loadSubjectDetail(subjectId);
      await _loadCompletion();
    } on StateError catch (e) {
      _showMessage(friendlyError(e), isError: true);
    } on Exception catch (e) {
      _showMessage(
        'Could not add the topic. ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  Future<void> _deleteUnit(String unitId, String subjectId) async {
    final user = _user;
    if (user == null) return;
    if (!_canEditStructure) {
      _showMessage(
        'Only the HOD, Principal or Administrator can delete units.',
        isError: true,
      );
      return;
    }
    final ok = await _confirm(
      'Delete unit',
      'Delete this unit and all its topics? This cannot be undone.',
    );
    if (!ok) return;
    try {
      await _service.deleteUnit(deletedBy: user, unitId: unitId);
      _showMessage('Unit deleted.');
      await _loadSubjectDetail(subjectId);
      await _loadCompletion();
    } on Exception catch (e) {
      _showMessage(
        'Could not delete the unit. ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  Future<void> _deleteTopic(String topicId, String subjectId) async {
    final user = _user;
    if (user == null) return;
    if (!_canEditStructure) {
      _showMessage(
        'Only the HOD, Principal or Administrator can delete topics.',
        isError: true,
      );
      return;
    }
    final ok = await _confirm(
      'Delete topic',
      'Delete this topic? This cannot be undone.',
    );
    if (!ok) return;
    try {
      await _service.deleteTopic(deletedBy: user, topicId: topicId);
      _showMessage('Topic deleted.');
      await _loadSubjectDetail(subjectId);
      await _loadCompletion();
    } on Exception catch (e) {
      _showMessage(
        'Could not delete the topic. ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  Future<void> _setTopicStatus(
    String topicId,
    String status,
    String subjectId,
  ) async {
    final user = _user;
    if (user == null) return;
    if (!_canMarkProgress) {
      _showMessage(
        'You do not have permission to update syllabus progress.',
        isError: true,
      );
      return;
    }
    var teacherId = _statusTeacherId;
    if (user.role == AppRole.teacher) {
      // Teachers record progress only for themselves.
      teacherId = _myTeacher?['id'] as String?;
      if (teacherId == null) {
        _showMessage(
          'No teacher record is linked to your account, so progress '
          'cannot be recorded.',
          isError: true,
        );
        return;
      }
    }
    final divisionId = _statusDivisionId;
    if (teacherId == null || divisionId == null) {
      _showMessage(
        'Select a teacher and division first to record progress.',
        isError: true,
      );
      return;
    }
    try {
      await _service.setTopicStatus(
        updatedBy: user,
        topicId: topicId,
        teacherId: teacherId,
        divisionId: divisionId,
        status: status,
      );
      await _loadSubjectDetail(subjectId);
      await _loadCompletion();
    } on StateError catch (e) {
      _showMessage(friendlyError(e), isError: true);
    } on Exception catch (e) {
      _showMessage(
        'Could not update progress. ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  Future<void> _assignTeacher(String subjectId) async {
    final user = _user;
    if (user == null) return;
    if (!_canAssign) {
      _showMessage(
        'Only the HOD, Principal or Administrator can assign subjects.',
        isError: true,
      );
      return;
    }
    if (_currentAcademicYearId().isEmpty) {
      _showMessage(
        'No academic year exists yet, so a subject cannot be assigned.',
        isError: true,
      );
      return;
    }
    String? teacherId;
    String? divisionId;
    final subject = _subjects.where((s) => s['id'] == subjectId).firstOrNull;
    final divisions = _divisions
        .where((d) => d['course_id'] == subject?['course_id'])
        .toList();
    final subjectDeptId = _courses
        .where((c) => c['id'] == subject?['course_id'])
        .firstOrNull?['department_id'];
    final assignableTeachers = user.role == AppRole.hod
        ? _teachers
              .where((t) => t['department_id'] == user.departmentId)
              .toList()
        : _teachers.where((t) => t['department_id'] == subjectDeptId).toList();
    String? formError;
    final formKey = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Assign subject to teacher'),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (assignableTeachers.isEmpty)
                  const Text(
                    'No teachers found in your scope. A teacher must '
                    'exist before a subject can be assigned.',
                    style: TextStyle(color: AppTheme.textSecondary),
                  )
                else
                  DropdownButtonFormField<String>(
                    initialValue: teacherId,
                    decoration: const InputDecoration(
                      labelText: 'Teacher',
                      hintText: 'Select a teacher',
                    ),
                    items: assignableTeachers
                        .map(
                          (t) => DropdownMenuItem(
                            value: t['id'] as String,
                            child: Text(_teacherName(t['id'] as String)),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => setDialogState(() => teacherId = v),
                    validator: (v) => v == null ? 'Select a teacher.' : null,
                  ),
                const SizedBox(height: 12),
                if (divisions.isEmpty)
                  const Text(
                    'No divisions found for this subject\'s course. '
                    'A division must exist before a subject can be '
                    'assigned.',
                    style: TextStyle(color: AppTheme.textSecondary),
                  )
                else
                  DropdownButtonFormField<String>(
                    initialValue: divisionId,
                    decoration: const InputDecoration(
                      labelText: 'Division',
                      hintText: 'Select a division',
                    ),
                    items: divisions
                        .map(
                          (d) => DropdownMenuItem(
                            value: d['id'] as String,
                            child: Text(_divisionLabel(d['id'] as String)),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => setDialogState(() => divisionId = v),
                    validator: (v) => v == null ? 'Select a division.' : null,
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
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: assignableTeachers.isEmpty || divisions.isEmpty
                  ? null
                  : () {
                      if (!(formKey.currentState?.validate() ?? false)) {
                        return;
                      }
                      final teacher = _teachers
                          .where((t) => t['id'] == teacherId)
                          .firstOrNull;
                      final division = _divisions
                          .where((d) => d['id'] == divisionId)
                          .firstOrNull;
                      if (division != null &&
                          subject != null &&
                          division['course_id'] != subject['course_id']) {
                        setDialogState(
                          () => formError =
                              'The selected division does not belong '
                              'to this subject\'s course.',
                        );
                        return;
                      }
                      if (teacher != null &&
                          subjectDeptId != null &&
                          teacher['department_id'] != subjectDeptId) {
                        setDialogState(
                          () => formError =
                              'The selected teacher is not in this '
                              'subject\'s department.',
                        );
                        return;
                      }
                      Navigator.of(context).pop(true);
                    },
              child: const Text('Assign'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await _service.assignSubject(
        assignedBy: user,
        teacherId: teacherId!,
        subjectId: subjectId,
        divisionId: divisionId!,
        academicYearId: _currentAcademicYearId(),
      );
      _showMessage('Subject assigned.');
      await _loadSubjectDetail(subjectId);
    } on StateError catch (e) {
      _showMessage(friendlyError(e), isError: true);
    } on Exception catch (e) {
      _showMessage(
        'Could not assign the subject. ${friendlyError(e)}',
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
        title: 'Syllabus Tracker',
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (lacksDepartment(user)) {
      return const AppShell(
        title: 'Syllabus Tracker',
        body: NoDepartmentView(),
      );
    }
    if (!AuthService.canAccess(user.role, AppModule.syllabus)) {
      return AppShell(
        title: 'Syllabus Tracker',
        body: Padding(
          padding: AppTheme.pagePadding,
          child: AppTheme.card(
            child: const Text(
              'You do not have access to the Syllabus Tracker.',
            ),
          ),
        ),
      );
    }
    return AppShell(
      title: 'Syllabus Tracker',
      actions: [
        IconButton(
          icon: const Icon(Icons.refresh_outlined),
          tooltip: 'Refresh',
          onPressed: _load,
        ),
      ],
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
                  _filters(),
                  const SizedBox(height: 12),
                  if (_selectedSubjectId != null) ...[
                    _subjectDetail(),
                    const SizedBox(height: 12),
                  ],
                  if (_teacherCompletion.isNotEmpty) ...[
                    _teacherReport(),
                    const SizedBox(height: 12),
                  ],
                  Text(
                    'Subjects',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  if (_filteredSubjects.isEmpty)
                    AppTheme.card(
                      child: Text(
                        _user?.role == AppRole.student && _myStudent == null
                            ? 'No student record is linked to this '
                                  'account yet, so no subjects can be '
                                  'shown.'
                            : 'No subjects match the current filters.',
                        style: const TextStyle(color: AppTheme.textSecondary),
                      ),
                    ),
                  for (final subject in _filteredSubjects)
                    _subjectCard(subject),
                ],
              ),
            ),
    );
  }

  Widget _filters() {
    // HODs/teachers are pinned to their own department and students to
    // their course, so only principal/administrator get a dept filter.
    final showDeptFilter = _user != null && AuthService.canManage(_user!.role);
    return AppTheme.card(
      child: Column(
        children: [
          TextField(
            decoration: const InputDecoration(
              labelText: 'Search subject',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (v) => setState(() => _search = v),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              if (showDeptFilter) ...[
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _departments.any((d) => d['id'] == _deptId)
                        ? _deptId
                        : null,
                    decoration: const InputDecoration(labelText: 'Department'),
                    items: [
                      const DropdownMenuItem(
                        value: null,
                        child: Text('All departments'),
                      ),
                      ..._departments.map(
                        (d) => DropdownMenuItem(
                          value: d['id'] as String,
                          child: Text(d['name'] as String),
                        ),
                      ),
                    ],
                    onChanged: (v) => setState(() => _deptId = v),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: DropdownButtonFormField<int>(
                  initialValue: safeDropdownValue(_semesterNumber, [
                    null,
                    for (var n = 1; n <= 6; n++) n,
                  ]),
                  decoration: const InputDecoration(
                    labelText: 'Semester',
                    hintText: 'Select a semester',
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('All semesters'),
                    ),
                    for (var n = 1; n <= 6; n++)
                      DropdownMenuItem(value: n, child: Text('Semester $n')),
                  ],
                  onChanged: (v) => setState(() => _semesterNumber = v),
                ),
              ),
            ],
          ),
          if (showDeptFilter && _departments.isEmpty)
            _dropdownHint('No departments found.'),
        ],
      ),
    );
  }

  Widget _teacherReport() {
    return AppTheme.card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Completion by teacher',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          for (final entry in _teacherCompletion.entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Expanded(child: Text(_teacherName(entry.key))),
                  Text(
                    '${entry.value.toStringAsFixed(1)}%',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _subjectCard(Map<String, dynamic> subject) {
    final pct = _subjectCompletion[subject['id'] as String] ?? 0;
    final selected = _selectedSubjectId == subject['id'];
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        onTap: () => _selectSubject(subject['id'] as String),
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        child: AppTheme.card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _subjectLabel(subject),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  AppTheme.statusChip(
                    '${pct.toStringAsFixed(1)}%',
                    pct >= 75
                        ? AppTheme.success
                        : pct > 0
                        ? AppTheme.warning
                        : AppTheme.textSecondary,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Semester ${subject['semester_number']} • '
                '${subject['credits'] ?? 2} credits'
                '${selected ? ' • Open' : ''}',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: pct / 100,
                backgroundColor: AppTheme.border,
                color: pct >= 75 ? AppTheme.success : AppTheme.warning,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _subjectDetail() {
    final subject = _subjects
        .where((s) => s['id'] == _selectedSubjectId)
        .firstOrNull;
    if (subject == null) return const SizedBox.shrink();
    final subjectId = subject['id'] as String;
    final pct = _subjectCompletion[subjectId] ?? 0;
    final divisions = _statusDivisions(subjectId);
    final subjectAssignments = _assignments
        .where((a) => a['subject_id'] == subjectId)
        .toList();
    final completedCount = _topics.where((t) {
      final status = _progressStatusFor(t['id'] as String);
      return status == SyllabusTopicStatus.completed;
    }).length;
    final isTeacher = _user?.role == AppRole.teacher;
    final progressTeachers = _user?.role == AppRole.hod
        ? _teachers
              .where((t) => t['department_id'] == _user?.departmentId)
              .toList()
        : _teachers;
    return AppTheme.card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _subjectLabel(subject),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close),
                tooltip: 'Close detail',
                onPressed: () => setState(() => _selectedSubjectId = null),
              ),
            ],
          ),
          Text(
            'Completion: ${pct.toStringAsFixed(1)}% '
            '($completedCount of ${_topics.length} topics completed)',
            style: const TextStyle(color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 12),
          if (_canMarkProgress) ...[
            if (isTeacher && _myTeacher == null)
              const Text(
                'No teacher record is linked to your account, so '
                'progress cannot be recorded.',
                style: TextStyle(color: AppTheme.textSecondary),
              )
            else if (isTeacher)
              Text(
                'Recording progress as '
                '${_teacherName(_myTeacher!['id'] as String)}',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
            if (isTeacher) const SizedBox(height: 12),
            Row(
              children: [
                if (!isTeacher) ...[
                  Expanded(
                    child: progressTeachers.isEmpty
                        ? const Text(
                            'No teachers found in your scope.',
                            style: TextStyle(color: AppTheme.textSecondary),
                          )
                        : DropdownButtonFormField<String>(
                            initialValue:
                                progressTeachers.any(
                                  (t) => t['id'] == _statusTeacherId,
                                )
                                ? _statusTeacherId
                                : null,
                            decoration: const InputDecoration(
                              labelText: 'Teacher (for progress)',
                            ),
                            items: progressTeachers
                                .map(
                                  (t) => DropdownMenuItem(
                                    value: t['id'] as String,
                                    child: Text(
                                      _teacherName(t['id'] as String),
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) =>
                                setState(() => _statusTeacherId = v),
                          ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: divisions.isEmpty
                      ? Text(
                          isTeacher
                              ? 'You are not assigned to any division '
                                    'for this subject, so progress '
                                    'cannot be recorded.'
                              : 'No divisions found for this subject.',
                          style: const TextStyle(color: AppTheme.textSecondary),
                        )
                      : DropdownButtonFormField<String>(
                          initialValue:
                              divisions.any((d) => d['id'] == _statusDivisionId)
                              ? _statusDivisionId
                              : null,
                          decoration: const InputDecoration(
                            labelText: 'Division (for progress)',
                          ),
                          items: divisions
                              .map(
                                (d) => DropdownMenuItem(
                                  value: d['id'] as String,
                                  child: Text(
                                    _divisionLabel(d['id'] as String),
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: (v) =>
                              setState(() => _statusDivisionId = v),
                        ),
                ),
              ],
            ),
            const SizedBox(height: 12),
          ],
          if (subjectAssignments.isNotEmpty) ...[
            Text(
              'Assigned teachers',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            for (final a in subjectAssignments)
              Text(
                '${_teacherName(a['teacher_id'] as String)} — '
                '${_divisionLabel(a['division_id'] as String)}',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
            const SizedBox(height: 12),
          ],
          if (_canAssign)
            OutlinedButton(
              onPressed: () => _assignTeacher(subjectId),
              child: const Text('Assign subject to teacher'),
            ),
          if (_canAssign) const SizedBox(height: 12),
          if (_units.isEmpty)
            const Text(
              'No units defined for this subject yet.',
              style: TextStyle(color: AppTheme.textSecondary),
            ),
          for (final unit in _units) _unitSection(unit, subjectId),
          if (_canEditStructure) ...[
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => _addUnit(subjectId),
              child: const Text('Add unit'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _unitSection(Map<String, dynamic> unit, String subjectId) {
    final unitTopics = _topics
        .where((t) => t['unit_id'] == unit['id'])
        .toList();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Unit ${unit['unit_number']}: ${unit['title']}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (_canEditStructure)
                IconButton(
                  icon: const Icon(Icons.delete_outline),
                  tooltip: 'Delete unit',
                  onPressed: () => _deleteUnit(unit['id'] as String, subjectId),
                ),
            ],
          ),
          if (unitTopics.isEmpty)
            const Text(
              'No topics in this unit yet.',
              style: TextStyle(color: AppTheme.textSecondary),
            ),
          for (final topic in unitTopics) _topicRow(topic, subjectId),
          if (_canEditStructure)
            TextButton(
              onPressed: () => _addTopic(unit['id'] as String, subjectId),
              child: const Text('Add topic'),
            ),
        ],
      ),
    );
  }

  Widget _topicRow(Map<String, dynamic> topic, String subjectId) {
    final topicId = topic['id'] as String;
    final status = _progressStatusFor(topicId);
    final canMark =
        _canMarkProgress &&
        _statusDivisionId != null &&
        (_user?.role == AppRole.teacher
            ? _myTeacher != null
            : _statusTeacherId != null);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${topic['topic_number']}. ${topic['title']}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  'Target: ${topic['planned_hours'] ?? 0} hrs',
                  style: const TextStyle(color: AppTheme.textSecondary),
                ),
              ],
            ),
          ),
          AppTheme.statusChip(
            SyllabusTopicStatus.label(status ?? SyllabusTopicStatus.pending),
            status == SyllabusTopicStatus.completed
                ? AppTheme.success
                : status == SyllabusTopicStatus.inProgress
                ? AppTheme.warning
                : AppTheme.textSecondary,
          ),
          const SizedBox(width: 8),
          if (canMark)
            DropdownButton<String>(
              value: status,
              items: SyllabusTopicStatus.all
                  .map(
                    (s) => DropdownMenuItem(
                      value: s,
                      child: Text(SyllabusTopicStatus.label(s)),
                    ),
                  )
                  .toList(),
              onChanged: (v) {
                if (v != null) _setTopicStatus(topicId, v, subjectId);
              },
            ),
          if (_canEditStructure)
            IconButton(
              icon: const Icon(Icons.delete_outline, size: 20),
              tooltip: 'Delete topic',
              onPressed: () => _deleteTopic(topicId, subjectId),
            ),
        ],
      ),
    );
  }
}
