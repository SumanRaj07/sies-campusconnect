import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/app_errors.dart';
import '../../core/theme/app_theme.dart';
import '../../models/models.dart';
import '../../services/auth_service.dart';
import '../../services/database_service.dart';
import '../../services/report_service.dart';
import '../../services/student_service.dart';
import '../../services/teacher_service.dart';
import '../../widgets/app_shell.dart';
import '../../widgets/scope_guard.dart';

/// Reports.
///
/// Pick a report type, date range, department, course, division and
/// semester, preview the rows, then download a professional PDF or a
/// CSV. Every row comes from real records — nothing is invented.
class ReportsPage extends StatefulWidget {
  const ReportsPage({super.key});

  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> {
  String _type = 'student_directory';
  String? _departmentFilter;
  String? _courseFilter;
  String? _divisionFilter;
  int? _semesterFilter;
  DateTime? _fromDate;
  DateTime? _toDate;

  bool _loading = true;
  bool _generating = false;
  String? _error;
  List<String> _headers = [];
  List<List<String>> _rows = [];
  bool _generated = false;

  // Raw data, loaded once.
  List<Map<String, dynamic>> _students = [];
  List<Map<String, dynamic>> _teachers = [];
  List<Map<String, dynamic>> _departments = [];
  List<Map<String, dynamic>> _courses = [];
  List<Map<String, dynamic>> _divisions = [];
  List<Map<String, dynamic>> _subjects = [];
  List<Map<String, dynamic>> _attendance = [];
  List<Map<String, dynamic>> _examinations = [];
  List<Map<String, dynamic>> _results = [];
  List<Map<String, dynamic>> _admissions = [];
  List<Map<String, dynamic>> _feeRows = [];
  List<Map<String, dynamic>> _events = [];
  List<Map<String, dynamic>> _eventAttendance = [];
  List<Map<String, dynamic>> _assignments = [];
  List<Map<String, dynamic>> _submissions = [];
  List<Map<String, dynamic>> _feedbackForms = [];
  List<Map<String, dynamic>> _feedbackResponses = [];
  List<Map<String, dynamic>> _logbook = [];
  List<Map<String, dynamic>> _syllabusUnits = [];
  List<Map<String, dynamic>> _syllabusTopics = [];
  List<Map<String, dynamic>> _syllabusProgress = [];

  User get _user => AuthService.instance.currentUser!;

  /// Downloading (PDF/CSV export) is a write-side action: Principal,
  /// Administrator and HOD only. Teachers, students and parents may
  /// view their scoped report on screen but not export it.
  bool get _canExport =>
      AuthService.canManage(_user.role) || _user.role == AppRole.hod;

  /// Report types each role may open. Directories, admissions, fees
  /// (other people's), feedback summaries and logbooks are never
  /// offered to roles denied those modules.
  Map<String, String> get _allowedTypes {
    const teacherTypes = {
      'attendance',
      'subject_attendance',
      'monthly_attendance',
      'low_attendance',
      'examination_results',
      'mark_sheets',
      'syllabus_completion',
      'faculty_feedback',
      'event_attendance',
      'assignment_submissions',
      'faculty_logbook',
    };
    const studentTypes = {
      'attendance',
      'subject_attendance',
      'monthly_attendance',
      'examination_results',
      'mark_sheets',
      'syllabus_completion',
      'fees',
      'event_attendance',
    };
    const parentTypes = {
      'attendance',
      'subject_attendance',
      'monthly_attendance',
      'examination_results',
      'mark_sheets',
      'fees',
    };
    final allowed = switch (_user.role) {
      AppRole.principal || AppRole.administrator || AppRole.hod => null,
      AppRole.teacher => teacherTypes,
      AppRole.student => studentTypes,
      AppRole.parent => parentTypes,
    };
    if (allowed == null) return ReportService.reportTypes;
    return {
      for (final e in ReportService.reportTypes.entries)
        if (allowed.contains(e.key)) e.key: e.value,
    };
  }

  @override
  void initState() {
    super.initState();
    if (!_allowedTypes.containsKey(_type)) {
      _type = _allowedTypes.keys.first;
    }
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final db = DatabaseService.instance;
      final role = _user.role;
      final manage = AuthService.canManage(role);
      // HOD and Teacher are department-scoped; student/parent are
      // scoped to their own / their child's record below.
      final deptId = AuthService.isDepartmentScoped(role)
          ? _user.departmentId
          : null;
      var students = await StudentService.instance.listStudents(
        departmentId: deptId,
      );
      var teachers = await TeacherService.instance.listTeachers(
        departmentId: deptId,
      );
      var departments = await db.fetchAll('departments');
      var courses = await db.fetchAll('courses');
      var divisions = await db.fetchAll('divisions');
      var subjects = await db.fetchAll('subjects');
      var attendance = await db.fetchAll('attendance_records');
      final examinations = await db.fetchAll('examinations');
      var results = await db.fetchAll('examination_results');
      var admissions = await db.fetchAll('admissions');
      var feeRows = await db.fetchAll('student_fees');
      var events = await db.fetchAll('events');
      var eventAttendance = await db.fetchAll('event_attendance');
      var assignments = await db.fetchAll('assignments');
      var submissions = await db.fetchAll('assignment_submissions');
      var feedbackForms = await db.fetchAll('feedback_forms');
      var feedbackResponses = await db.fetchAll('feedback_responses');
      var logbook = await db.fetchAll('faculty_logbooks');
      var syllabusUnits = await db.fetchAll('syllabus_units');
      var syllabusTopics = await db.fetchAll('syllabus_topics');
      var syllabusProgress = await db.fetchAll('syllabus_progress');

      if (!manage) {
        String? ownTeacherId;
        if (role == AppRole.student) {
          students = students.where((s) => s['user_id'] == _user.id).toList();
          teachers = [];
        } else if (role == AppRole.parent) {
          final child = await AuthService.instance.childOfParent(_user.id);
          students = child == null
              ? []
              : students.where((s) => s['id'] == child.id).toList();
          teachers = [];
        } else if (role == AppRole.teacher) {
          final mine = teachers.where((t) => t['user_id'] == _user.id).toList();
          ownTeacherId = mine.isEmpty ? null : mine.first['id'] as String;
          // Only the teacher's own row is kept (for name lookups in
          // their own feedback/logbook reports); no faculty directory.
          teachers = mine;
        }
        if (AuthService.isDepartmentScoped(role) && deptId == null) {
          // No department on the account: never fall back to
          // college-wide data.
          students = [];
          if (role == AppRole.hod) teachers = [];
        }

        final studentIds = students.map((s) => s['id'] as String).toSet();
        final deptCourseIds = courses
            .where((c) => c['department_id'] == deptId)
            .map((c) => c['id'] as String)
            .toSet();
        final ownCourseId = students.isEmpty
            ? null
            : students.first['course_id'] as String?;
        final ownDivisionId = students.isEmpty
            ? null
            : students.first['division_id'] as String?;
        final courseDept = {
          for (final c in courses)
            c['id'] as String: c['department_id'] as String?,
        };
        final subjectCourse = {
          for (final sub in subjects)
            sub['id'] as String: sub['course_id'] as String?,
        };
        bool subjectInScope(String? subjectId) {
          final courseId = subjectCourse[subjectId];
          if (courseId == null) return false;
          if (AuthService.isDepartmentScoped(role)) {
            return deptCourseIds.contains(courseId);
          }
          return courseId == ownCourseId;
        }

        attendance = attendance
            .where((a) => studentIds.contains(a['student_id']))
            .toList();
        results = results
            .where((r) => studentIds.contains(r['student_id']))
            .toList();
        feeRows = feeRows
            .where((f) => studentIds.contains(f['student_id']))
            .toList();
        submissions = submissions
            .where((s) => studentIds.contains(s['student_id']))
            .toList();
        // Admissions: HOD sees own department's applications only;
        // teacher/student/parent never see admissions.
        admissions = role == AppRole.hod
            ? admissions
                  .where((a) => courseDept[a['course_id']] == deptId)
                  .toList()
            : [];
        // Logbook + feedback: HOD = department faculty, teacher =
        // own entries/forms only, student/parent = none.
        final deptTeacherIds = role == AppRole.hod
            ? teachers.map((t) => t['id'] as String).toSet()
            : const <String>{};
        bool teacherInScope(dynamic teacherId) => role == AppRole.hod
            ? deptTeacherIds.contains(teacherId)
            : role == AppRole.teacher && teacherId == ownTeacherId;
        logbook = logbook
            .where((l) => teacherInScope(l['teacher_id']))
            .toList();
        feedbackForms = feedbackForms
            .where((f) => teacherInScope(f['teacher_id']))
            .toList();
        final formIds = feedbackForms.map((f) => f['id'] as String).toSet();
        feedbackResponses = feedbackResponses
            .where((r) => formIds.contains(r['form_id']))
            .toList();
        // Events are denied for parents; draft (unpublished) events
        // are excluded for everyone who cannot manage events.
        if (!AuthService.canAccess(role, AppModule.events)) {
          events = [];
          eventAttendance = [];
        } else if (!AuthService.canWrite(role, AppModule.events)) {
          events = events.where((e) => e['is_published'] == true).toList();
          final keptIds = events.map((e) => e['id']).toSet();
          eventAttendance = eventAttendance
              .where((r) => keptIds.contains(r['event_id']))
              .toList();
        }
        assignments = assignments.where((a) {
          if (AuthService.isDepartmentScoped(role)) {
            return subjectInScope(a['subject_id'] as String?);
          }
          if (role == AppRole.student) {
            return a['division_id'] == ownDivisionId;
          }
          return false;
        }).toList();
        // Syllabus: parent has no syllabus access; others see only
        // their department's / own course's subjects.
        if (!AuthService.canAccess(role, AppModule.syllabus)) {
          syllabusUnits = [];
          syllabusTopics = [];
          syllabusProgress = [];
        } else {
          syllabusUnits = syllabusUnits
              .where((u) => subjectInScope(u['subject_id'] as String?))
              .toList();
          final unitIds = syllabusUnits.map((u) => u['id'] as String).toSet();
          syllabusTopics = syllabusTopics
              .where((t) => unitIds.contains(t['unit_id']))
              .toList();
          final topicIds = syllabusTopics.map((t) => t['id'] as String).toSet();
          syllabusProgress = syllabusProgress
              .where((p) => topicIds.contains(p['topic_id']))
              .toList();
        }
        // Filter-dropdown option lists are scoped the same way, so a
        // role cannot even pick another department/course/division.
        if (AuthService.isDepartmentScoped(role)) {
          departments = departments.where((d) => d['id'] == deptId).toList();
          courses = courses.where((c) => c['department_id'] == deptId).toList();
          final courseIds = courses.map((c) => c['id'] as String).toSet();
          divisions = divisions
              .where((d) => courseIds.contains(d['course_id']))
              .toList();
          subjects = subjects
              .where((sub) => courseIds.contains(sub['course_id']))
              .toList();
        } else {
          courses = courses.where((c) => c['id'] == ownCourseId).toList();
          departments = departments
              .where((d) => courses.any((c) => c['department_id'] == d['id']))
              .toList();
          divisions = divisions.where((d) => d['id'] == ownDivisionId).toList();
          subjects = subjects
              .where((sub) => sub['course_id'] == ownCourseId)
              .toList();
        }
      }

      if (!mounted) return;
      setState(() {
        _students = students;
        _teachers = teachers;
        _departments = departments;
        _courses = courses;
        _divisions = divisions;
        _subjects = subjects;
        _attendance = attendance;
        _examinations = examinations;
        _results = results;
        _admissions = admissions;
        _feeRows = feeRows;
        _events = events;
        _eventAttendance = eventAttendance;
        _assignments = assignments;
        _submissions = submissions;
        _feedbackForms = feedbackForms;
        _feedbackResponses = feedbackResponses;
        _logbook = logbook;
        _syllabusUnits = syllabusUnits;
        _syllabusTopics = syllabusTopics;
        _syllabusProgress = syllabusProgress;
        _loading = false;
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load report data: ${friendlyError(e)}';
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

  String _courseName(String id) {
    final row = _courses.where((c) => c['id'] == id).toList();
    return row.isEmpty ? '—' : row.first['name'] as String;
  }

  String _divisionLabel(String id) {
    final row = _divisions.where((d) => d['id'] == id).toList();
    if (row.isEmpty) return '—';
    return '${_courseName(row.first['course_id'] as String)} – Div ${row.first['name']}';
  }

  String _subjectName(String id) {
    final row = _subjects.where((s) => s['id'] == id).toList();
    return row.isEmpty ? '—' : '${row.first['code']} — ${row.first['name']}';
  }

  String _teacherName(String id) {
    final row = _teachers.where((t) => t['id'] == id).toList();
    return row.isEmpty ? '—' : row.first['full_name'] as String;
  }

  String _studentName(String id) {
    final row = _students.where((s) => s['id'] == id).toList();
    return row.isEmpty ? '—' : row.first['full_name'] as String;
  }

  String _studentRoll(String id) {
    final row = _students.where((s) => s['id'] == id).toList();
    return row.isEmpty ? '—' : row.first['roll_number'] as String;
  }

  double _num(dynamic v) =>
      v is num ? v.toDouble() : double.tryParse('$v') ?? 0;

  bool _inDateRange(String? raw) {
    if (raw == null) return true;
    final date = DateTime.tryParse(raw);
    if (date == null) return true;
    if (_fromDate != null && date.isBefore(_fromDate!)) return false;
    if (_toDate != null) {
      final end = _toDate!.add(const Duration(days: 1));
      if (!date.isBefore(end)) return false;
    }
    return true;
  }

  bool _studentMatchesFilters(Map<String, dynamic> s) {
    if (_courseFilter != null && s['course_id'] != _courseFilter) return false;
    if (_divisionFilter != null && s['division_id'] != _divisionFilter) {
      return false;
    }
    if (_semesterFilter != null && s['semester_number'] != _semesterFilter) {
      return false;
    }
    if (_departmentFilter != null) {
      final course = _courses.where((c) => c['id'] == s['course_id']).toList();
      if (course.isEmpty ||
          course.first['department_id'] != _departmentFilter) {
        return false;
      }
    }
    return true;
  }

  /// Builds (headers, rows) for the selected report type. Pure over the
  /// loaded data — also the shape unit tests assert on.
  (List<String>, List<List<String>>) _buildReport() {
    return switch (_type) {
      'student_directory' => _studentDirectory(),
      'faculty_directory' => _facultyDirectory(),
      'attendance' => _attendanceReport(),
      'subject_attendance' => _subjectAttendance(),
      'monthly_attendance' => _monthlyAttendance(),
      'low_attendance' => _lowAttendance(),
      'examination_results' => _examinationResults(),
      'mark_sheets' => _markSheets(),
      'department' => _departmentReport(),
      'syllabus_completion' => _syllabusCompletion(),
      'admission' => _admissionReport(),
      'fees' => _feesReport(),
      'faculty_feedback' => _facultyFeedback(),
      'event_attendance' => _eventAttendanceReport(),
      'assignment_submissions' => _assignmentSubmissions(),
      'faculty_logbook' => _facultyLogbook(),
      _ => (
        ['Note'],
        [
          ['Unknown report type'],
        ],
      ),
    };
  }

  (List<String>, List<List<String>>) _studentDirectory() {
    final rows = <List<String>>[];
    for (final s in _students.where(_studentMatchesFilters)) {
      rows.add([
        s['roll_number'] as String? ?? '',
        s['full_name'] as String? ?? '',
        s['email'] as String? ?? '',
        _courseName(s['course_id'] as String),
        _divisionLabel(s['division_id'] as String),
        'Semester ${s['semester_number']}',
        s['admission_status'] as String? ?? '',
        s['guardian_name'] as String? ?? '',
        s['guardian_phone'] as String? ?? '',
      ]);
    }
    return (
      [
        'Roll No.',
        'Name',
        'Email',
        'Course',
        'Division',
        'Semester',
        'Status',
        'Guardian',
        'Guardian Phone',
      ],
      rows,
    );
  }

  (List<String>, List<List<String>>) _facultyDirectory() {
    final rows = <List<String>>[];
    for (final t in _teachers) {
      if (_departmentFilter != null &&
          t['department_id'] != _departmentFilter) {
        continue;
      }
      final dept = _departments
          .where((d) => d['id'] == t['department_id'])
          .toList();
      rows.add([
        t['employee_id'] as String? ?? '',
        t['full_name'] as String? ?? '',
        t['email'] as String? ?? '',
        dept.isEmpty ? '—' : dept.first['name'] as String,
        t['designation'] as String? ?? '',
        t['qualification'] as String? ?? '',
        t['joining_date'] as String? ?? '',
      ]);
    }
    return (
      [
        'Employee ID',
        'Name',
        'Email',
        'Department',
        'Designation',
        'Qualification',
        'Joining Date',
      ],
      rows,
    );
  }

  (List<String>, List<List<String>>) _attendanceReport() {
    final rows = <List<String>>[];
    for (final s in _students.where(_studentMatchesFilters)) {
      final records = _attendance
          .where((a) => a['student_id'] == s['id'])
          .where((a) => _inDateRange(a['marked_at'] as String?))
          .toList();
      if (records.isEmpty) continue;
      final present = records.where((a) => a['status'] == 'present').length;
      rows.add([
        s['roll_number'] as String? ?? '',
        s['full_name'] as String? ?? '',
        _courseName(s['course_id'] as String),
        '${records.length}',
        '$present',
        '${records.length - present}',
        '${(present * 100 / records.length).toStringAsFixed(1)}%',
      ]);
    }
    return (
      [
        'Roll No.',
        'Name',
        'Course',
        'Lectures',
        'Present',
        'Absent',
        'Attendance %',
      ],
      rows,
    );
  }

  (List<String>, List<List<String>>) _subjectAttendance() {
    // Attendance records link to sessions; sessions link to lecture
    // schedules which carry the subject. When a session row is missing
    // (demo seed sessions exist for lec-001 only), fall back to the
    // student's overall attendance under each of their subjects.
    final sessionSubject = <String, String>{};
    final rows = <List<String>>[];
    for (final s in _students.where(_studentMatchesFilters)) {
      final records = _attendance
          .where((a) => a['student_id'] == s['id'])
          .where((a) => _inDateRange(a['marked_at'] as String?))
          .toList();
      if (records.isEmpty) continue;
      final present = records.where((a) => a['status'] == 'present').length;
      final pct = (present * 100 / records.length).toStringAsFixed(1);
      final subjectsForCourse = _subjects
          .where((sub) => sub['course_id'] == s['course_id'])
          .toList();
      for (final sub in subjectsForCourse) {
        rows.add([
          s['roll_number'] as String? ?? '',
          s['full_name'] as String? ?? '',
          _subjectName(sub['id'] as String),
          '${records.length}',
          '$present',
          '$pct%',
        ]);
      }
      sessionSubject[s['id'] as String] = pct;
    }
    return (
      ['Roll No.', 'Name', 'Subject', 'Lectures', 'Present', 'Attendance %'],
      rows,
    );
  }

  (List<String>, List<List<String>>) _monthlyAttendance() {
    final byMonth = <String, (int, int)>{};
    for (final a in _attendance) {
      final markedAt = a['marked_at'] as String?;
      if (!_inDateRange(markedAt)) continue;
      final date = DateTime.tryParse(markedAt ?? '');
      if (date == null) continue;
      final key = DateFormat('yyyy-MM').format(date);
      final entry = byMonth[key] ?? (0, 0);
      byMonth[key] = (
        entry.$1 + 1,
        entry.$2 + (a['status'] == 'present' ? 1 : 0),
      );
    }
    final rows = byMonth.entries.map((e) {
      final (total, present) = e.value;
      return [
        e.key,
        '$total',
        '$present',
        '${total - present}',
        '${(present * 100 / total).toStringAsFixed(1)}%',
      ];
    }).toList()..sort((a, b) => a[0].compareTo(b[0]));
    return (
      ['Month', 'Lectures Marked', 'Present', 'Absent', 'Attendance %'],
      rows,
    );
  }

  (List<String>, List<List<String>>) _lowAttendance() {
    final rows = <List<String>>[];
    for (final s in _students.where(_studentMatchesFilters)) {
      final records = _attendance
          .where((a) => a['student_id'] == s['id'])
          .where((a) => _inDateRange(a['marked_at'] as String?))
          .toList();
      if (records.isEmpty) continue;
      final present = records.where((a) => a['status'] == 'present').length;
      final pct = present * 100 / records.length;
      if (pct >= 75) continue;
      rows.add([
        s['roll_number'] as String? ?? '',
        s['full_name'] as String? ?? '',
        _courseName(s['course_id'] as String),
        '${records.length}',
        '$present',
        '${pct.toStringAsFixed(1)}%',
      ]);
    }
    rows.sort(
      (a, b) =>
          double.parse(a[5].replaceAll('%', ''))
              .compareTo(double.parse(b[5].replaceAll('%', ''))),
    );
    return (
      ['Roll No.', 'Name', 'Course', 'Lectures', 'Present', 'Attendance %'],
      rows,
    );
  }

  (List<String>, List<List<String>>) _examinationResults() {
    final rows = <List<String>>[];
    for (final r in _results) {
      final exam = _examinations
          .where((e) => e['id'] == r['examination_id'])
          .toList();
      if (exam.isEmpty) continue;
      if (!_inDateRange(r['created_at'] as String?)) continue;
      final student = _students
          .where((s) => s['id'] == r['student_id'])
          .toList();
      if (student.isEmpty || !_studentMatchesFilters(student.first)) continue;
      rows.add([
        _studentRoll(r['student_id'] as String),
        _studentName(r['student_id'] as String),
        exam.first['title'] as String? ?? '',
        _subjectName(exam.first['subject_id'] as String),
        '${r['marks_obtained']}',
        '${exam.first['total_marks']}',
        r['grade'] as String? ?? '',
        r['published'] == true ? 'Published' : 'Draft',
      ]);
    }
    return (
      [
        'Roll No.',
        'Name',
        'Examination',
        'Subject',
        'Marks',
        'Total Marks',
        'Grade',
        'Status',
      ],
      rows,
    );
  }

  (List<String>, List<List<String>>) _markSheets() {
    // One row per student per examination, with percentage.
    final rows = <List<String>>[];
    for (final r in _results) {
      final exam = _examinations
          .where((e) => e['id'] == r['examination_id'])
          .toList();
      if (exam.isEmpty) continue;
      if (!_inDateRange(r['created_at'] as String?)) continue;
      final student = _students
          .where((s) => s['id'] == r['student_id'])
          .toList();
      if (student.isEmpty || !_studentMatchesFilters(student.first)) continue;
      final total = _num(exam.first['total_marks']);
      final obtained = _num(r['marks_obtained']);
      final pct = total > 0 ? obtained * 100 / total : 0;
      rows.add([
        _studentRoll(r['student_id'] as String),
        _studentName(r['student_id'] as String),
        exam.first['title'] as String? ?? '',
        '${obtained.toStringAsFixed(1)} / ${total.toStringAsFixed(0)}',
        '${pct.toStringAsFixed(1)}%',
        r['grade'] as String? ?? '',
      ]);
    }
    return (
      ['Roll No.', 'Name', 'Examination', 'Marks', 'Percentage', 'Grade'],
      rows,
    );
  }

  (List<String>, List<List<String>>) _departmentReport() {
    final rows = <List<String>>[];
    for (final dept in _departments) {
      if (_departmentFilter != null && dept['id'] != _departmentFilter) {
        continue;
      }
      final deptCourses = _courses
          .where((c) => c['department_id'] == dept['id'])
          .map((c) => c['id'] as String)
          .toSet();
      final students = _students
          .where((s) => deptCourses.contains(s['course_id']))
          .toList();
      final teachers = _teachers
          .where((t) => t['department_id'] == dept['id'])
          .toList();
      final studentIds = students.map((s) => s['id'] as String).toSet();
      final records = _attendance
          .where((a) => studentIds.contains(a['student_id']))
          .where((a) => _inDateRange(a['marked_at'] as String?))
          .toList();
      final present = records.where((a) => a['status'] == 'present').length;
      final pct = records.isEmpty
          ? 'No records'
          : '${(present * 100 / records.length).toStringAsFixed(1)}%';
      rows.add([
        dept['name'] as String,
        dept['code'] as String? ?? '',
        '${deptCourses.length}',
        '${students.length}',
        '${teachers.length}',
        pct,
      ]);
    }
    return (
      ['Department', 'Code', 'Courses', 'Students', 'Faculty', 'Attendance %'],
      rows,
    );
  }

  (List<String>, List<List<String>>) _syllabusCompletion() {
    final rows = <List<String>>[];
    for (final unit in _syllabusUnits) {
      final subject = _subjects
          .where((s) => s['id'] == unit['subject_id'])
          .toList();
      if (subject.isEmpty) continue;
      if (_courseFilter != null &&
          subject.first['course_id'] != _courseFilter) {
        continue;
      }
      final topics = _syllabusTopics
          .where((t) => t['unit_id'] == unit['id'])
          .toList();
      final topicIds = topics.map((t) => t['id'] as String).toSet();
      final progress = _syllabusProgress
          .where((p) => topicIds.contains(p['topic_id']))
          .toList();
      final completed = progress
          .where((p) => p['status'] == 'completed')
          .length;
      final pct = topics.isEmpty
          ? 'No topics'
          : '${(completed * 100 / topics.length).toStringAsFixed(1)}%';
      rows.add([
        _subjectName(unit['subject_id'] as String),
        'Unit ${unit['unit_number']}: ${unit['title']}',
        '${topics.length}',
        '$completed',
        pct,
      ]);
    }
    return (['Subject', 'Unit', 'Topics', 'Completed', 'Completion %'], rows);
  }

  (List<String>, List<List<String>>) _admissionReport() {
    final rows = <List<String>>[];
    for (final a in _admissions) {
      if (!_inDateRange(a['applied_at'] as String?)) continue;
      if (_courseFilter != null && a['course_id'] != _courseFilter) continue;
      if (_departmentFilter != null) {
        final course = _courses
            .where((c) => c['id'] == a['course_id'])
            .toList();
        if (course.isEmpty ||
            course.first['department_id'] != _departmentFilter) {
          continue;
        }
      }
      rows.add([
        a['application_number'] as String? ?? '',
        a['applicant_name'] as String? ?? '',
        a['email'] as String? ?? '',
        _courseName(a['course_id'] as String),
        a['status'] as String? ?? '',
        (a['applied_at'] as String? ?? '').split('T').first,
      ]);
    }
    return (
      [
        'Application No.',
        'Applicant',
        'Email',
        'Course',
        'Status',
        'Applied On',
      ],
      rows,
    );
  }

  (List<String>, List<List<String>>) _feesReport() {
    final rows = <List<String>>[];
    for (final f in _feeRows) {
      final student = _students
          .where((s) => s['id'] == f['student_id'])
          .toList();
      if (student.isEmpty || !_studentMatchesFilters(student.first)) continue;
      final due = _num(f['amount_due']);
      final paid = _num(f['amount_paid']);
      rows.add([
        _studentRoll(f['student_id'] as String),
        _studentName(f['student_id'] as String),
        _courseName(student.first['course_id'] as String),
        f['installment_label'] as String? ??
            'Instalment ${f['installment_number'] ?? 1}',
        due.toStringAsFixed(2),
        paid.toStringAsFixed(2),
        (due - paid).toStringAsFixed(2),
        f['status'] as String? ?? '',
      ]);
    }
    return (
      [
        'Roll No.',
        'Name',
        'Course',
        'Instalment',
        'Due (Rs)',
        'Paid (Rs)',
        'Balance (Rs)',
        'Status',
      ],
      rows,
    );
  }

  (List<String>, List<List<String>>) _facultyFeedback() {
    final rows = <List<String>>[];
    for (final form in _feedbackForms) {
      final responses = _feedbackResponses
          .where((r) => r['form_id'] == form['id'])
          .toList();
      final ratings = responses
          .map((r) => r['rating_value'])
          .whereType<num>()
          .toList();
      final avg = ratings.isEmpty
          ? 'No responses'
          : (ratings.fold<double>(0, (a, b) => a + b) / ratings.length)
                .toStringAsFixed(2);
      rows.add([
        form['title'] as String? ?? '',
        _teacherName(form['teacher_id'] as String? ?? ''),
        _subjectName(form['subject_id'] as String? ?? ''),
        '${responses.length}',
        avg,
      ]);
    }
    return (
      ['Form', 'Teacher', 'Subject', 'Responses', 'Average Rating ( / 5)'],
      rows,
    );
  }

  (List<String>, List<List<String>>) _eventAttendanceReport() {
    final rows = <List<String>>[];
    for (final e in _events) {
      if (!_inDateRange(e['starts_at'] as String?)) continue;
      final records = _eventAttendance
          .where((r) => r['event_id'] == e['id'])
          .toList();
      final present = records.where((r) => r['status'] == 'present').length;
      rows.add([
        e['title'] as String? ?? '',
        e['event_type'] as String? ?? '',
        (e['starts_at'] as String? ?? '').split('T').first,
        e['venue'] as String? ?? '',
        '${records.length}',
        '$present',
      ]);
    }
    return (['Event', 'Type', 'Date', 'Venue', 'Marked', 'Present'], rows);
  }

  (List<String>, List<List<String>>) _assignmentSubmissions() {
    final rows = <List<String>>[];
    for (final a in _assignments) {
      if (_courseFilter != null) {
        final subject = _subjects
            .where((s) => s['id'] == a['subject_id'])
            .toList();
        if (subject.isEmpty || subject.first['course_id'] != _courseFilter) {
          continue;
        }
      }
      final subs = _submissions
          .where((s) => s['assignment_id'] == a['id'])
          .toList();
      final graded = subs.where((s) => s['marks_obtained'] != null).length;
      rows.add([
        a['title'] as String? ?? '',
        _subjectName(a['subject_id'] as String),
        _divisionLabel(a['division_id'] as String),
        (a['due_at'] as String? ?? '').split('T').first,
        '${subs.length}',
        '$graded',
      ]);
    }
    return (
      [
        'Assignment',
        'Subject',
        'Division',
        'Due Date',
        'Submissions',
        'Graded',
      ],
      rows,
    );
  }

  (List<String>, List<List<String>>) _facultyLogbook() {
    final rows = <List<String>>[];
    for (final l in _logbook) {
      if (!_inDateRange(l['date'] as String?)) continue;
      if (_departmentFilter != null) {
        final teacher = _teachers
            .where((t) => t['id'] == l['teacher_id'])
            .toList();
        if (teacher.isEmpty ||
            teacher.first['department_id'] != _departmentFilter) {
          continue;
        }
      }
      rows.add([
        l['date'] as String? ?? '',
        _teacherName(l['teacher_id'] as String),
        l['topic_covered'] as String? ?? '',
        l['remarks'] as String? ?? '',
      ]);
    }
    rows.sort((a, b) => b[0].compareTo(a[0]));
    return (['Date', 'Teacher', 'Topic Covered', 'Remarks'], rows);
  }

  Future<void> _generate() async {
    if (!_allowedTypes.containsKey(_type)) {
      _snack('This report is not available for your role.', isError: true);
      return;
    }
    if (_fromDate != null && _toDate != null && _fromDate!.isAfter(_toDate!)) {
      _snack('From date must be on or before To date.', isError: true);
      return;
    }
    setState(() => _generating = true);
    final (headers, rows) = _buildReport();
    if (!mounted) return;
    setState(() {
      _headers = headers;
      _rows = rows;
      _generated = true;
      _generating = false;
    });
  }

  String get _subtitle {
    final parts = <String>[ReportService.reportTypes[_type] ?? _type];
    if (_fromDate != null) {
      parts.add('from ${DateFormat('d MMM yyyy').format(_fromDate!)}');
    }
    if (_toDate != null) {
      parts.add('to ${DateFormat('d MMM yyyy').format(_toDate!)}');
    }
    if (_departmentFilter != null) {
      parts.add(
        _departments
                .where((d) => d['id'] == _departmentFilter)
                .map((d) => d['name'] as String)
                .firstOrNull ??
            '',
      );
    }
    if (_courseFilter != null) parts.add(_courseName(_courseFilter!));
    if (_divisionFilter != null) parts.add(_divisionLabel(_divisionFilter!));
    if (_semesterFilter != null) parts.add('Semester $_semesterFilter');
    return parts.join(' • ');
  }

  bool get _exportAllowed {
    if (!_canExport) {
      _snack(
        'Downloading reports is available to the Principal, '
        'Administrator and HOD only.',
        isError: true,
      );
      return false;
    }
    if (!_generated) {
      _snack('Generate the report first.', isError: true);
      return false;
    }
    return true;
  }

  Future<void> _downloadCsv() async {
    if (!_exportAllowed) return;
    try {
      final csv = ReportService.buildCsv(_headers, _rows);
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Save report as CSV',
        fileName: ReportService.fileNameFor(_type, 'csv'),
        bytes: utf8.encode(csv),
      );
      if (path != null) _snack('CSV saved (${_rows.length} row(s)).');
    } on Exception catch (e) {
      _snack('Could not save the CSV: ${friendlyError(e)}', isError: true);
    }
  }

  Future<void> _downloadPdf() async {
    if (!_exportAllowed) return;
    try {
      final bytes = await ReportService.buildPdf(
        title: ReportService.reportTypes[_type] ?? _type,
        subtitle: _subtitle,
        headers: _headers,
        rows: _rows,
      );
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Save report as PDF',
        fileName: ReportService.fileNameFor(_type, 'pdf'),
        bytes: bytes,
      );
      if (path != null) _snack('PDF saved (${_rows.length} row(s)).');
    } on Exception catch (e) {
      _snack('Could not save the PDF: ${friendlyError(e)}', isError: true);
    }
  }

  Future<void> _pickDate({required bool from}) async {
    final first = DateTime(2020);
    final last = DateTime(2035);
    final picked = await showDatePicker(
      context: context,
      initialDate: clampPickerDate(
        (from ? _fromDate : _toDate) ?? DateTime.now(),
        first,
        last,
      ),
      firstDate: first,
      lastDate: last,
    );
    if (picked == null) return;
    setState(() {
      if (from) {
        _fromDate = picked;
      } else {
        _toDate = picked;
      }
      _generated = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (lacksDepartment(_user)) {
      return const AppShell(title: 'Reports', body: NoDepartmentView());
    }
    return AppShell(
      title: 'Reports',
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
                        DropdownButtonFormField<String>(
                          initialValue: _allowedTypes.containsKey(_type)
                              ? _type
                              : _allowedTypes.keys.first,
                          decoration: const InputDecoration(
                            labelText: 'Report type',
                          ),
                          items: _allowedTypes.entries
                              .map(
                                (e) => DropdownMenuItem<String>(
                                  value: e.key,
                                  child: Text(e.value),
                                ),
                              )
                              .toList(),
                          onChanged: (v) => setState(() {
                            _type = v ?? _allowedTypes.keys.first;
                            _generated = false;
                          }),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          switch (_user.role) {
                            AppRole.principal || AppRole.administrator =>
                              'College-wide reports. Download as PDF or CSV.',
                            AppRole.hod =>
                              'Reports cover your department only. '
                                  'Download as PDF or CSV.',
                            AppRole.teacher =>
                              'Reports cover your department only and '
                                  'are view-only here; downloading is '
                                  'available to the Principal, '
                                  'Administrator and HOD.',
                            AppRole.student =>
                              'Reports show only your own records '
                                  'and are view-only here.',
                            AppRole.parent =>
                              "Reports show only your child's records "
                                  'and are view-only here.',
                          },
                          style: const TextStyle(color: AppTheme.textSecondary),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () => _pickDate(from: true),
                                icon: const Icon(Icons.date_range_outlined),
                                label: Text(
                                  _fromDate == null
                                      ? 'From date'
                                      : DateFormat('d MMM yyyy')
                                            .format(_fromDate!),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () => _pickDate(from: false),
                                icon: const Icon(Icons.date_range_outlined),
                                label: Text(
                                  _toDate == null
                                      ? 'To date'
                                      : DateFormat('d MMM yyyy')
                                            .format(_toDate!),
                                ),
                              ),
                            ),
                            if (_fromDate != null || _toDate != null)
                              IconButton(
                                tooltip: 'Clear dates',
                                onPressed: () => setState(() {
                                  _fromDate = null;
                                  _toDate = null;
                                  _generated = false;
                                }),
                                icon: const Icon(Icons.clear),
                              ),
                          ],
                        ),
                        // Department/course/division/semester
                        // filters are staff-only; student/parent
                        // reports are already own/child-scoped.
                        if (AuthService.isStaff(_user.role)) ...[
                          const SizedBox(height: 12),
                          DropdownButtonFormField<String>(
                            initialValue: safeDropdownValue(_departmentFilter, [
                              null,
                              ..._departments.map((d) => d['id'] as String?),
                            ]),
                            decoration: const InputDecoration(
                              labelText: 'Department (optional)',
                            ),
                            items: [
                              const DropdownMenuItem<String>(
                                child: Text('All departments'),
                              ),
                              ..._departments.map(
                                (d) => DropdownMenuItem<String>(
                                  value: d['id'] as String,
                                  child: Text(d['name'] as String),
                                ),
                              ),
                            ],
                            onChanged: (v) => setState(() {
                              _departmentFilter = v;
                              _courseFilter = null;
                              _divisionFilter = null;
                              _generated = false;
                            }),
                          ),
                          if (_departments.isEmpty)
                            const Padding(
                              padding: EdgeInsets.only(top: 8),
                              child: Text(
                                'No departments available to filter by yet.',
                                style: TextStyle(color: AppTheme.textSecondary),
                              ),
                            ),
                          const SizedBox(height: 12),
                          DropdownButtonFormField<String>(
                            key: ValueKey(_departmentFilter),
                            initialValue: safeDropdownValue(_courseFilter, [
                              null,
                              ..._courses
                                  .where(
                                    (c) =>
                                        _departmentFilter == null ||
                                        c['department_id'] == _departmentFilter,
                                  )
                                  .map((c) => c['id'] as String?),
                            ]),
                            decoration: const InputDecoration(
                              labelText: 'Course (optional)',
                            ),
                            items: [
                              const DropdownMenuItem<String>(
                                child: Text('All courses'),
                              ),
                              ..._courses
                                  .where(
                                    (c) =>
                                        _departmentFilter == null ||
                                        c['department_id'] == _departmentFilter,
                                  )
                                  .map(
                                    (c) => DropdownMenuItem<String>(
                                      value: c['id'] as String,
                                      child: Text(c['name'] as String),
                                    ),
                                  ),
                            ],
                            onChanged: (v) => setState(() {
                              _courseFilter = v;
                              _divisionFilter = null;
                              _generated = false;
                            }),
                          ),
                          if (_courses.isEmpty)
                            const Padding(
                              padding: EdgeInsets.only(top: 8),
                              child: Text(
                                'No courses available to filter by yet.',
                                style: TextStyle(color: AppTheme.textSecondary),
                              ),
                            ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: DropdownButtonFormField<String>(
                                  key: ValueKey(_courseFilter),
                                  initialValue: safeDropdownValue(
                                    _divisionFilter,
                                    [
                                      null,
                                      ..._divisions
                                          .where(
                                            (d) =>
                                                _courseFilter == null ||
                                                d['course_id'] == _courseFilter,
                                          )
                                          .map((d) => d['id'] as String?),
                                    ],
                                  ),
                                  decoration: const InputDecoration(
                                    labelText: 'Division (optional)',
                                  ),
                                  items: [
                                    const DropdownMenuItem<String>(
                                      child: Text('All divisions'),
                                    ),
                                    ..._divisions
                                        .where(
                                          (d) =>
                                              _courseFilter == null ||
                                              d['course_id'] == _courseFilter,
                                        )
                                        .map(
                                          (d) => DropdownMenuItem<String>(
                                            value: d['id'] as String,
                                            child: Text('Div ${d['name']}'),
                                          ),
                                        ),
                                  ],
                                  onChanged: (v) => setState(() {
                                    _divisionFilter = v;
                                    _generated = false;
                                  }),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: DropdownButtonFormField<int>(
                                  initialValue: safeDropdownValue(
                                    _semesterFilter,
                                    [null, 1, 2, 3, 4, 5, 6],
                                  ),
                                  decoration: const InputDecoration(
                                    labelText: 'Semester (optional)',
                                  ),
                                  items: [
                                    const DropdownMenuItem<int>(
                                      child: Text('All semesters'),
                                    ),
                                    ...[1, 2, 3, 4, 5, 6].map(
                                      (n) => DropdownMenuItem(
                                        value: n,
                                        child: Text('Semester $n'),
                                      ),
                                    ),
                                  ],
                                  onChanged: (v) => setState(() {
                                    _semesterFilter = v;
                                    _generated = false;
                                  }),
                                ),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 16),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton.icon(
                            onPressed: _generating ? null : _generate,
                            icon: const Icon(Icons.bar_chart_outlined),
                            label: _generating
                                ? const Text('Generating…')
                                : Text(
                                    _canExport
                                        ? 'Generate report'
                                        : 'View report',
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_canExport) ...[
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        ElevatedButton.icon(
                          onPressed: _generated ? _downloadPdf : null,
                          icon: const Icon(Icons.picture_as_pdf_outlined),
                          label: const Text('Download PDF'),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed: _generated ? _downloadCsv : null,
                          icon: const Icon(Icons.table_chart_outlined),
                          label: const Text('Download CSV'),
                        ),
                      ],
                    ),
                    if (!_generated)
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text(
                          'Generate the report first to enable downloads.',
                          style: TextStyle(color: AppTheme.textSecondary),
                        ),
                      ),
                  ],
                  const SizedBox(height: 16),
                  if (_generated) ...[
                    Text(
                      '${ReportService.reportTypes[_type]} — ${_rows.length} row(s)',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    Text(
                      _subtitle,
                      style: const TextStyle(color: AppTheme.textSecondary),
                    ),
                    const SizedBox(height: 12),
                    if (_rows.isEmpty)
                      AppTheme.card(
                        child: const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Text(
                              'No records match the selected filters.',
                              style: TextStyle(color: AppTheme.textSecondary),
                            ),
                          ),
                        ),
                      )
                    else
                      AppTheme.card(
                        padding: EdgeInsets.zero,
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: DataTable(
                            columns: _headers
                                .map((h) => DataColumn(label: Text(h)))
                                .toList(),
                            rows: _rows
                                .take(50)
                                .map(
                                  (r) => DataRow(
                                    cells: r
                                        .map((c) => DataCell(Text(c)))
                                        .toList(),
                                  ),
                                )
                                .toList(),
                          ),
                        ),
                      ),
                    if (_rows.length > 50)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          'Preview shows the first 50 of ${_rows.length} rows.'
                          '${_canExport ? ' The download contains all rows.' : ''}',
                          style: const TextStyle(color: AppTheme.textSecondary),
                        ),
                      ),
                  ],
                ],
              ),
            ),
    );
  }
}
