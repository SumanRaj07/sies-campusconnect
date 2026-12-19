import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/app_errors.dart';
import '../../core/theme/app_theme.dart';
import '../../models/models.dart';
import '../../providers/providers.dart';
import '../../services/attendance_service.dart';
import '../../services/auth_service.dart';
import '../../widgets/app_shell.dart';
import '../../widgets/scope_guard.dart';

/// Attendance module.
///
/// Teacher flow: pick department / course / semester / division /
/// subject / lecture, mark Present / Absent / Late / On Leave, submit.
/// A submitted session is locked; a second submission for the same
/// lecture + date is rejected. Students and parents see only their own
/// (or their child's) records. HODs are department-scoped, teachers see
/// only their assigned lectures, and the Principal can correct any
/// entry (old value, new value, reason and editor go to the audit log).
class AttendancePage extends ConsumerStatefulWidget {
  const AttendancePage({super.key});

  @override
  ConsumerState<AttendancePage> createState() => _AttendancePageState();
}

class _AttendancePageState extends ConsumerState<AttendancePage> {
  bool _loading = true;
  String? _error;
  String _view = 'mark';

  List<Map<String, dynamic>> _departments = [];
  List<Map<String, dynamic>> _courses = [];
  List<Map<String, dynamic>> _semesters = [];
  List<Map<String, dynamic>> _divisions = [];
  List<Map<String, dynamic>> _subjects = [];
  List<Map<String, dynamic>> _lectures = [];
  List<Map<String, dynamic>> _students = [];
  List<Map<String, dynamic>> _users = [];

  Map<String, dynamic>? _myTeacher;
  Map<String, dynamic>? _myStudent;

  String? _deptId;
  String? _courseId;
  int? _semesterNumber;
  String? _divisionId;
  String? _subjectId;
  String? _lectureId;
  DateTime _date = DateTime.now();
  Map<String, String> _marks = {};

  Map<String, double> _divisionPct = {};
  List<Map<String, dynamic>> _lowStudents = [];
  List<Map<String, dynamic>> _sessions = [];
  List<Map<String, dynamic>> _corrections = [];

  double _myPct = 0;
  Map<String, double> _mySubjectPct = {};
  List<Map<String, dynamic>> _myRecords = [];
  String _search = '';

