import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/app_errors.dart';
import '../../core/theme/app_theme.dart';
import '../../models/models.dart';
import '../../providers/providers.dart';
import '../../services/auth_service.dart';
import '../../services/timetable_service.dart';
import '../../widgets/app_shell.dart';
import '../../widgets/scope_guard.dart';

/// Lecture scheduler / timetable.
///
/// Principal, administrator and HOD create / edit / cancel / reschedule
/// lectures with conflict detection for teacher, classroom AND division —
/// a conflicting lecture is blocked, never saved. Daily, weekly and
/// monthly views. Teachers, students and parents get a read-only view:
/// students see only their own division, parents their child's division,
/// teachers their own lectures, HODs their department.
class TimetablePage extends ConsumerStatefulWidget {
  const TimetablePage({super.key});

  @override
  ConsumerState<TimetablePage> createState() => _TimetablePageState();
}

class _TimetablePageState extends ConsumerState<TimetablePage> {
  bool _loading = true;
  String? _error;
  String _view = 'weekly';

  List<Map<String, dynamic>> _lectures = [];
  List<Map<String, dynamic>> _subjects = [];
  List<Map<String, dynamic>> _teachers = [];
  List<Map<String, dynamic>> _divisions = [];
  List<Map<String, dynamic>> _courses = [];
  List<Map<String, dynamic>> _users = [];
  List<Map<String, dynamic>> _classrooms = [];
  List<Map<String, dynamic>> _monthEntries = [];

  Map<String, dynamic>? _myTeacher;
  Map<String, dynamic>? _myStudent;

  DateTime _selectedDate = DateTime.now();
  DateTime _selectedMonth = DateTime(DateTime.now().year, DateTime.now().month);
  String? _divisionId;
  String? _teacherFilterId;
  String _search = '';

