import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/theme/app_theme.dart';
import '../../models/models.dart';
import '../../services/auth_service.dart';
import '../../services/database_service.dart';
import '../../services/fee_service.dart';
import '../../services/notice_service.dart';
import '../../widgets/app_shell.dart';
import '../../widgets/scope_guard.dart';

/// Real role-based dashboard with per-role analytics.
///
/// Every number on this page is computed from real records in the
/// database / demo store — never hardcoded:
/// * totals, today's lectures, attendance % (as before)
/// * fee collection + outstanding (from `student_fees`)
/// * department-wise and subject-wise attendance (from
///   `attendance_records` joined to sessions and lecture schedules)
/// * syllabus completion % (from `syllabus_progress`)
/// * exam performance (from `examination_results`)
/// * active admissions, low-attendance students, recent activities
///   (from `audit_logs`), upcoming examinations, monthly trends
///
/// Scoping: Principal/Administrator see the whole college; HOD/Teacher
/// see only their department; Student sees only their own records;
/// Parent sees only their own child's records.
class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  late Future<_DashboardData> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  void _retry() => setState(() => _future = _load());

  Future<_DashboardData> _load() async {
    final db = DatabaseService.instance;
    final auth = AuthService.instance;
    final user = auth.currentUser!;
    final role = user.role;

    final students = await db.fetchAll('students');
    final teachers = await db.fetchAll('teachers');
    final departments = await db.fetchAll('departments');
    final courses = await db.fetchAll('courses');
    final schedules = await db.fetchAll('lecture_schedules');
    final attendance = await db.fetchAll('attendance_records');
    final subjects = await db.fetchAll('subjects');
    final sessions = await db.fetchAll('attendance_sessions');
    final feeRows = await db.fetchAll('student_fees');
    final admissions = await db.fetchAll('admissions');
    final syllabusProgress = await db.fetchAll('syllabus_progress');
    final examinations = await db.fetchAll('examinations');
    final results = await db.fetchAll('examination_results');
    final logbook = await db.fetchAll('faculty_logbooks');
    final assignments = await db.fetchAll('assignments');
    final submissions = await db.fetchAll('assignment_submissions');
    final auditLogs = role == AppRole.principal || role == AppRole.administrator
        ? await db.fetchAll(
            'audit_logs',
            orderBy: 'created_at',
            ascending: false,
            limit: 8,
          )
        : <Map<String, dynamic>>[];

    final courseDept = {
      for (final c in courses) c['id'] as String: c['department_id'] as String,
    };
    final subjectNames = {
      for (final s in subjects) s['id'] as String: s['name'] as String,
    };
    final deptNames = {
      for (final d in departments) d['id'] as String: d['name'] as String,
    };
    final todayWeekday = DateTime.now().weekday;
    final todayStr = DateFormat('yyyy-MM-dd').format(DateTime.now());

    var scopedStudents = students;
    var scopedTeachers = teachers;
    var scopedSchedules = schedules;
    var scopedAttendance = attendance;
    var scopedFeeRows = feeRows;
    var scopedSyllabus = syllabusProgress;
    var scopedResults = results;
    var scopedExams = examinations;

    String? ownStudentId;
    Student? ownStudent;
    String? ownTeacherId;
    if (role == AppRole.student) {
      final mine = students.where((s) => s['user_id'] == user.id).toList();
      ownStudentId = mine.isEmpty ? null : mine.first['id'] as String;
      if (mine.isNotEmpty) ownStudent = Student.fromJson(mine.first);
      scopedStudents = mine;
      // Students never see faculty-wide figures.
      scopedTeachers = [];
      if (ownStudentId == null) {
        // No linked student record: show nothing rather than falling
        // back to college-wide data.
        scopedSchedules = [];
        scopedAttendance = [];
        scopedFeeRows = [];
        scopedSyllabus = [];
        scopedResults = [];
        scopedExams = [];
      } else {
        final divisionId = mine.first['division_id'] as String;
        scopedSchedules = schedules
            .where((s) => s['division_id'] == divisionId)
            .toList();
        scopedAttendance = attendance
            .where((a) => a['student_id'] == ownStudentId)
            .toList();
        scopedFeeRows = feeRows
            .where((f) => f['student_id'] == ownStudentId)
            .toList();
        scopedSyllabus = syllabusProgress
            .where((p) => p['division_id'] == divisionId)
            .toList();
        scopedResults = results
            .where((r) => r['student_id'] == ownStudentId)
            .toList();
        scopedExams = examinations
            .where((e) => e['division_id'] == divisionId)
            .toList();
      }
    } else if (role == AppRole.parent) {
      final child = await auth.childOfParent(user.id);
      ownStudentId = child?.id;
      ownStudent = child;
      // Parents never see faculty-wide figures.
      scopedTeachers = [];
      if (child != null) {
        scopedStudents = [child.toJson()];
        scopedSchedules = schedules
            .where((s) => s['division_id'] == child.divisionId)
            .toList();
        scopedAttendance = attendance
            .where((a) => a['student_id'] == child.id)
            .toList();
        scopedFeeRows = feeRows
            .where((f) => f['student_id'] == child.id)
            .toList();
        scopedSyllabus = syllabusProgress
            .where((p) => p['division_id'] == child.divisionId)
            .toList();
        scopedResults = results
            .where((r) => r['student_id'] == child.id)
            .toList();
        scopedExams = examinations
            .where((e) => e['division_id'] == child.divisionId)
            .toList();
      } else {
        scopedStudents = [];
        scopedSchedules = [];
        scopedAttendance = [];
        scopedFeeRows = [];
        scopedSyllabus = [];
        scopedResults = [];
        scopedExams = [];
      }
    } else if (AuthService.isDepartmentScoped(role) &&
        user.departmentId != null) {
      final deptId = user.departmentId!;
      final deptCourseIds = courses
          .where((c) => c['department_id'] == deptId)
          .map((c) => c['id'] as String)
          .toSet();
      scopedStudents = students
          .where((s) => deptCourseIds.contains(s['course_id']))
          .toList();
      scopedTeachers = teachers
          .where((t) => t['department_id'] == deptId)
          .toList();
      final studentIds = scopedStudents.map((s) => s['id'] as String).toSet();
      scopedAttendance = attendance
          .where((a) => studentIds.contains(a['student_id']))
          .toList();
      scopedFeeRows = feeRows
          .where((f) => studentIds.contains(f['student_id']))
          .toList();
      scopedResults = results
          .where((r) => studentIds.contains(r['student_id']))
          .toList();
      if (role == AppRole.teacher) {
        final teacherRows = teachers
            .where((t) => t['user_id'] == user.id)
            .toList();
        if (teacherRows.isNotEmpty) {
          ownTeacherId = teacherRows.first['id'] as String;
          scopedSchedules = schedules
              .where((s) => s['teacher_id'] == ownTeacherId)
              .toList();
          scopedSyllabus = syllabusProgress
              .where((p) => p['teacher_id'] == ownTeacherId)
              .toList();
        } else {
          // No linked teacher record: no lectures/syllabus of others.
          scopedSchedules = [];
          scopedSyllabus = [];
        }
        final myDivisionIds = scopedSchedules
            .map((s) => s['division_id'] as String)
            .toSet();
        scopedExams = examinations
            .where((e) => myDivisionIds.contains(e['division_id']))
            .toList();
      } else {
        final deptDivisionIds = scopedStudents
            .map((s) => s['division_id'] as String)
            .toSet();
        scopedSchedules = schedules
            .where((s) => deptDivisionIds.contains(s['division_id']))
            .toList();
        scopedSyllabus = syllabusProgress
            .where((p) => deptDivisionIds.contains(p['division_id']))
            .toList();
        scopedExams = examinations
            .where((e) => deptDivisionIds.contains(e['division_id']))
            .toList();
      }
    } else if (AuthService.isDepartmentScoped(role)) {
      // HOD/Teacher without a department: never fall back to
      // college-wide data.
      scopedStudents = [];
      scopedTeachers = [];
      scopedSchedules = [];
      scopedAttendance = [];
      scopedFeeRows = [];
      scopedSyllabus = [];
      scopedResults = [];
      scopedExams = [];
    }

    final todaysLectures =
        scopedSchedules.where((s) => s['day_of_week'] == todayWeekday).toList()
          ..sort(
            (a, b) => (a['start_time'] as String).compareTo(
              b['start_time'] as String,
            ),
          );

    final totalAttendance = scopedAttendance.length;
    final present = scopedAttendance
        .where((a) => a['status'] == 'present')
        .length;
    final attendancePct = totalAttendance == 0
        ? null
        : present * 100 / totalAttendance;

    // ---- Fees ----
    final feeSummary = FeeService.collectionSummary(scopedFeeRows);

    // ---- Active admissions (principal/administrator only) ----
    final activeAdmissions = AuthService.canManage(role)
        ? admissions
              .where((a) => a['is_deleted'] != true)
              .where(
                (a) => a['status'] != 'enrolled' && a['status'] != 'rejected',
              )
              .length
        : 0;

    // ---- Department-wise attendance (staff only; students/parents
    // see only their own/child's attendance above) ----
    final deptAttendance = <(String, double)>[];
    for (final dept in departments) {
      if (!AuthService.isStaff(role)) break;
      if (role != AppRole.principal &&
          role != AppRole.administrator &&
          dept['id'] != user.departmentId) {
        continue;
      }
      final deptCourseIds = courses
          .where((c) => c['department_id'] == dept['id'])
          .map((c) => c['id'] as String)
          .toSet();
      final deptStudentIds = students
          .where((s) => deptCourseIds.contains(s['course_id']))
          .map((s) => s['id'] as String)
          .toSet();
      final records = attendance
          .where((a) => deptStudentIds.contains(a['student_id']))
          .toList();
      if (records.isEmpty) continue;
      final p = records.where((a) => a['status'] == 'present').length;
      deptAttendance.add((
        dept['code'] as String? ?? dept['name'] as String,
        p * 100 / records.length,
      ));
    }

    // ---- Subject-wise attendance (via sessions -> schedules) ----
    final sessionSchedule = {
      for (final s in sessions)
        s['id'] as String: s['lecture_schedule_id'] as String?,
    };
    final scheduleSubject = {
      for (final s in schedules) s['id'] as String: s['subject_id'] as String,
    };
    final subjectTotals = <String, (int, int)>{};
    for (final a in scopedAttendance) {
      final scheduleId = sessionSchedule[a['session_id'] as String? ?? ''];
      if (scheduleId == null) continue;
      final subjectId = scheduleSubject[scheduleId];
      if (subjectId == null) continue;
      final entry = subjectTotals[subjectId] ?? (0, 0);
      subjectTotals[subjectId] = (
        entry.$1 + 1,
        entry.$2 + (a['status'] == 'present' ? 1 : 0),
      );
    }
    final subjectAttendance =
        subjectTotals.entries
            .map(
              (e) =>
                  (subjectNames[e.key] ?? e.key, e.value.$2 * 100 / e.value.$1),
            )
            .toList()
          ..sort((a, b) => b.$2.compareTo(a.$2));

    // ---- Syllabus completion (hidden for roles denied the syllabus
    // module, e.g. parents) ----
    final syllabusPct =
        scopedSyllabus.isEmpty ||
            !AuthService.canAccess(role, AppModule.syllabus)
        ? null
        : scopedSyllabus.where((p) => p['status'] == 'completed').length *
              100 /
              scopedSyllabus.length;

    // ---- Exam performance ----
    final examById = {for (final e in examinations) e['id'] as String: e};
    double? examAvgPct;
    if (scopedResults.isNotEmpty) {
      var sum = 0.0;
      var count = 0;
      for (final r in scopedResults) {
        final exam = examById[r['examination_id'] as String? ?? ''];
        if (exam == null) continue;
        final total = exam['total_marks'];
        final totalNum = total is num ? total.toDouble() : 0;
        if (totalNum <= 0) continue;
        final obtained = r['marks_obtained'];
        final obtainedNum = obtained is num ? obtained.toDouble() : 0;
        sum += obtainedNum * 100 / totalNum;
        count++;
      }
      if (count > 0) examAvgPct = sum / count;
    }

    // ---- Low attendance students (< 75%; principal/administrator/HOD
    // only — never computed for teacher/student/parent) ----
    final lowAttendance = <(String, double)>[];
    final showLowAttendance =
        AuthService.canManage(role) || role == AppRole.hod;
    for (final s
        in showLowAttendance
            ? scopedStudents
            : const <Map<String, dynamic>>[]) {
      final records = attendance
          .where((a) => a['student_id'] == s['id'])
          .toList();
      if (records.isEmpty) continue;
      final p = records.where((a) => a['status'] == 'present').length;
      final pct = p * 100 / records.length;
      if (pct < 75) {
        final users = await db.fetchAll('users', equals: {'id': s['user_id']});
        final name = users.isEmpty
            ? (s['roll_number'] as String? ?? '')
            : users.first['full_name'] as String;
        lowAttendance.add((name, pct));
      }
    }
    lowAttendance.sort((a, b) => a.$2.compareTo(b.$2));

    // ---- Upcoming examinations ----
    final now = DateTime.now();
    final upcomingExams =
        scopedExams.where((e) {
          final scheduled = DateTime.tryParse(
            e['scheduled_at'] as String? ?? '',
          );
          return scheduled != null && !scheduled.isBefore(now);
        }).toList()..sort(
          (a, b) => (a['scheduled_at'] as String).compareTo(
            b['scheduled_at'] as String,
          ),
        );

    // ---- Monthly attendance trend ----
    final monthlyTotals = <String, (int, int)>{};
    for (final a in scopedAttendance) {
      final markedAt = DateTime.tryParse(a['marked_at'] as String? ?? '');
      if (markedAt == null) continue;
      final key = DateFormat('MMM yy').format(markedAt);
      final entry = monthlyTotals[key] ?? (0, 0);
      monthlyTotals[key] = (
        entry.$1 + 1,
        entry.$2 + (a['status'] == 'present' ? 1 : 0),
      );
    }
    final monthlyTrend = monthlyTotals.entries
        .map((e) => (e.key, e.value.$2 * 100 / e.value.$1))
        .toList();

    // ---- Pending attendance (teacher): today's lectures without a
    // completed session today ----
    var pendingAttendance = 0;
    if (role == AppRole.teacher) {
      final todaySessionScheduleIds = sessions
          .where((s) => s['date'] == todayStr && s['status'] == 'completed')
          .map((s) => s['lecture_schedule_id'] as String)
          .toSet();
      pendingAttendance = todaysLectures
          .where((l) => !todaySessionScheduleIds.contains(l['id'] as String))
          .length;
    }

    // ---- Latest notices (audience-filtered: only notices addressed
    // to this user, pinned first) ----
    final visibleNotices = await NoticeService.instance.noticesForUser(
      user,
      student: ownStudent,
    );
    final latestNotices = visibleNotices.take(3).toList();

    // ---- Student: pending assignments + latest results ----
    var pendingAssignments = 0;
    final latestResults = <Map<String, dynamic>>[];
    if (ownStudentId != null) {
      final myDivision = scopedStudents.isEmpty
          ? null
          : scopedStudents.first['division_id'] as String?;
      if (myDivision != null) {
        final myAssignments = assignments
            .where((a) => a['division_id'] == myDivision)
            .toList();
        for (final a in myAssignments) {
          final due = DateTime.tryParse(a['due_at'] as String? ?? '');
          final submitted = submissions.any(
            (s) =>
                s['assignment_id'] == a['id'] &&
                s['student_id'] == ownStudentId,
          );
          if (!submitted && (due == null || due.isAfter(now))) {
            pendingAssignments++;
          }
        }
      }
      final myResults =
          scopedResults.where((r) => r['published'] == true).toList()..sort(
            (a, b) => (b['created_at'] as String? ?? '').compareTo(
              a['created_at'] as String? ?? '',
            ),
          );
      for (final r in myResults.take(5)) {
        final exam = examById[r['examination_id'] as String? ?? ''];
        if (exam == null) continue;
        final total = exam['total_marks'];
        final totalNum = total is num ? total.toDouble() : 0;
        final obtained = r['marks_obtained'];
        final obtainedNum = obtained is num ? obtained.toDouble() : 0;
        latestResults.add({
          'title': exam['title'],
          'marks': obtainedNum,
          'total': totalNum,
          'pct': totalNum > 0 ? obtainedNum * 100 / totalNum : 0.0,
        });
      }
    }

    // ---- Teacher: assigned students ----
    var assignedStudents = 0;
    if (role == AppRole.teacher) {
      final myDivisionIds = scopedSchedules
          .map((s) => s['division_id'] as String)
          .toSet();
      assignedStudents = students
          .where((s) => myDivisionIds.contains(s['division_id']))
          .length;
    }

    // ---- HOD: faculty activity (logbook entries per teacher) ----
    final facultyActivity = <(String, int)>[];
    if (role == AppRole.hod) {
      final deptTeachers = scopedTeachers;
      final teacherNames = <String, String>{};
      for (final t in deptTeachers) {
        final users = await db.fetchAll('users', equals: {'id': t['user_id']});
        teacherNames[t['id'] as String] = users.isEmpty
            ? (t['employee_id'] as String? ?? '')
            : users.first['full_name'] as String;
      }
      final counts = <String, int>{};
      for (final entry in logbook) {
        final tid = entry['teacher_id'] as String;
        if (!teacherNames.containsKey(tid)) continue;
        counts[tid] = (counts[tid] ?? 0) + 1;
      }
      facultyActivity.addAll(
        counts.entries.map((e) => (teacherNames[e.key]!, e.value)),
      );
      facultyActivity.sort((a, b) => b.$2.compareTo(a.$2));
    }

    return _DashboardData(
      role: role,
      userName: user.fullName,
      totalStudents: scopedStudents.length,
      totalTeachers: scopedTeachers.length,
      totalDepartments:
          role == AppRole.principal || role == AppRole.administrator
          ? departments.length
          : 1,
      totalCourses: role == AppRole.principal || role == AppRole.administrator
          ? courses.length
          : courses
                .where((c) => c['department_id'] == user.departmentId)
                .length,
      todaysLectures: todaysLectures,
      attendancePct: attendancePct,
      attendanceMarked: totalAttendance,
      attendancePresent: present,
      noticeCount: visibleNotices.length,
      subjectNames: subjectNames,
      courseDept: courseDept,
      ownStudentId: ownStudentId,
      feeCollected: feeSummary['total_paid'] ?? 0,
      feeOutstanding: feeSummary['outstanding'] ?? 0,
      feeTotalDue: feeSummary['total_due'] ?? 0,
      activeAdmissions: activeAdmissions,
      deptAttendance: deptAttendance,
      subjectAttendance: subjectAttendance,
      syllabusPct: syllabusPct,
      examAvgPct: examAvgPct,
      recentActivities: auditLogs,
      lowAttendance: lowAttendance,
      upcomingExams: upcomingExams.take(5).toList(),
      monthlyTrend: monthlyTrend,
      pendingAttendance: pendingAttendance,
      latestNotices: latestNotices,
      pendingAssignments: pendingAssignments,
      latestResults: latestResults,
      assignedStudents: assignedStudents,
      facultyActivity: facultyActivity,
      deptNames: deptNames,
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppShell(
      title: 'Dashboard',
      body: FutureBuilder<_DashboardData>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError || !snapshot.hasData) {
            return Center(
              child: Padding(
                padding: AppTheme.pagePadding,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Could not load the dashboard. '
                      'Check your connection and try again.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppTheme.error),
                    ),
                    const SizedBox(height: 12),
                    ElevatedButton(
                      onPressed: _retry,
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            );
          }
          final data = snapshot.data!;
          final dateLabel = DateFormat('EEEE, d MMMM yyyy')
              .format(DateTime.now());
          final role = data.role;
          return SingleChildScrollView(
            padding: AppTheme.pagePadding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Welcome, ${data.userName}',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                Text(
                  '${data.role.label} • $dateLabel',
                  style: const TextStyle(color: AppTheme.textSecondary),
                ),
                const SizedBox(height: 16),
                if (lacksDepartment(AuthService.instance.currentUser)) ...[
                  AppTheme.card(
                    child: const Text(
                      noDepartmentMessage,
                      style: TextStyle(color: AppTheme.error),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                if ((role == AppRole.student || role == AppRole.parent) &&
                    data.ownStudentId == null) ...[
                  AppTheme.card(
                    child: const Text(
                      'No student record is linked to your account yet. '
                      'Please contact the administrator.',
                      style: TextStyle(color: AppTheme.textSecondary),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  childAspectRatio: 1.6,
                  children: [
                    // College/department totals are staff figures:
                    // students and parents only ever see their own or
                    // their child's numbers.
                    if (AuthService.canAccess(role, AppModule.students))
                      _StatCard(
                        label: 'Students',
                        value: '${data.totalStudents}',
                        icon: Icons.people_outlined,
                      ),
                    if (AuthService.canAccess(role, AppModule.faculty))
                      _StatCard(
                        label: 'Teachers',
                        value: '${data.totalTeachers}',
                        icon: Icons.school_outlined,
                      ),
                    if (AuthService.isStaff(role))
                      _StatCard(
                        label: 'Departments',
                        value: '${data.totalDepartments}',
                        icon: Icons.account_balance_outlined,
                      ),
                    if (AuthService.isStaff(role))
                      _StatCard(
                        label: 'Courses',
                        value: '${data.totalCourses}',
                        icon: Icons.menu_book_outlined,
                      ),
                    if (role == AppRole.principal ||
                        role == AppRole.administrator)
                      _StatCard(
                        label: 'Active admissions',
                        value: '${data.activeAdmissions}',
                        icon: Icons.how_to_reg_outlined,
                      ),
                    if (role == AppRole.teacher)
                      _StatCard(
                        label: 'Assigned students',
                        value: '${data.assignedStudents}',
                        icon: Icons.group_outlined,
                      ),
                    if (role == AppRole.teacher)
                      _StatCard(
                        label: 'Pending attendance',
                        value: '${data.pendingAttendance}',
                        icon: Icons.pending_actions_outlined,
                      ),
                    // Assignments module is denied for parents.
                    if (role == AppRole.student)
                      _StatCard(
                        label: 'Pending assignments',
                        value: '${data.pendingAssignments}',
                        icon: Icons.task_outlined,
                      ),
                    if (role == AppRole.student || role == AppRole.parent)
                      _StatCard(
                        label: "Today's lectures",
                        value: '${data.todaysLectures.length}',
                        icon: Icons.class_outlined,
                      ),
                    if (role == AppRole.student || role == AppRole.parent)
                      _StatCard(
                        label: 'Upcoming examinations',
                        value: '${data.upcomingExams.length}',
                        icon: Icons.assignment_outlined,
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                AppTheme.card(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Attendance',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      if (data.attendancePct == null)
                        const Text(
                          'No attendance records yet.',
                          style: TextStyle(color: AppTheme.textSecondary),
                        )
                      else ...[
                        Text(
                          '${data.attendancePct!.toStringAsFixed(1)}%',
                          style: Theme.of(context).textTheme.headlineLarge,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${data.attendancePresent} present out of '
                          '${data.attendanceMarked} marked records.',
                          style: const TextStyle(color: AppTheme.textSecondary),
                        ),
                        const SizedBox(height: 8),
                        LinearProgressIndicator(
                          value: data.attendancePct! / 100,
                          backgroundColor: AppTheme.border,
                          color: AppTheme.success,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                if (data.deptAttendance.isNotEmpty) ...[
                  _SectionTitle('Department-wise attendance'),
                  AppTheme.card(
                    child: _BarChart(data: data.deptAttendance, height: 200),
                  ),
                  const SizedBox(height: 16),
                ],
                if (data.subjectAttendance.isNotEmpty) ...[
                  _SectionTitle('Subject-wise attendance'),
                  AppTheme.card(
                    child: _BarChart(data: data.subjectAttendance, height: 200),
                  ),
                  const SizedBox(height: 16),
                ],
                if (role == AppRole.principal ||
                    role == AppRole.administrator ||
                    role == AppRole.hod) ...[
                  _SectionTitle('Fee collection'),
                  AppTheme.card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Collected: Rs ${NumberFormat('#,##0').format(data.feeCollected)}',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text(
                          'Outstanding: Rs ${NumberFormat('#,##0').format(data.feeOutstanding)}',
                          style: const TextStyle(color: AppTheme.textSecondary),
                        ),
                        const SizedBox(height: 12),
                        if (data.feeTotalDue <= 0)
                          const Text(
                            'No fee accounts yet.',
                            style: TextStyle(color: AppTheme.textSecondary),
                          )
                        else
                          SizedBox(
                            height: 180,
                            child: PieChart(
                              PieChartData(
                                sectionsSpace: 2,
                                centerSpaceRadius: 32,
                                sections: [
                                  PieChartSectionData(
                                    value: data.feeCollected,
                                    color: AppTheme.success,
                                    title:
                                        '${(data.feeCollected * 100 / data.feeTotalDue).toStringAsFixed(0)}% collected',
                                    titleStyle: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: AppTheme.surface,
                                    ),
                                  ),
                                  PieChartSectionData(
                                    value: data.feeOutstanding,
                                    color: AppTheme.warning,
                                    title:
                                        '${(data.feeOutstanding * 100 / data.feeTotalDue).toStringAsFixed(0)}% due',
                                    titleStyle: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: AppTheme.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                if (data.syllabusPct != null) ...[
                  _SectionTitle('Syllabus completion'),
                  AppTheme.card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${data.syllabusPct!.toStringAsFixed(1)}%',
                          style: Theme.of(context).textTheme.headlineLarge,
                        ),
                        const SizedBox(height: 8),
                        LinearProgressIndicator(
                          value: data.syllabusPct! / 100,
                          backgroundColor: AppTheme.border,
                          color: AppTheme.primary,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                if (data.examAvgPct != null) ...[
                  _SectionTitle('Exam performance'),
                  AppTheme.card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Average score: ${data.examAvgPct!.toStringAsFixed(1)}%',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const Text(
                          'Average across all published examination results in scope.',
                          style: TextStyle(color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                if (role == AppRole.student || role == AppRole.parent) ...[
                  if (data.latestResults.isNotEmpty) ...[
                    _SectionTitle('Latest results'),
                    AppTheme.card(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final r in data.latestResults)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Row(
                                children: [
                                  Expanded(child: Text(r['title'] as String)),
                                  Text(
                                    '${(r['marks'] as double).toStringAsFixed(1)} / ${(r['total'] as double).toStringAsFixed(0)} '
                                    '(${(r['pct'] as double).toStringAsFixed(1)}%)',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (data.feeOutstanding > 0 || data.feeCollected > 0) ...[
                    _SectionTitle('Fees'),
                    AppTheme.card(
                      child: Text(
                        'Outstanding balance: Rs ${NumberFormat('#,##0.00').format(data.feeOutstanding)}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                ],
                if (role == AppRole.hod && data.facultyActivity.isNotEmpty) ...[
                  _SectionTitle('Faculty activity (logbook entries)'),
                  AppTheme.card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final entry in data.facultyActivity.take(5))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(
                              children: [
                                Expanded(child: Text(entry.$1)),
                                Text('${entry.$2} entries'),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                if (data.lowAttendance.isNotEmpty &&
                    (role == AppRole.principal ||
                        role == AppRole.administrator ||
                        role == AppRole.hod)) ...[
                  _SectionTitle('Low attendance (below 75%)'),
                  AppTheme.card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final entry in data.lowAttendance.take(5))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(
                              children: [
                                Expanded(child: Text(entry.$1)),
                                Text(
                                  '${entry.$2.toStringAsFixed(1)}%',
                                  style: const TextStyle(
                                    color: AppTheme.error,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                AppTheme.card(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "Today's lectures (${data.todaysLectures.length})",
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      if (data.todaysLectures.isEmpty)
                        const Text(
                          'No lectures scheduled for today.',
                          style: TextStyle(color: AppTheme.textSecondary),
                        )
                      else
                        for (final lec in data.todaysLectures)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.class_outlined),
                            title: Text(
                              data.subjectNames[lec['subject_id'] as String] ??
                                  'Lecture',
                            ),
                            subtitle: Text(
                              '${lec['start_time']} – ${lec['end_time']}',
                            ),
                          ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                if (data.upcomingExams.isNotEmpty) ...[
                  _SectionTitle('Upcoming examinations'),
                  AppTheme.card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final exam in data.upcomingExams)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(
                              children: [
                                Expanded(child: Text(exam['title'] as String)),
                                Text(
                                  DateFormat('d MMM yyyy').format(
                                    DateTime.tryParse(
                                          exam['scheduled_at'] as String? ?? '',
                                        ) ??
                                        DateTime.now(),
                                  ),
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
                  const SizedBox(height: 16),
                ],
                if (data.monthlyTrend.isNotEmpty) ...[
                  _SectionTitle('Attendance trend'),
                  AppTheme.card(
                    child: _BarChart(data: data.monthlyTrend, height: 180),
                  ),
                  const SizedBox(height: 16),
                ],
                _SectionTitle('Recent notices'),
                AppTheme.card(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (data.latestNotices.isEmpty)
                        const Text(
                          'No notices published yet.',
                          style: TextStyle(color: AppTheme.textSecondary),
                        ),
                      for (final n in data.latestNotices)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Text(
                            n['title'] as String,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ),
                      if (data.latestNotices.isNotEmpty)
                        Text(
                          '${data.noticeCount} notices for you in total.',
                          style: const TextStyle(color: AppTheme.textSecondary),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                if (data.recentActivities.isNotEmpty) ...[
                  _SectionTitle('Recent activities'),
                  AppTheme.card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final a in data.recentActivities)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text(
                              '${a['action']} • ${a['record_type']} • '
                              '${(a['created_at'] as String? ?? '').split('T').first}',
                              style: const TextStyle(
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String title;

  const _SectionTitle(this.title);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(title, style: Theme.of(context).textTheme.titleLarge),
    );
  }
}

/// Simple vertical bar chart (percentage values, 0–100 scale).
class _BarChart extends StatelessWidget {
  final List<(String, double)> data;
  final double height;

  const _BarChart({required this.data, required this.height});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: BarChart(
        BarChartData(
          maxY: 100,
          minY: 0,
          barGroups: [
            for (var i = 0; i < data.length; i++)
              BarChartGroupData(
                x: i,
                barRods: [
                  BarChartRodData(
                    toY: data[i].$2.clamp(0, 100),
                    color: AppTheme.success,
                    width: 18,
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(4),
                      topRight: Radius.circular(4),
                    ),
                  ),
                ],
              ),
          ],
          titlesData: FlTitlesData(
            show: true,
            topTitles: const AxisTitles(
              sideTitles: SideTitles(showTitles: false),
            ),
            rightTitles: const AxisTitles(
              sideTitles: SideTitles(showTitles: false),
            ),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 36,
                getTitlesWidget: (value, meta) => Text(
                  '${value.toInt()}%',
                  style: const TextStyle(fontSize: 10),
                ),
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                getTitlesWidget: (value, meta) {
                  final index = value.toInt();
                  if (index < 0 || index >= data.length) {
                    return const SizedBox.shrink();
                  }
                  return Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      data[index].$1,
                      style: const TextStyle(fontSize: 10),
                    ),
                  );
                },
              ),
            ),
          ),
          borderData: FlBorderData(show: false),
          gridData: const FlGridData(show: false),
          barTouchData: BarTouchData(
            touchTooltipData: BarTouchTooltipData(
              getTooltipItem: (group, groupIndex, rod, rodIndex) {
                return BarTooltipItem(
                  '${data[groupIndex].$1}: ${data[groupIndex].$2.toStringAsFixed(1)}%',
                  const TextStyle(fontWeight: FontWeight.w600),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;

  const _StatCard({
    required this.label,
    required this.value,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return AppTheme.card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, color: AppTheme.textSecondary),
          const SizedBox(height: 8),
          Text(value, style: Theme.of(context).textTheme.headlineMedium),
          Text(label, style: const TextStyle(color: AppTheme.textSecondary)),
        ],
      ),
    );
  }
}

class _DashboardData {
  final AppRole role;
  final String userName;
  final int totalStudents;
  final int totalTeachers;
  final int totalDepartments;
  final int totalCourses;
  final List<Map<String, dynamic>> todaysLectures;
  final double? attendancePct;
  final int attendanceMarked;
  final int attendancePresent;
  final int noticeCount;
  final Map<String, String> subjectNames;
  final Map<String, String> courseDept;
  final String? ownStudentId;
  final double feeCollected;
  final double feeOutstanding;
  final double feeTotalDue;
  final int activeAdmissions;
  final List<(String, double)> deptAttendance;
  final List<(String, double)> subjectAttendance;
  final double? syllabusPct;
  final double? examAvgPct;
  final List<Map<String, dynamic>> recentActivities;
  final List<(String, double)> lowAttendance;
  final List<Map<String, dynamic>> upcomingExams;
  final List<(String, double)> monthlyTrend;
  final int pendingAttendance;
  final List<Map<String, dynamic>> latestNotices;
  final int pendingAssignments;
  final List<Map<String, dynamic>> latestResults;
  final int assignedStudents;
  final List<(String, int)> facultyActivity;
  final Map<String, String> deptNames;

  const _DashboardData({
    required this.role,
    required this.userName,
    required this.totalStudents,
    required this.totalTeachers,
    required this.totalDepartments,
    required this.totalCourses,
    required this.todaysLectures,
    required this.attendancePct,
    required this.attendanceMarked,
    required this.attendancePresent,
    required this.noticeCount,
    required this.subjectNames,
    required this.courseDept,
    required this.ownStudentId,
    required this.feeCollected,
    required this.feeOutstanding,
    required this.feeTotalDue,
    required this.activeAdmissions,
    required this.deptAttendance,
    required this.subjectAttendance,
    required this.syllabusPct,
    required this.examAvgPct,
    required this.recentActivities,
    required this.lowAttendance,
    required this.upcomingExams,
    required this.monthlyTrend,
    required this.pendingAttendance,
    required this.latestNotices,
    required this.pendingAssignments,
    required this.latestResults,
    required this.assignedStudents,
    required this.facultyActivity,
    required this.deptNames,
  });
}