  User? get _user => ref.watch(currentUserProvider);
  AttendanceService get _service => AttendanceService.instance;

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
        db.fetchAll('departments', orderBy: 'name'),
        db.fetchAll('courses', orderBy: 'name'),
        db.fetchAll('semesters', orderBy: 'number'),
        db.fetchAll('divisions', orderBy: 'name'),
        db.fetchAll('subjects', orderBy: 'code'),
        db.fetchAll('lecture_schedules', orderBy: 'start_time'),
        db.fetchAll('students', orderBy: 'roll_number'),
        db.fetchAll('teachers'),
        db.fetchAll('users'),
      ]);
      final user = AuthService.instance.currentUser;
      Map<String, dynamic>? myTeacher;
      Map<String, dynamic>? myStudent;
      if (user != null) {
        final teachers = results[7];
        myTeacher = teachers.where((t) => t['user_id'] == user.id).firstOrNull;
        if (user.role == AppRole.student) {
          myStudent = results[6]
              .where((s) => s['user_id'] == user.id)
              .firstOrNull;
        } else if (user.role == AppRole.parent) {
          final child = await AuthService.instance.childOfParent(user.id);
          if (child != null) {
            myStudent = results[6]
                .where((s) => s['id'] == child.id)
                .firstOrNull;
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _departments = results[0];
        _courses = results[1];
        _semesters = results[2];
        _divisions = results[3];
        _subjects = results[4];
        _lectures = results[5];
        _students = results[6];
        _users = results[8];
        _myTeacher = myTeacher;
        _myStudent = myStudent;
        if (_user?.role == AppRole.student || _user?.role == AppRole.parent) {
          _view = 'mine';
        }
        // Default scoping for department-scoped roles.
        if (_user?.role == AppRole.hod || _user?.role == AppRole.teacher) {
          _deptId = _user?.departmentId;
        }
        _loading = false;
      });
      await _refreshViewData();
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load attendance data. ${friendlyError(e)}';
      });
    }
  }

  Future<void> _refreshViewData() async {
    if (_view == 'overview') {
      await _loadOverview();
    } else if (_view == 'history') {
      await _loadHistory();
    } else if (_view == 'corrections') {
      await _loadCorrections();
    } else if (_view == 'mine') {
      await _loadMine();
    }
  }

  void _setView(String view) {
    // Students/parents only ever get their own view + corrections;
    // staff views (mark/overview/history) are never reachable for them.
    if (!_isStaff && view != 'mine' && view != 'corrections') return;
    if (_isStaff && view == 'mine') return;
    setState(() => _view = view);
    _refreshViewData();
  }

  // ------------------------------------------------------------------
  // Lookups
  // ------------------------------------------------------------------

  String _userName(String? userId) {
    if (userId == null) return '—';
    final row = _users.where((u) => u['id'] == userId).firstOrNull;
    return row?['full_name'] as String? ?? '—';
  }

  String _studentName(String studentId) {
    final row = _students.where((s) => s['id'] == studentId).firstOrNull;
    if (row == null) return 'Unknown student';
    return _userName(row['user_id'] as String?);
  }

  String _subjectLabel(String subjectId) {
    final row = _subjects.where((s) => s['id'] == subjectId).firstOrNull;
    if (row == null) return 'Unknown subject';
    return '${row['code']} — ${row['name']}';
  }

  String _divisionLabel(String divisionId) {
    final row = _divisions.where((d) => d['id'] == divisionId).firstOrNull;
    if (row == null) return 'Unknown division';
    final course = _courses
        .where((c) => c['id'] == row['course_id'])
        .firstOrNull;
    return '${course?['code'] ?? ''} Div ${row['name']}';
  }

  String _lectureLabel(Map<String, dynamic> lecture) {
    final day = TimetableWeekday.name(lecture['day_of_week'] as int? ?? 1);
    final subject = _subjectLabel(lecture['subject_id'] as String? ?? '');
    return '$subject • $day ${lecture['start_time']}–${lecture['end_time']}';
  }

  bool get _isStaff {
    final role = _user?.role;
    return role != null && AuthService.isStaff(role);
  }

  /// May mark/submit attendance (principal, administrator, HOD, teacher).
  bool get _canMark {
    final role = _user?.role;
    return role != null && AuthService.canWrite(role, AppModule.attendance);
  }

  /// May approve/reject correction requests. Teachers mark attendance
  /// but do not review corrections; HOD and above do.
  bool get _canReviewCorrections {
    final role = _user?.role;
    return role != null && (AuthService.canManage(role) || role == AppRole.hod);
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

  /// Lectures the current user may mark attendance for.
  List<Map<String, dynamic>> get _scopedLectures {
    var rows = _lectures.where((l) => l['status'] != 'cancelled').toList();
    final role = _user?.role;
    if (role == AppRole.teacher) {
      // No linked teacher record -> no lectures to mark, never all.
      if (_myTeacher == null) return [];
      rows = rows.where((l) => l['teacher_id'] == _myTeacher!['id']).toList();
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
    if (_subjectId != null) {
      rows = rows.where((l) => l['subject_id'] == _subjectId).toList();
    }
    // Only lectures that actually occur on the selected date.
    rows = rows.where((l) => l['day_of_week'] == _date.weekday).toList();
    return rows;
  }

  List<Map<String, dynamic>> get _markStudents {
    if (_divisionId == null) return [];
    final rows = _students
        .where((s) => s['division_id'] == _divisionId)
        .toList();
    if (_search.isEmpty) return rows;
    final q = _search.toLowerCase();
    return rows.where((s) {
      final name = _studentName(s['id'] as String).toLowerCase();
      final roll = (s['roll_number'] as String? ?? '').toLowerCase();
      return name.contains(q) || roll.contains(q);
    }).toList();
  }

  // ------------------------------------------------------------------
  // View data loaders
  // ------------------------------------------------------------------

  Future<void> _loadOverview() async {
    if (_divisionId == null) return;
    try {
      final pct = await _service.percentagesForDivision(_divisionId!);
      final low = await _service.lowAttendanceStudents(divisionId: _divisionId);
      if (!mounted) return;
      setState(() {
        _divisionPct = pct;
        _lowStudents = low;
      });
    } on Exception catch (e) {
      _showMessage(
        'Could not load overview. ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  Future<void> _loadHistory() async {
    try {
      var sessions = await _service.allSessions();
      final role = _user?.role;
      if (role == AppRole.teacher && _myTeacher == null) {
        sessions = [];
      } else if (role == AppRole.hod && _user?.departmentId == null) {
        sessions = [];
      } else if ((role == AppRole.student || role == AppRole.parent) &&
          _myStudent == null) {
        // No linked student -> nothing, never every session.
        sessions = [];
      } else if (role == AppRole.teacher && _myTeacher != null) {
        final myLectureIds = _lectures
            .where((l) => l['teacher_id'] == _myTeacher!['id'])
            .map((l) => l['id'] as String)
            .toSet();
        sessions = sessions
            .where((s) => myLectureIds.contains(s['lecture_schedule_id']))
            .toList();
      } else if (role == AppRole.hod && _user?.departmentId != null) {
        final deptCourseIds = _courses
            .where((c) => c['department_id'] == _user!.departmentId)
            .map((c) => c['id'] as String)
            .toSet();
        final deptDivisionIds = _divisions
            .where((d) => deptCourseIds.contains(d['course_id']))
            .map((d) => d['id'] as String)
            .toSet();
        final deptLectureIds = _lectures
            .where((l) => deptDivisionIds.contains(l['division_id']))
            .map((l) => l['id'] as String)
            .toSet();
        sessions = sessions
            .where((s) => deptLectureIds.contains(s['lecture_schedule_id']))
            .toList();
      } else if ((role == AppRole.student || role == AppRole.parent) &&
          _myStudent != null) {
        final myRecords = await _service.recordsForStudent(
          _myStudent!['id'] as String,
        );
        final mySessionIds = myRecords
            .map((r) => r['session_id'] as String)
            .toSet();
        sessions = sessions
            .where((s) => mySessionIds.contains(s['id']))
            .toList();
      }
      if (_divisionId != null) {
        final divisionLectureIds = _lectures
            .where((l) => l['division_id'] == _divisionId)
            .map((l) => l['id'] as String)
            .toSet();
        sessions = sessions
            .where((s) => divisionLectureIds.contains(s['lecture_schedule_id']))
            .toList();
      }
      if (!mounted) return;
      setState(() => _sessions = sessions);
    } on Exception catch (e) {
      _showMessage(
        'Could not load history. ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  Future<void> _loadCorrections() async {
    try {
      final role = _user?.role;
      var rows = await _service.corrections(
        requestedBy:
            (role == AppRole.student ||
                role == AppRole.parent ||
                role == AppRole.teacher)
            ? _user?.id
            : null,
      );
      if (role == AppRole.hod) {
        // HOD reviews only their own department's corrections.
        if (_user?.departmentId == null) {
          rows = [];
        } else {
          final db = ref.read(databaseServiceProvider);
          final records = await db.fetchAll('attendance_records');
          final recordStudent = {
            for (final r in records)
              r['id'] as String: r['student_id'] as String?,
          };
          final deptCourseIds = _courses
              .where((c) => c['department_id'] == _user!.departmentId)
              .map((c) => c['id'])
              .toSet();
          final deptStudentIds = _students
              .where((st) => deptCourseIds.contains(st['course_id']))
              .map((st) => st['id'])
              .toSet();
          rows = rows
              .where(
                (c) => deptStudentIds.contains(
                  recordStudent[c['attendance_record_id']],
                ),
              )
              .toList();
        }
      }
      if (!mounted) return;
      setState(() => _corrections = rows);
    } on Exception catch (e) {
      _showMessage(
        'Could not load corrections. ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  Future<void> _loadMine() async {
    final student = _myStudent;
    if (student == null) return;
    await _loadHistory();
    try {
      final studentId = student['id'] as String;
      final pct = await _service.percentageForStudent(studentId);
      final records = await _service.recordsForStudent(studentId);
      final subjectPct = <String, double>{};
      final mySubjects = _subjects
          .where((s) => s['course_id'] == student['course_id'])
          .toList();
      for (final subject in mySubjects) {
        subjectPct[subject['id'] as String] = await _service
            .percentageForStudent(
              studentId,
              subjectId: subject['id'] as String,
            );
      }
      if (!mounted) return;
      setState(() {
        _myPct = pct;
        _mySubjectPct = subjectPct;
        _myRecords = records;
      });
    } on Exception catch (e) {
      _showMessage(
        'Could not load your attendance. ${friendlyError(e)}',
        isError: true,
      );
    }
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

  Future<void> _submitAttendance() async {
    final user = _user;
    if (user == null) return;
    if (!_canMark) {
      _showMessage(
        'You do not have permission to mark attendance.',
        isError: true,
      );
      return;
    }
    if (_lectureId == null || _divisionId == null) {
      _showMessage(
        'Select a division and lecture before submitting.',
        isError: true,
      );
      return;
    }
    if (_marks.isEmpty) {
      _showMessage('No students to mark for this lecture.', isError: true);
      return;
    }
    final present = _marks.values
        .where((s) => s == AttendanceStatus.present)
        .length;
    final absent = _marks.values
        .where((s) => s == AttendanceStatus.absent)
        .length;
    final ok = await _confirm(
      'Submit attendance',
      'Submit attendance for ${DateFormat('EEE, d MMM yyyy').format(_date)}?\n'
          '$present present, $absent absent, ${_marks.length - present - absent} '
          'other. Once submitted, the session is locked.',
    );
    if (!ok) return;
    try {
      await _service.submitAttendance(
        markedBy: user,
        lectureScheduleId: _lectureId!,
        date: _date,
        marks: Map<String, String>.from(_marks),
      );
      _showMessage('Attendance submitted and locked.');
      await _load();
    } on StateError catch (e) {
      _showMessage(friendlyError(e), isError: true);
    } on Exception catch (e) {
      _showMessage(
        'Could not submit attendance. ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  Future<void> _exportCsv() async {
    if (!_isStaff) {
      _showMessage(
        'You do not have permission to export attendance.',
        isError: true,
      );
      return;
    }
    try {
      final rows = <Map<String, dynamic>>[];
      for (final session in _sessions) {
        final lecture = _lectures
            .where((l) => l['id'] == session['lecture_schedule_id'])
            .firstOrNull;
        final records = await _service.recordsForSession(
          session['id'] as String,
        );
        for (final record in records) {
          final student = _students
              .where((s) => s['id'] == record['student_id'])
              .firstOrNull;
          rows.add({
            'date': session['date'],
            'student_name': _studentName(record['student_id'] as String),
            'roll_number': student?['roll_number'] ?? '',
            'subject': lecture == null
                ? ''
                : _subjectLabel(lecture['subject_id'] as String),
            'status': record['status'],
            'marked_by': _userName(record['marked_by'] as String?),
            'marked_at': record['marked_at'],
          });
        }
      }
      if (rows.isEmpty) {
        _showMessage('Nothing to export yet.');
        return;
      }
      final csv = AttendanceService.toCsv(rows);
      final dir = await getApplicationDocumentsDirectory();
      final stamp = DateFormat('yyyyMMdd').format(DateTime.now());
      final file = File('${dir.path}/attendance_$stamp.csv');
      await file.writeAsString(csv);
      _showMessage('CSV saved to ${file.path}');
    } on Exception catch (e) {
      _showMessage('Could not export CSV. ${friendlyError(e)}', isError: true);
    }
  }

  Future<void> _requestCorrection(Map<String, dynamic> record) async {
    final user = _user;
    if (user == null) return;
    if (!_canMark) {
      _showMessage(
        'You do not have permission to request a correction.',
        isError: true,
      );
      return;
    }
    String requested = AttendanceStatus.present;
    final reasonController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final submitted = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Request correction'),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Current status: '
                  '${AttendanceStatus.label(record['status'] as String? ?? '')}',
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: requested,
                  decoration: const InputDecoration(
                    labelText: 'Correct status',
                  ),
                  items: AttendanceStatus.all
                      .map(
                        (s) => DropdownMenuItem(
                          value: s,
                          child: Text(AttendanceStatus.label(s)),
                        ),
                      )
                      .toList(),
                  onChanged: (v) =>
                      setDialogState(() => requested = v ?? requested),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: reasonController,
                  decoration: const InputDecoration(
                    labelText: 'Reason (required)',
                  ),
                  maxLines: 3,
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? 'Enter a reason for the correction.'
                      : null,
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
              child: const Text('Submit request'),
            ),
          ],
        ),
      ),
    );
    if (submitted != true) return;
    try {
      await _service.requestCorrection(
        requestedBy: user,
        attendanceRecordId: record['id'] as String,
        requestedStatus: requested,
        reason: reasonController.text,
      );
      _showMessage('Correction request submitted.');
      await _loadMine();
      await _loadCorrections();
    } on StateError catch (e) {
      _showMessage(friendlyError(e), isError: true);
    } on Exception catch (e) {
      _showMessage(
        'Could not submit the request. ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  Future<void> _reviewCorrection(
    Map<String, dynamic> correction,
    bool approve,
  ) async {
    final user = _user;
    if (user == null) return;
    if (!_canReviewCorrections) {
      _showMessage(
        'Only the HOD, Principal or Administrator can review '
        'correction requests.',
        isError: true,
      );
      return;
    }
    final ok = await _confirm(
      approve ? 'Approve correction' : 'Reject correction',
      approve
          ? 'Change the record to '
                '${AttendanceStatus.label(correction['requested_status'] as String)}?'
          : 'Reject this correction request?',
    );
    if (!ok) return;
    try {
      await _service.reviewCorrection(
        reviewedBy: user,
        correctionId: correction['id'] as String,
        approve: approve,
      );
      _showMessage(approve ? 'Correction approved.' : 'Correction rejected.');
      await _loadCorrections();
    } on StateError catch (e) {
      _showMessage(friendlyError(e), isError: true);
    } on Exception catch (e) {
      _showMessage(
        'Could not review the correction. ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  Future<void> _principalCorrect(Map<String, dynamic> record) async {
    final user = _user;
    if (user == null) return;
    if (user.role != AppRole.principal) {
      _showMessage(
        'Only the Principal can directly correct an entry. '
        'Use a correction request instead.',
        isError: true,
      );
      return;
    }
    String newStatus = record['status'] as String? ?? 'present';
    final reasonController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final submitted = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Correct attendance entry'),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${_studentName(record['student_id'] as String)} — '
                  'currently ${AttendanceStatus.label(record['status'] as String? ?? '')}',
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: newStatus,
                  decoration: const InputDecoration(labelText: 'New status'),
                  items: AttendanceStatus.all
                      .map(
                        (s) => DropdownMenuItem(
                          value: s,
                          child: Text(AttendanceStatus.label(s)),
                        ),
                      )
                      .toList(),
                  onChanged: (v) =>
                      setDialogState(() => newStatus = v ?? newStatus),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: reasonController,
                  decoration: const InputDecoration(
                    labelText: 'Reason (required, kept in audit log)',
                  ),
                  maxLines: 3,
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? 'Enter a reason for the correction.'
                      : null,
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
              child: const Text('Save correction'),
            ),
          ],
        ),
      ),
    );
    if (submitted != true) return;
    try {
      await _service.principalCorrect(
        principal: user,
        recordId: record['id'] as String,
        newStatus: newStatus,
        reason: reasonController.text,
      );
      _showMessage('Entry corrected and logged.');
      await _loadHistory();
      await _loadMine();
    } on StateError catch (e) {
      _showMessage(friendlyError(e), isError: true);
    } on Exception catch (e) {
      _showMessage(
        'Could not correct the entry. ${friendlyError(e)}',
        isError: true,
      );
    }
  }

  Future<void> _pickDate() async {
    final first = DateTime.now().subtract(const Duration(days: 90));
    final last = DateTime.now().add(const Duration(days: 7));
    final picked = await showDatePicker(
      context: context,
      initialDate: clampPickerDate(_date, first, last),
      firstDate: first,
      lastDate: last,
    );
    if (picked == null) return;
    setState(() {
      _date = picked;
      _lectureId = null;
      _marks = {};
    });
  }

  // ------------------------------------------------------------------
  // Build
  // ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final user = _user;
    if (user == null) {
      return AppShell(
        title: 'Attendance',
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (!AuthService.canAccess(user.role, AppModule.attendance)) {
      return AppShell(title: 'Attendance', body: _deniedCard());
    }
    if (lacksDepartment(user)) {
      return const AppShell(title: 'Attendance', body: NoDepartmentView());
    }
    return AppShell(
      title: 'Attendance',
      actions: [
        if (_view == 'history' && _isStaff)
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
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? _errorCard()
          : Padding(
              padding: AppTheme.pagePadding,
              child: ListView(
                children: [
                  _viewChips(),
                  const SizedBox(height: 12),
                  if (_view == 'mark') ..._markView(),
                  if (_view == 'overview') ..._overviewView(),
                  if (_view == 'history') ..._historyView(),
                  if (_view == 'corrections') ..._correctionsView(),
                  if (_view == 'mine') ..._mineView(),
                ],
              ),
            ),
    );
  }

  Widget _deniedCard() {
    return Padding(
      padding: AppTheme.pagePadding,
      child: AppTheme.card(
        child: const Text('You do not have access to the Attendance module.'),
      ),
    );
  }

  Widget _errorCard() {
    return Padding(
      padding: AppTheme.pagePadding,
      child: AppTheme.card(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error ?? 'Something went wrong.'),
            const SizedBox(height: 12),
            ElevatedButton(onPressed: _load, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }

  Widget _viewChips() {
    final views = _isStaff
        ? const [
            ('mark', 'Mark'),
            ('overview', 'Overview'),
            ('history', 'History'),
            ('corrections', 'Corrections'),
          ]
        : const [('mine', 'My Attendance'), ('corrections', 'Corrections')];
    return Wrap(
      spacing: 8,
      children: [
        for (final (value, label) in views)
          ChoiceChip(
            label: Text(label),
            selected: _view == value,
            onSelected: (_) => _setView(value),
          ),
      ],
    );
  }

  List<Widget> _markView() {
    final role = _user?.role;
    final departments = (role == AppRole.hod || role == AppRole.teacher)
        ? _departments.where((d) => d['id'] == _user?.departmentId).toList()
        : _departments;
    // Fail-closed scoping: HOD sees only their department, a teacher
    // only the courses/divisions/subjects of their own lectures.
    final deptId = AuthService.isDepartmentScoped(role ?? AppRole.student)
        ? _user?.departmentId
        : _deptId;
    final myLectures = role == AppRole.teacher && _myTeacher != null
        ? _lectures.where((l) => l['teacher_id'] == _myTeacher!['id']).toList()
        : null;
    final myDivisionIds = myLectures?.map((l) => l['division_id']).toSet();
    final mySubjectIds = myLectures?.map((l) => l['subject_id']).toSet();
    var courses = _courses
        .where((c) => deptId == null || c['department_id'] == deptId)
        .toList();
    if (role == AppRole.teacher) {
      final myCourseIds = _divisions
          .where((d) => myDivisionIds?.contains(d['id']) ?? false)
          .map((d) => d['course_id'])
          .toSet();
      courses = courses.where((c) => myCourseIds.contains(c['id'])).toList();
    }
    var divisions = _divisions
        .where((d) => _courseId == null || d['course_id'] == _courseId)
        .where(
          (d) =>
              deptId == null ||
              _courses
                      .where((c) => c['id'] == d['course_id'])
                      .firstOrNull?['department_id'] ==
                  deptId,
        )
        .toList();
    if (role == AppRole.teacher) {
      divisions = divisions
          .where((d) => myDivisionIds?.contains(d['id']) ?? false)
          .toList();
    }
    var subjects = _subjects
        .where(
          (s) =>
              (_courseId == null || s['course_id'] == _courseId) &&
              (_semesterNumber == null ||
                  s['semester_number'] == _semesterNumber),
        )
        .where(
          (s) =>
              deptId == null ||
              _courses
                      .where((c) => c['id'] == s['course_id'])
                      .firstOrNull?['department_id'] ==
                  deptId,
        )
        .toList();
    if (role == AppRole.teacher) {
      subjects = subjects
          .where((s) => mySubjectIds?.contains(s['id']) ?? false)
          .toList();
    }
    // Dedupe semester numbers (one row per academic year would repeat
    // values and break the dropdown).
    final semesterNumbers = <int>{
      for (final sem in _semesters)
        if (sem['number'] is int) sem['number'] as int,
    }.toList()..sort();
    final lectures = _scopedLectures;
    final students = _markStudents;
    final selectedLecture = lectures
        .where((l) => l['id'] == _lectureId)
        .firstOrNull;
    final isLocked = selectedLecture == null
        ? false
        : _sessions.any(
            (s) =>
                s['lecture_schedule_id'] == _lectureId &&
                s['date'] == AttendanceService.dateKey(_date) &&
                s['status'] == 'completed',
          );
    return [
      AppTheme.card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Mark attendance',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 4),
            const Text(
              'Pick the date first, then work down: department, course, '
              'semester, division, subject and lecture. Only lectures '
              'scheduled on the chosen date are listed.',
              style: TextStyle(color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 12),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Date'),
              subtitle: Text(DateFormat('EEEE, d MMMM yyyy').format(_date)),
              trailing: OutlinedButton(
                onPressed: _pickDate,
                child: const Text('Change'),
              ),
            ),
            DropdownButtonFormField<String>(
              initialValue: departments.any((d) => d['id'] == _deptId)
                  ? _deptId
                  : null,
              decoration: const InputDecoration(
                labelText: 'Department',
                hintText: 'Select your department',
              ),
              items: departments
                  .map(
                    (d) => DropdownMenuItem(
                      value: d['id'] as String,
                      child: Text(d['name'] as String),
                    ),
                  )
                  .toList(),
              onChanged: (v) => setState(() {
                _deptId = v;
                _courseId = null;
                _divisionId = null;
                _subjectId = null;
                _lectureId = null;
                _marks = {};
              }),
            ),
            if (departments.isEmpty)
              _dropdownHint(
                'No departments found. A department must exist before '
                'attendance can be marked.',
              ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: courses.any((c) => c['id'] == _courseId)
                  ? _courseId
                  : null,
              decoration: const InputDecoration(
                labelText: 'Course',
                hintText: 'Select a course',
              ),
              items: courses
                  .map(
                    (c) => DropdownMenuItem(
                      value: c['id'] as String,
                      child: Text(c['name'] as String),
                    ),
                  )
                  .toList(),
              onChanged: (v) => setState(() {
                _courseId = v;
                _divisionId = null;
                _subjectId = null;
                _lectureId = null;
                _marks = {};
              }),
            ),
            if (courses.isEmpty)
              _dropdownHint('No courses found for the selected department.'),
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              initialValue: safeDropdownValue(_semesterNumber, semesterNumbers),
              decoration: const InputDecoration(
                labelText: 'Semester',
                hintText: 'Select a semester',
              ),
              items: semesterNumbers
                  .map(
                    (n) =>
                        DropdownMenuItem(value: n, child: Text('Semester $n')),
                  )
                  .toList(),
              onChanged: (v) => setState(() {
                _semesterNumber = v;
                _subjectId = null;
                _lectureId = null;
                _marks = {};
              }),
            ),
            if (semesterNumbers.isEmpty) _dropdownHint('No semesters found.'),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: divisions.any((d) => d['id'] == _divisionId)
                  ? _divisionId
                  : null,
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
              onChanged: (v) => setState(() {
                _divisionId = v;
                _lectureId = null;
                _marks = {};
              }),
            ),
            if (divisions.isEmpty)
              _dropdownHint('No divisions found for the selected course.'),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: subjects.any((sub) => sub['id'] == _subjectId)
                  ? _subjectId
                  : null,
              decoration: const InputDecoration(
                labelText: 'Subject',
                hintText: 'Select a subject',
              ),
              items: subjects
                  .map(
                    (s) => DropdownMenuItem(
                      value: s['id'] as String,
                      child: Text(_subjectLabel(s['id'] as String)),
                    ),
                  )
                  .toList(),
              onChanged: (v) => setState(() {
                _subjectId = v;
                _lectureId = null;
                _marks = {};
              }),
            ),
            if (subjects.isEmpty)
              _dropdownHint(
                'No subjects found for the selected course and semester.',
              ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: lectures.any((l) => l['id'] == _lectureId)
                  ? _lectureId
                  : null,
              decoration: const InputDecoration(
                labelText: 'Lecture (on the selected date)',
                hintText: 'Select a lecture for this date',
              ),
              items: lectures
                  .map(
                    (l) => DropdownMenuItem(
                      value: l['id'] as String,
                      child: Text(_lectureLabel(l)),
                    ),
                  )
                  .toList(),
              onChanged: (v) {
                setState(() {
                  _lectureId = v;
                  _marks = {
                    for (final s in _markStudents)
                      s['id'] as String: AttendanceStatus.present,
                  };
                });
                _loadHistory();
              },
            ),
            if (lectures.isEmpty)
              _dropdownHint(
                'No lectures scheduled for '
                '${DateFormat('EEEE').format(_date)} in your scope'
                '${_divisionId != null ? ' for the selected division' : ''}'
                '${_subjectId != null ? ' and subject' : ''}. '
                'Lectures only appear on their scheduled weekday — '
                'change the date or clear the division/subject '
                'selection.',
              ),
          ],
        ),
      ),
      if (selectedLecture != null) ...[
        const SizedBox(height: 12),
        if (isLocked)
          AppTheme.card(
            child: Row(
              children: [
                const Icon(Icons.lock_outline, color: AppTheme.warning),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'This session was already submitted and is locked. '
                    'Use the History view to review it.',
                  ),
                ),
              ],
            ),
          )
        else
          AppTheme.card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${students.length} students • '
                  'P = Present, A = Absent, L = Late, Leave = On Leave',
                  style: const TextStyle(color: AppTheme.textSecondary),
                ),
                const SizedBox(height: 8),
                TextField(
                  decoration: const InputDecoration(
                    labelText: 'Search student',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (v) => setState(() => _search = v),
                ),
                const SizedBox(height: 8),
                if (students.isEmpty)
                  const Text(
                    'No students in this division.',
                    style: TextStyle(color: AppTheme.textSecondary),
                  ),
                for (final student in students) _studentMarkRow(student),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: students.isEmpty ? null : _submitAttendance,
                    child: const Text('Submit attendance'),
                  ),
                ),
              ],
            ),
          ),
      ],
    ];
  }

  Widget _studentMarkRow(Map<String, dynamic> student) {
    final id = student['id'] as String;
    final current = _marks[id] ?? AttendanceStatus.present;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _studentName(id),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  student['roll_number'] as String? ?? '',
                  style: const TextStyle(color: AppTheme.textSecondary),
                ),
              ],
            ),
          ),
          SegmentedButton<String>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 'present', label: Text('P')),
              ButtonSegment(value: 'absent', label: Text('A')),
              ButtonSegment(value: 'late', label: Text('L')),
              ButtonSegment(value: 'excused', label: Text('Leave')),
            ],
            selected: {current},
            onSelectionChanged: _canMark
                ? (selection) {
                    setState(() => _marks[id] = selection.first);
                  }
                : null,
          ),
        ],
      ),
    );
  }

  List<Widget> _overviewView() {
    final role = _user?.role;
    final deptId = role != null && AuthService.isDepartmentScoped(role)
        ? _user?.departmentId
        : _deptId;
    var divisions = _divisions
        .where(
          (d) =>
              deptId == null ||
              _courses
                      .where((c) => c['id'] == d['course_id'])
                      .firstOrNull?['department_id'] ==
                  deptId,
        )
        .toList();
    if (role == AppRole.teacher) {
      final myDivisionIds = _myTeacher == null
          ? const <dynamic>{}
          : _lectures
                .where((l) => l['teacher_id'] == _myTeacher!['id'])
                .map((l) => l['division_id'])
                .toSet();
      divisions = divisions
          .where((d) => myDivisionIds.contains(d['id']))
          .toList();
    }
    final students = _divisionId == null
        ? <Map<String, dynamic>>[]
        : _students.where((s) => s['division_id'] == _divisionId).toList();
    return [
      AppTheme.card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Attendance overview',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: divisions.any((d) => d['id'] == _divisionId)
                  ? _divisionId
                  : null,
              decoration: const InputDecoration(labelText: 'Division'),
              items: divisions
                  .map(
                    (d) => DropdownMenuItem(
                      value: d['id'] as String,
                      child: Text(_divisionLabel(d['id'] as String)),
                    ),
                  )
                  .toList(),
              onChanged: (v) {
                setState(() => _divisionId = v);
                _loadOverview();
              },
            ),
            if (divisions.isEmpty)
              _dropdownHint('No divisions found for your scope.'),
          ],
        ),
      ),
      if (_divisionId == null) ...[
        const SizedBox(height: 12),
        AppTheme.card(
          child: const Text(
            'Select a division to see its attendance overview.',
            style: TextStyle(color: AppTheme.textSecondary),
          ),
        ),
      ],
      if (_divisionId != null) ...[
        const SizedBox(height: 12),
        AppTheme.card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Low attendance (below 75%) — ${_lowStudents.length} students',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              if (_lowStudents.isEmpty)
                const Text(
                  'No student in this division is below 75%.',
                  style: TextStyle(color: AppTheme.textSecondary),
                ),
              for (final s in _lowStudents)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(_studentName(s['id'] as String)),
                  subtitle: Text(s['roll_number'] as String? ?? ''),
                  trailing: AppTheme.statusChip(
                    '${(s['attendance_pct'] as double).toStringAsFixed(1)}%',
                    AppTheme.error,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        AppTheme.card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'All students',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              if (students.isEmpty) const Text('No students in this division.'),
              for (final s in students)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(_studentName(s['id'] as String)),
                  subtitle: Text(s['roll_number'] as String? ?? ''),
                  trailing: AppTheme.statusChip(
                    '${(_divisionPct[s['id']] ?? 0).toStringAsFixed(1)}%',
                    (_divisionPct[s['id']] ?? 0) < 75
                        ? AppTheme.error
                        : AppTheme.success,
                  ),
                ),
            ],
          ),
        ),
      ],
    ];
  }

  List<Widget> _historyView() {
    return [
      if (_sessions.isEmpty)
        AppTheme.card(
          child: const Text(
            'No attendance sessions recorded yet for this scope.',
            style: TextStyle(color: AppTheme.textSecondary),
          ),
        ),
      for (final session in _sessions) _sessionCard(session),
    ];
  }

  Widget _sessionCard(Map<String, dynamic> session) {
    final lecture = _lectures
        .where((l) => l['id'] == session['lecture_schedule_id'])
        .firstOrNull;
    final title = lecture == null
        ? 'Unknown lecture'
        : _subjectLabel(lecture['subject_id'] as String);
    final subtitle =
        '${session['date']} • ${lecture == null ? '' : _divisionLabel(lecture['division_id'] as String)}';
    final locked = session['status'] == 'completed';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AppTheme.card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        subtitle,
                        style: const TextStyle(color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                ),
                AppTheme.statusChip(
                  locked ? 'Locked' : 'Scheduled',
                  locked ? AppTheme.success : AppTheme.warning,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton(
                onPressed: () => _showSessionRecords(session),
                child: const Text('View records'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showSessionRecords(Map<String, dynamic> session) async {
    List<Map<String, dynamic>> records;
    try {
      records = await _service.recordsForSession(session['id'] as String);
    } on Exception catch (e) {
      _showMessage(
        'Could not load session records. ${friendlyError(e)}',
        isError: true,
      );
      return;
    }
    if (!mounted) return;
    if (!_isStaff) {
      // Students/parents only ever see their own (or their child's)
      // record, even inside a session dialog.
      final myId = _myStudent?['id'];
      records = records.where((r) => r['student_id'] == myId).toList();
    }
    final canCorrect = _user?.role == AppRole.principal;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Records — ${session['date']}'),
        content: SizedBox(
          width: double.maxFinite,
          child: records.isEmpty
              ? const Text('No records in this session.')
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: records.length,
                  itemBuilder: (context, index) {
                    final record = records[index];
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(_studentName(record['student_id'] as String)),
                      subtitle: Text(
                        AttendanceStatus.label(
                          record['status'] as String? ?? '',
                        ),
                      ),
                      trailing: canCorrect
                          ? TextButton(
                              onPressed: () {
                                Navigator.of(context).pop();
                                _principalCorrect(record);
                              },
                              child: const Text('Correct'),
                            )
                          : null,
                    );
                  },
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  List<Widget> _correctionsView() {
    final canReview = _canReviewCorrections;
    final pending = _corrections
        .where((c) => c['status'] == 'pending')
        .toList();
    final decided = _corrections
        .where((c) => c['status'] != 'pending')
        .toList();
    return [
      if (_corrections.isEmpty)
        AppTheme.card(
          child: const Text(
            'No correction requests yet.',
            style: TextStyle(color: AppTheme.textSecondary),
          ),
        ),
      if (pending.isNotEmpty) ...[
        Text(
          'Pending requests',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        for (final c in pending) _correctionCard(c, canReview),
      ],
      if (decided.isNotEmpty) ...[
        const SizedBox(height: 12),
        Text('Reviewed', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        for (final c in decided) _correctionCard(c, false),
      ],
    ];
  }

  Widget _correctionCard(Map<String, dynamic> correction, bool canReview) {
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
                    'Requested: ${AttendanceStatus.label(correction['requested_status'] as String)}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                AppTheme.statusChip(
                  (correction['status'] as String? ?? 'pending').toUpperCase(),
                  correction['status'] == 'approved'
                      ? AppTheme.success
                      : correction['status'] == 'rejected'
                      ? AppTheme.error
                      : AppTheme.warning,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Requested by ${_userName(correction['requested_by'] as String?)}',
              style: const TextStyle(color: AppTheme.textSecondary),
            ),
            Text(
              'Reason: ${correction['reason'] ?? ''}',
              style: const TextStyle(color: AppTheme.textSecondary),
            ),
            if (canReview &&
                correction['status'] == 'pending' &&
                correction['requested_by'] != _user?.id) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  ElevatedButton(
                    onPressed: () => _reviewCorrection(correction, true),
                    child: const Text('Approve'),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: () => _reviewCorrection(correction, false),
                    child: const Text('Reject'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _mineView() {
    final student = _myStudent;
    if (student == null) {
      return [
        AppTheme.card(
          child: const Text(
            'No student record is linked to this account yet.',
            style: TextStyle(color: AppTheme.textSecondary),
          ),
        ),
      ];
    }
    final mySubjects = _subjects
        .where((s) => s['course_id'] == student['course_id'])
        .toList();
    return [
      AppTheme.card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _studentName(student['id'] as String),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Text(
              '${student['roll_number']} • ${_divisionLabel(student['division_id'] as String)}',
              style: const TextStyle(color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Text(
                  'Overall attendance: ${_myPct.toStringAsFixed(1)}%',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(width: 8),
                AppTheme.statusChip(
                  _myPct < 75 ? 'Below 75%' : 'Above 75%',
                  _myPct < 75 ? AppTheme.error : AppTheme.success,
                ),
              ],
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: _myPct / 100,
              backgroundColor: AppTheme.border,
              color: _myPct < 75 ? AppTheme.error : AppTheme.success,
            ),
            const SizedBox(height: 12),
            for (final subject in mySubjects)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Expanded(child: Text(subject['name'] as String)),
                    Text(
                      '${(_mySubjectPct[subject['id']] ?? 0).toStringAsFixed(1)}%',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      Text('Recent records', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      if (_myRecords.isEmpty)
        AppTheme.card(
          child: const Text(
            'No attendance records yet.',
            style: TextStyle(color: AppTheme.textSecondary),
          ),
        ),
      for (final record in _myRecords.take(30)) _myRecordCard(record),
    ];
  }

  Widget _myRecordCard(Map<String, dynamic> record) {
    final session = _sessions
        .where((s) => s['id'] == record['session_id'])
        .firstOrNull;
    final lecture = session == null
        ? null
        : _lectures
              .where((l) => l['id'] == session['lecture_schedule_id'])
              .firstOrNull;
    final subject = lecture == null
        ? 'Unknown subject'
        : _subjectLabel(lecture['subject_id'] as String);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: AppTheme.card(
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    subject,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    session?['date'] as String? ?? '',
                    style: const TextStyle(color: AppTheme.textSecondary),
                  ),
                ],
              ),
            ),
            AppTheme.statusChip(
              AttendanceStatus.label(record['status'] as String? ?? ''),
              (record['status'] as String?) == AttendanceStatus.present ||
                      (record['status'] as String?) == AttendanceStatus.late
                  ? AppTheme.success
                  : AppTheme.error,
            ),
            if (_canMark) ...[
              const SizedBox(width: 8),
              TextButton(
                onPressed: () => _requestCorrection(record),
                child: const Text('Correct'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Weekday names (DateTime.weekday, 1 = Monday).
class TimetableWeekday {
  static String name(int weekday) {
    const names = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    return names[(weekday - 1) % 7];
  }
}