  User? get _user => ref.watch(currentUserProvider);
  TimetableService get _service => TimetableService.instance;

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
        db.fetchAll('lecture_schedules', orderBy: 'start_time'),
        db.fetchAll('subjects', orderBy: 'code'),
        db.fetchAll('teachers'),
        db.fetchAll('divisions', orderBy: 'name'),
        db.fetchAll('courses', orderBy: 'name'),
        db.fetchAll('users'),
        db.fetchAll('classrooms', orderBy: 'name'),
        db.fetchAll('students'),
      ]);
      final user = AuthService.instance.currentUser;
      Map<String, dynamic>? myTeacher;
      Map<String, dynamic>? myStudent;
      if (user != null) {
        myTeacher = results[2]
            .where((t) => t['user_id'] == user.id)
            .firstOrNull;
        if (user.role == AppRole.student) {
          myStudent = results[7]
              .where((s) => s['user_id'] == user.id)
              .firstOrNull;
        } else if (user.role == AppRole.parent) {
          final child = await AuthService.instance.childOfParent(user.id);
          if (child != null) {
            myStudent = results[7]
                .where((s) => s['id'] == child.id)
                .firstOrNull;
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _lectures = results[0];
        _subjects = results[1];
        _teachers = results[2];
        _divisions = results[3];
        _courses = results[4];
        _users = results[5];
        _classrooms = results[6];
        _myTeacher = myTeacher;
        _myStudent = myStudent;
        if ((user?.role == AppRole.student || user?.role == AppRole.parent) &&
            myStudent != null) {
          _divisionId = myStudent['division_id'] as String?;
        }
        _loading = false;
      });
      await _loadMonth();
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load the timetable. ${friendlyError(e)}';
      });
    }
  }

  Future<void> _loadMonth() async {
    try {
      final entries = await _service.lecturesForMonth(
        _selectedMonth,
        divisionId: _divisionId,
        teacherId: _scopedTeacherId,
      );
      if (!mounted) return;
      setState(() => _monthEntries = entries);
    } on Exception {
      // Monthly expansion is a convenience view; the weekly view still works.
    }
  }

  /// Teacher id to scope reads to, or null for unscoped roles.
  String? get _scopedTeacherId {
    if (_user?.role == AppRole.teacher) return _myTeacher?['id'] as String?;
    return _teacherFilterId;
  }

  /// Only principal, administrator and HOD manage the timetable.
  /// Teachers, students and parents get a read-only view.
  bool get _canManage {
    final role = _user?.role;
    return role != null && AuthService.canWrite(role, AppModule.timetable);
  }

  List<Map<String, dynamic>> get _scopedLectures {
    var rows = _lectures.where((l) => l['status'] != 'cancelled').toList();
    final role = _user?.role;
    if (role == AppRole.teacher) {
      if (_myTeacher == null) return [];
      rows = rows.where((l) => l['teacher_id'] == _myTeacher!['id']).toList();
    } else if (role == AppRole.student || role == AppRole.parent) {
      final ownDivision = _myStudent?['division_id'];
      if (ownDivision == null) return [];
      rows = rows.where((l) => l['division_id'] == ownDivision).toList();
    } else if (role == AppRole.hod) {
      if (_user?.departmentId == null) return [];
      final deptCourseIds = _courses
          .where((c) => c['department_id'] == _user!.departmentId)
          .map((c) => c['id'] as String)
          .toSet();
      final deptDivisionIds = _divisions
          .where((d) => deptCourseIds.contains(d['course_id']))
          .map((d) => d['id'] as String)
          .toSet();
      rows = rows
          .where((l) => deptDivisionIds.contains(l['division_id']))
          .toList();
    }
    if (_divisionId != null) {
      rows = rows.where((l) => l['division_id'] == _divisionId).toList();
    }
    if (_teacherFilterId != null) {
      rows = rows.where((l) => l['teacher_id'] == _teacherFilterId).toList();
    }
    if (_search.isNotEmpty) {
      final q = _search.toLowerCase();
      rows = rows.where((l) {
        final subject = _subjectLabel(l['subject_id'] as String).toLowerCase();
        final teacher = _teacherName(l['teacher_id'] as String).toLowerCase();
        return subject.contains(q) || teacher.contains(q);
      }).toList();
    }
    rows.sort((a, b) {
      final byDay = (a['day_of_week'] as int).compareTo(
        b['day_of_week'] as int,
      );
      if (byDay != 0) return byDay;
      return (a['start_time'] as String).compareTo(b['start_time'] as String);
    });
    return rows;
  }

  /// Division picker scope: student/parent own division only, teacher
  /// only divisions they teach, HOD only their department.
  List<Map<String, dynamic>> get _scopedDivisions {
    final role = _user?.role;
    if (role == AppRole.student || role == AppRole.parent) {
      final own = _myStudent?['division_id'];
      return _divisions.where((d) => d['id'] == own).toList();
    }
    if (role == AppRole.teacher) {
      if (_myTeacher == null) return [];
      final ids = _lectures
          .where((l) => l['teacher_id'] == _myTeacher!['id'])
          .map((l) => l['division_id'])
          .toSet();
      return _divisions.where((d) => ids.contains(d['id'])).toList();
    }
    if (role == AppRole.hod) {
      if (_user?.departmentId == null) return [];
      final deptCourseIds = _courses
          .where((c) => c['department_id'] == _user!.departmentId)
          .map((c) => c['id'] as String)
          .toSet();
      return _divisions
          .where((d) => deptCourseIds.contains(d['course_id']))
          .toList();
    }
    return _divisions;
  }

  /// Subjects/teachers pickable in the lecture form (HOD: own dept).
  List<Map<String, dynamic>> get _scopedSubjects {
    if (_user?.role != AppRole.hod) return _subjects;
    if (_user?.departmentId == null) return [];
    final deptCourseIds = _courses
        .where((c) => c['department_id'] == _user!.departmentId)
        .map((c) => c['id'])
        .toSet();
    return _subjects
        .where((s) => deptCourseIds.contains(s['course_id']))
        .toList();
  }

  List<Map<String, dynamic>> get _scopedTeachers {
    if (_user?.role != AppRole.hod) return _teachers;
    if (_user?.departmentId == null) return [];
    return _teachers
        .where((t) => t['department_id'] == _user!.departmentId)
        .toList();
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

  String _subjectLabel(String? subjectId) {
    if (subjectId == null) return '—';
    final row = _subjects.where((s) => s['id'] == subjectId).firstOrNull;
    if (row == null) return 'Unknown subject';
    return '${row['code']} — ${row['name']}';
  }

  String _divisionLabel(String? divisionId) {
    if (divisionId == null) return '—';
    final row = _divisions.where((d) => d['id'] == divisionId).firstOrNull;
    if (row == null) return '—';
    final course = _courses
        .where((c) => c['id'] == row['course_id'])
        .firstOrNull;
    return '${course?['code'] ?? ''} Div ${row['name']}';
  }

  String _classroomName(String? classroomId) {
    if (classroomId == null || classroomId.isEmpty) return '—';
    final row = _classrooms.where((c) => c['id'] == classroomId).firstOrNull;
    // Seed lectures reference room ids with no classroom row; show the
    // stored id itself in that case.
    return row?['name'] as String? ?? classroomId;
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

  void _showConflict(String message) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Scheduling conflict'),
        content: Text(
          'This lecture cannot be saved because it conflicts with the '
          'existing timetable:\n\n$message',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _openLectureForm({Map<String, dynamic>? existing}) async {
    final user = _user;
    if (user == null || !_canManage) return;
    String? subjectId = (existing?['subject_id'] as String?);
    String? teacherId =
        (existing?['teacher_id'] as String?) ??
        (_user?.role == AppRole.teacher
            ? (_myTeacher?['id'] as String?)
            : null);
    String? divisionId = (existing?['division_id'] as String?) ?? _divisionId;
    String classroomName = existing == null
        ? ''
        : _classroomName(existing['classroom_id'] as String?);
    int dayOfWeek = existing?['day_of_week'] as int? ?? _selectedDate.weekday;
    TimeOfDay start =
        _parseTime(existing?['start_time'] as String?) ??
        const TimeOfDay(hour: 9, minute: 0);
    TimeOfDay end =
        _parseTime(existing?['end_time'] as String?) ??
        const TimeOfDay(hour: 10, minute: 0);
    String sessionType =
        existing?['session_type'] as String? ?? SessionType.lecture;
    final formKey = GlobalKey<FormState>();
    final classroomController = TextEditingController(text: classroomName);
    String? formError;
    // Stale values (e.g. a subject outside the HOD's department) must
    // not be passed as initialValue when they are not in the items.
    if (!_scopedSubjects.any((s) => s['id'] == subjectId)) subjectId = null;
    if (!_scopedTeachers.any((t) => t['id'] == teacherId)) teacherId = null;
    if (!_scopedDivisions.any((d) => d['id'] == divisionId)) {
      divisionId = null;
    }
    if (!SessionType.all.contains(sessionType)) {
      sessionType = SessionType.lecture;
    }

    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(existing == null ? 'Add lecture' : 'Edit lecture'),
          content: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: subjectId,
                    decoration: const InputDecoration(labelText: 'Subject'),
                    items: _scopedSubjects
                        .map(
                          (s) => DropdownMenuItem(
                            value: s['id'] as String,
                            child: Text(_subjectLabel(s['id'] as String)),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => setDialogState(() => subjectId = v),
                    validator: (v) => v == null ? 'Select a subject.' : null,
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: teacherId,
                    decoration: const InputDecoration(labelText: 'Teacher'),
                    items: _scopedTeachers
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
                  DropdownButtonFormField<String>(
                    initialValue: divisionId,
                    decoration: const InputDecoration(labelText: 'Division'),
                    items: _scopedDivisions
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
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: classroomController,
                    decoration: const InputDecoration(
                      labelText: 'Classroom (e.g. Room 101)',
                    ),
                    validator: (v) => (v == null || v.trim().isEmpty)
                        ? 'Enter a classroom.'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int>(
                    initialValue: dayOfWeek,
                    decoration: const InputDecoration(labelText: 'Day'),
                    items: [
                      for (var d = 1; d <= 7; d++)
                        DropdownMenuItem(
                          value: d,
                          child: Text(TimetableService.weekdayName(d)),
                        ),
                    ],
                    onChanged: (v) =>
                        setDialogState(() => dayOfWeek = v ?? dayOfWeek),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: sessionType,
                    decoration: const InputDecoration(
                      labelText: 'Session type',
                    ),
                    items: SessionType.all
                        .map(
                          (t) => DropdownMenuItem(
                            value: t,
                            child: Text(SessionType.label(t)),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => setDialogState(
                      () => sessionType = v ?? SessionType.lecture,
                    ),
                  ),
                  if (formError != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      formError!,
                      style: const TextStyle(color: AppTheme.error),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () async {
                            final picked = await showTimePicker(
                              context: context,
                              initialTime: start,
                            );
                            if (picked != null) {
                              setDialogState(() => start = picked);
                            }
                          },
                          child: Text('Start ${start.format(context)}'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () async {
                            final picked = await showTimePicker(
                              context: context,
                              initialTime: end,
                            );
                            if (picked != null) {
                              setDialogState(() => end = picked);
                            }
                          },
                          child: Text('End ${end.format(context)}'),
                        ),
                      ),
                    ],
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
                if (!(formKey.currentState?.validate() ?? false)) return;
                // Subject and division must belong to the same course.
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
                        'The selected subject does not belong to the '
                        'selected division\'s course. Pick a subject '
                        'from the same course as the division.',
                  );
                  return;
                }
                Navigator.of(context).pop(true);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (saved != true) return;
    final startKey = _timeKey(start);
    final endKey = _timeKey(end);
    try {
      if (existing == null) {
        await _service.createLecture(
          createdBy: user,
          subjectId: subjectId!,
          teacherId: teacherId!,
          divisionId: divisionId!,
          classroomName: classroomController.text,
          dayOfWeek: dayOfWeek,
          startTime: startKey,
          endTime: endKey,
          sessionType: sessionType,
        );
        _showMessage('Lecture added.');
      } else {
        // Classroom is stored by id; resolve (or create) the named room.
        final classroomId = await _service.classroomIdForName(
          classroomController.text,
        );
        await _service.updateLecture(
          updatedBy: user,
          lectureId: existing['id'] as String,
          changes: {
            'subject_id': subjectId,
            'teacher_id': teacherId,
            'division_id': divisionId,
            'classroom_id': classroomId,
            'day_of_week': dayOfWeek,
            'start_time': startKey,
            'end_time': endKey,
            'session_type': sessionType,
          },
          reason: 'Edited from the timetable.',
        );
        _showMessage('Lecture updated.');
      }
      await _load();
    } on StateError catch (e) {
      _showConflict(e.message);
    } on Exception catch (e) {
      _showMessage(
        'Could not save the lecture. ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  Future<void> _cancelLecture(Map<String, dynamic> lecture) async {
    final user = _user;
    if (user == null || !_canManage) return;
    final ok = await _confirm(
      'Cancel lecture',
      'Cancel ${_subjectLabel(lecture['subject_id'] as String)} on '
          '${TimetableService.weekdayName(lecture['day_of_week'] as int)} '
          '${lecture['start_time']}–${lecture['end_time']}? Students and the '
          'teacher will be notified.',
    );
    if (!ok) return;
    try {
      await _service.cancelLecture(
        cancelledBy: user,
        lectureId: lecture['id'] as String,
        reason: 'Cancelled from the timetable.',
      );
      _showMessage('Lecture cancelled.');
      await _load();
    } on Exception catch (e) {
      _showMessage(
        'Could not cancel the lecture. ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  TimeOfDay? _parseTime(String? value) {
    if (value == null) return null;
    final parts = value.split(':');
    if (parts.length < 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null) return null;
    return TimeOfDay(hour: h, minute: m);
  }

  String _timeKey(TimeOfDay time) {
    final h = time.hour.toString().padLeft(2, '0');
    final m = time.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  // ------------------------------------------------------------------
  // Build
  // ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final user = _user;
    if (user == null) {
      return AppShell(
        title: 'Timetable',
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (!AuthService.canAccess(user.role, AppModule.timetable)) {
      return AppShell(
        title: 'Timetable',
        body: Padding(
          padding: AppTheme.pagePadding,
          child: AppTheme.card(
            child: const Text(
              'You do not have access to the Timetable module.',
            ),
          ),
        ),
      );
    }
    if (lacksDepartment(user)) {
      return const AppShell(title: 'Timetable', body: NoDepartmentView());
    }
    return AppShell(
      title: 'Timetable',
      floatingActionButton: _canManage
          ? FloatingActionButton(
              onPressed: () => _openLectureForm(),
              tooltip: 'Add lecture',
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
              child: Column(
                children: [
                  _filters(),
                  const SizedBox(height: 12),
                  Expanded(
                    child: _view == 'daily'
                        ? _dailyView()
                        : _view == 'weekly'
                        ? _weeklyView()
                        : _monthlyView(),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _filters() {
    return AppTheme.card(
      child: Column(
        children: [
          Wrap(
            spacing: 8,
            children: [
              for (final (value, label) in const [
                ('daily', 'Daily'),
                ('weekly', 'Weekly'),
                ('monthly', 'Monthly'),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: _view == value,
                  onSelected: (_) => setState(() => _view = value),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            decoration: const InputDecoration(
              labelText: 'Search subject or teacher',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (v) => setState(() => _search = v),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: safeDropdownValue(_divisionId, [
                    if (_user?.role != AppRole.student &&
                        _user?.role != AppRole.parent)
                      null,
                    ..._scopedDivisions.map((d) => d['id'] as String?),
                  ]),
                  decoration: const InputDecoration(
                    labelText: 'Division',
                    hintText: 'Select a division',
                  ),
                  items: [
                    if (_user?.role != AppRole.student &&
                        _user?.role != AppRole.parent)
                      const DropdownMenuItem(
                        value: null,
                        child: Text('All divisions'),
                      ),
                    ..._scopedDivisions.map(
                      (d) => DropdownMenuItem(
                        value: d['id'] as String,
                        child: Text(_divisionLabel(d['id'] as String)),
                      ),
                    ),
                  ],
                  onChanged: (v) {
                    setState(() => _divisionId = v);
                    _loadMonth();
                  },
                ),
              ),
              if (_user?.role == AppRole.principal ||
                  _user?.role == AppRole.administrator ||
                  _user?.role == AppRole.hod) ...[
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: safeDropdownValue(_teacherFilterId, [
                      null,
                      ..._scopedTeachers.map((t) => t['id'] as String?),
                    ]),
                    decoration: const InputDecoration(
                      labelText: 'Teacher',
                      hintText: 'Select a teacher',
                    ),
                    items: [
                      const DropdownMenuItem(
                        value: null,
                        child: Text('All teachers'),
                      ),
                      ..._scopedTeachers.map(
                        (t) => DropdownMenuItem(
                          value: t['id'] as String,
                          child: Text(_teacherName(t['id'] as String)),
                        ),
                      ),
                    ],
                    onChanged: (v) {
                      setState(() => _teacherFilterId = v);
                      _loadMonth();
                    },
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _dailyView() {
    final lectures = _scopedLectures
        .where((l) => l['day_of_week'] == _selectedDate.weekday)
        .toList();
    return ListView(
      children: [
        AppTheme.card(
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(DateFormat('EEEE, d MMMM yyyy').format(_selectedDate)),
            subtitle: Text('${lectures.length} lectures'),
            trailing: OutlinedButton(
              onPressed: () async {
                final first = DateTime.now().subtract(
                  const Duration(days: 180),
                );
                final last = DateTime.now().add(const Duration(days: 180));
                final picked = await showDatePicker(
                  context: context,
                  initialDate: clampPickerDate(_selectedDate, first, last),
                  firstDate: first,
                  lastDate: last,
                );
                if (picked != null) {
                  setState(() => _selectedDate = picked);
                }
              },
              child: const Text('Pick date'),
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (lectures.isEmpty)
          AppTheme.card(
            child: const Text(
              'No lectures on this day for the current filters.',
              style: TextStyle(color: AppTheme.textSecondary),
            ),
          ),
        for (final lecture in lectures) _lectureCard(lecture),
      ],
    );
  }

  Widget _weeklyView() {
    final lectures = _scopedLectures;
    return ListView(
      children: [
        for (var day = 1; day <= 7; day++) ...[
          Text(
            TimetableService.weekdayName(day),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          ...lectures
              .where((l) => l['day_of_week'] == day)
              .map((l) => _lectureCard(l)),
          if (lectures.where((l) => l['day_of_week'] == day).isEmpty)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: Text(
                'No lectures.',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }

  Widget _monthlyView() {
    final monthLabel = DateFormat('MMMM yyyy').format(_selectedMonth);
    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final entry in _monthEntries) {
      grouped.putIfAbsent(entry['date'] as String, () => []).add(entry);
    }
    final dates = grouped.keys.toList()..sort();
    return ListView(
      children: [
        AppTheme.card(
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.chevron_left),
                onPressed: () {
                  setState(() {
                    _selectedMonth = DateTime(
                      _selectedMonth.year,
                      _selectedMonth.month - 1,
                    );
                  });
                  _loadMonth();
                },
              ),
              Expanded(
                child: Center(
                  child: Text(
                    monthLabel,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.chevron_right),
                onPressed: () {
                  setState(() {
                    _selectedMonth = DateTime(
                      _selectedMonth.year,
                      _selectedMonth.month + 1,
                    );
                  });
                  _loadMonth();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (dates.isEmpty)
          AppTheme.card(
            child: const Text(
              'No lectures in this month for the current filters.',
              style: TextStyle(color: AppTheme.textSecondary),
            ),
          ),
        for (final date in dates) ...[
          Text(
            DateFormat('EEEE, d MMM yyyy').format(DateTime.parse(date)),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          for (final lecture in grouped[date]!) _lectureCard(lecture),
          const SizedBox(height: 8),
        ],
      ],
    );
  }

  Widget _lectureCard(Map<String, dynamic> lecture) {
    final sessionType = lecture['session_type'] as String? ?? 'lecture';
    final dateSuffix = lecture['date'] != null ? ' • ${lecture['date']}' : '';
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
                    _subjectLabel(lecture['subject_id'] as String),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                AppTheme.statusChip(
                  SessionType.label(sessionType),
                  sessionType == SessionType.lecture
                      ? AppTheme.success
                      : AppTheme.warning,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${TimetableService.weekdayName(lecture['day_of_week'] as int)} '
              '${lecture['start_time']}–${lecture['end_time']}$dateSuffix',
              style: const TextStyle(color: AppTheme.textSecondary),
            ),
            Text(
              'Teacher: ${_teacherName(lecture['teacher_id'] as String)}',
              style: const TextStyle(color: AppTheme.textSecondary),
            ),
            Text(
              '${_divisionLabel(lecture['division_id'] as String)} • '
              'Room ${_classroomName(lecture['classroom_id'] as String?)}',
              style: const TextStyle(color: AppTheme.textSecondary),
            ),
            if (_canManage) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  OutlinedButton(
                    onPressed: () => _openLectureForm(existing: lecture),
                    child: const Text('Edit / Reschedule'),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: () => _cancelLecture(lecture),
                    child: const Text(
                      'Cancel',
                      style: TextStyle(color: AppTheme.error),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
