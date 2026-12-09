import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sies_campusconnect/data/demo_seed.dart';
import 'package:sies_campusconnect/models/models.dart';
import 'package:sies_campusconnect/services/attendance_service.dart';
import 'package:sies_campusconnect/services/auth_service.dart';
import 'package:sies_campusconnect/services/student_service.dart';
import 'package:sies_campusconnect/services/teacher_service.dart';
import 'package:sies_campusconnect/services/timetable_service.dart';

final _principal = User(
  id: 'user-principal-demo',
  email: 'principal@demo.sies.edu',
  fullName: 'Dr. Ananya Deshmukh',
  role: AppRole.principal,
  createdAt: DateTime.utc(2026, 1, 1),
);

final _hodBcom = User(
  id: 'user-hod-demo',
  email: 'hod@demo.sies.edu',
  fullName: 'Prof. Kavita Iyer',
  role: AppRole.hod,
  departmentId: 'dept-bcom',
  createdAt: DateTime.utc(2026, 1, 1),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AuthService.instance.init();
  });

  group('Role isolation — access matrix', () {
    test('principal can access every module', () {
      for (final module in AppModule.values) {
        expect(
          AuthService.canAccess(AppRole.principal, module),
          isTrue,
          reason: 'principal should access ${module.name}',
        );
      }
    });

    test('administrator can access every module', () {
      for (final module in AppModule.values) {
        expect(AuthService.canAccess(AppRole.administrator, module), isTrue);
      }
    });

    test('HOD is department-scoped, never denied a module', () {
      expect(AuthService.isDepartmentScoped(AppRole.hod), isTrue);
      for (final module in AppModule.values) {
        expect(
          AuthService.accessLevel(AppRole.hod, module),
          AccessLevel.scoped,
          reason: 'HOD should be scoped for ${module.name}',
        );
      }
    });

    test('teacher is department-scoped and denied admissions, faculty, fees',
        () {
      expect(AuthService.isDepartmentScoped(AppRole.teacher), isTrue);
      expect(
        AuthService.canAccess(AppRole.teacher, AppModule.admissions),
        isFalse,
      );
      expect(
        AuthService.canAccess(AppRole.teacher, AppModule.faculty),
        isFalse,
      );
      expect(AuthService.canAccess(AppRole.teacher, AppModule.fees), isFalse);
      expect(
        AuthService.accessLevel(AppRole.teacher, AppModule.attendance),
        AccessLevel.scoped,
      );
      expect(
        AuthService.accessLevel(AppRole.teacher, AppModule.students),
        AccessLevel.scoped,
      );
    });

    test('student is denied admissions, students, faculty and logbook', () {
      for (final module in [
        AppModule.admissions,
        AppModule.students,
        AppModule.faculty,
        AppModule.logbook,
      ]) {
        expect(
          AuthService.canAccess(AppRole.student, module),
          isFalse,
          reason: 'student should not access ${module.name}',
        );
      }
      expect(
        AuthService.accessLevel(AppRole.student, AppModule.attendance),
        AccessLevel.scoped,
      );
      expect(
        AuthService.accessLevel(AppRole.student, AppModule.fees),
        AccessLevel.scoped,
      );
      expect(AuthService.isDepartmentScoped(AppRole.student), isFalse);
    });

    test('parent is denied syllabus, notes, feedback, events, assignments',
        () {
      for (final module in [
        AppModule.admissions,
        AppModule.students,
        AppModule.faculty,
        AppModule.syllabus,
        AppModule.notes,
        AppModule.feedback,
        AppModule.events,
        AppModule.logbook,
        AppModule.assignments,
      ]) {
        expect(
          AuthService.canAccess(AppRole.parent, module),
          isFalse,
          reason: 'parent should not access ${module.name}',
        );
      }
      expect(
        AuthService.accessLevel(AppRole.parent, AppModule.attendance),
        AccessLevel.scoped,
      );
      expect(
        AuthService.accessLevel(AppRole.parent, AppModule.fees),
        AccessLevel.scoped,
      );
    });
  });

  group('Role isolation — demo data scoping', () {
    test('HOD (BCom) sees only BCom students and faculty', () async {
      final students = await StudentService.instance.listStudents(
        departmentId: _hodBcom.departmentId,
      );
      expect(students, hasLength(4));
      expect(
        students.map((s) => s['course_id']).toSet(),
        {'course-bcom'},
      );
      expect(
        students.any((s) => s['id'] == DemoSeed.demoStudentId),
        isFalse,
        reason: 'BSc IT demo student must not appear in the BCom HOD view',
      );

      final teachers = await TeacherService.instance.listTeachers(
        departmentId: _hodBcom.departmentId,
      );
      expect(teachers, hasLength(1));
      expect(teachers.first['full_name'], 'Prof. Meera Pillai');
    });

    test('student sees only their own attendance records', () async {
      final own = await AttendanceService.instance.recordsForStudent(
        DemoSeed.demoStudentId,
      );
      expect(own, hasLength(10));
      expect(
        own.every((r) => r['student_id'] == DemoSeed.demoStudentId),
        isTrue,
      );

      final other = await AttendanceService.instance.recordsForStudent(
        'student-demo-002',
      );
      expect(other, hasLength(10));
      expect(
        other.any((r) => r['student_id'] == DemoSeed.demoStudentId),
        isFalse,
      );
      expect(
        await AttendanceService.instance.percentageForStudent(
          DemoSeed.demoStudentId,
        ),
        90,
      );
    });

    test('parent sees only their linked child', () async {
      final auth = AuthService.instance;
      final child = await auth.childOfParent(DemoSeed.demoParentUserId);
      expect(child, isNotNull);
      expect(child!.id, DemoSeed.demoStudentId);
      expect(child.userId, DemoSeed.demoStudentUserId);

      final parent = await auth.parentOf(DemoSeed.demoStudentId);
      expect(parent, isNotNull);
      expect(parent!.userId, DemoSeed.demoParentUserId);

      // No parent is linked to the second student, and a teacher is not
      // a parent of anyone.
      expect(await auth.parentOf('student-demo-002'), isNull);
      expect(await auth.childOfParent('user-teacher-demo'), isNull);
    });

    test('teacher sees only their assigned classes', () async {
      final mine = await TimetableService.instance.lectures(
        teacherId: 'teacher-demo-001',
      );
      expect(mine, hasLength(6));
      expect(
        mine.map((l) => l['division_id']).toSet(),
        {'div-bscit-a'},
        reason: 'Sunil Nair teaches BSc IT only',
      );

      final bcom = await TimetableService.instance.lectures(
        teacherId: 'teacher-demo-002',
      );
      expect(bcom, hasLength(1));
      expect(bcom.first['division_id'], 'div-bcom-a');
    });

    test('principal sees everything', () async {
      final students = await StudentService.instance.listStudents();
      expect(students, hasLength(12));
      expect(
        students.map((s) => s['division_id']).toSet(),
        {'div-bscit-a', 'div-bcom-a', 'div-bms-a'},
      );
      final teachers = await TeacherService.instance.listTeachers();
      expect(teachers, hasLength(3));
      expect(AuthService.isDepartmentScoped(AppRole.principal), isFalse);
    });
  });

  group('Seed consistency', () {
    test('every student user row exists and department matches its course',
        () {
      final users = {for (final u in DemoSeed.users()) u['id']: u};
      final extra = {
        for (final u in DemoSeed.extraStudentUsers()) u['id']: u,
      };
      final allUsers = {...users, ...extra};
      final courses = {
        for (final c in DemoSeed.courses()) c['id']: c,
      };
      for (final student in DemoSeed.students()) {
        final user = allUsers[student['user_id'] as String];
        expect(user, isNotNull, reason: 'no user row for $student');
        final course = courses[student['course_id'] as String]!;
        expect(
          user!['department_id'],
          course['department_id'],
          reason: 'department mismatch for ${user['full_name']}',
        );
      }
    });

    test('attendance sessions point at existing lectures', () {
      final lectureIds = DemoSeed.lectureSchedules()
          .map((l) => l['id'] as String)
          .toSet();
      final tables = DemoSeed.tables();
      for (final session in tables['attendance_sessions']!) {
        expect(
          lectureIds,
          contains(session['lecture_schedule_id']),
        );
      }
      // Every attendance record belongs to a session and a real student.
      final sessionIds = tables['attendance_sessions']!
          .map((s) => s['id'] as String)
          .toSet();
      final studentIds = DemoSeed.students()
          .map((s) => s['id'] as String)
          .toSet();
      for (final record in tables['attendance_records']!) {
        expect(sessionIds, contains(record['session_id']));
        expect(studentIds, contains(record['student_id']));
      }
      // Each student: 9 present / 1 absent over the 10 days (90%).
      for (final id in studentIds) {
        final mine = tables['attendance_records']!
            .where((r) => r['student_id'] == id)
            .toList();
        expect(mine, hasLength(10));
        expect(
          mine.where((r) => r['status'] == 'absent'),
          hasLength(1),
        );
      }
    });

    test('lectures, parents and admissions reference existing rows', () {
      final teacherIds = DemoSeed.teachers()
          .map((t) => t['id'] as String)
          .toSet();
      final subjectIds = DemoSeed.subjects()
          .map((s) => s['id'] as String)
          .toSet();
      final divisionIds = DemoSeed.divisions()
          .map((d) => d['id'] as String)
          .toSet();
      for (final lecture in DemoSeed.lectureSchedules()) {
        expect(teacherIds, contains(lecture['teacher_id']));
        expect(subjectIds, contains(lecture['subject_id']));
        expect(divisionIds, contains(lecture['division_id']));
      }
      final studentIds = DemoSeed.students()
          .map((s) => s['id'] as String)
          .toSet();
      for (final parent in DemoSeed.parents()) {
        expect(studentIds, contains(parent['student_id']));
      }
      final courseIds = DemoSeed.courses()
          .map((c) => c['id'] as String)
          .toSet();
      for (final admission in DemoSeed.admissions()) {
        expect(courseIds, contains(admission['course_id']));
      }
    });
  });

  group('Login credentials for new accounts', () {
    test('createLoginCredentials lets a new demo account sign in', () async {
      final auth = AuthService.instance;
      final error = await auth.createLoginCredentials(
        email: 'new.student@test.sies.edu',
        password: 'Test@1234',
        role: AppRole.student,
        profileId: 'user-new-001',
      );
      expect(error, isNull);
      expect(
        await auth.login('new.student@test.sies.edu', 'Test@1234'),
        isNull,
      );
      expect(auth.currentUser?.email, 'new.student@test.sies.edu');
      await auth.logout();
    });

    test('duplicate email and short password are rejected', () async {
      final auth = AuthService.instance;
      expect(
        await auth.createLoginCredentials(
          email: 'new.student@test.sies.edu',
          password: 'Another@1234',
          role: AppRole.student,
          profileId: 'user-new-002',
        ),
        isNotNull,
      );
      expect(
        await auth.createLoginCredentials(
          email: 'someone.else@test.sies.edu',
          password: 'short',
          role: AppRole.student,
          profileId: 'user-new-003',
        ),
        isNotNull,
      );
      // A seeded demo account already has credentials.
      expect(
        await auth.createLoginCredentials(
          email: 'student@demo.sies.edu',
          password: 'Test@1234',
          role: AppRole.student,
          profileId: DemoSeed.demoStudentUserId,
        ),
        isNotNull,
      );
    });

    test('createStudent with a password creates a sign-in-capable account',
        () async {
      final created = await StudentService.instance.createStudent(
        actor: _principal,
        fullName: 'Test Learner',
        email: 'test.learner@sies.edu',
        rollNumber: 'BSCIT-2026-099',
        divisionId: 'div-bscit-a',
        courseId: 'course-bscit',
        semesterNumber: 3,
        password: 'Test@1234',
      );
      expect(created['roll_number'], 'BSCIT-2026-099');
      expect(created['credential_guidance'], isNull);
      final auth = AuthService.instance;
      expect(await auth.login('test.learner@sies.edu', 'Test@1234'), isNull);
      expect(auth.currentUser?.fullName, 'Test Learner');
      await auth.logout();
    });

    test('createStudent without a password creates the profile only',
        () async {
      final created = await StudentService.instance.createStudent(
        actor: _principal,
        fullName: 'No Login Learner',
        email: 'no.login@sies.edu',
        rollNumber: 'BSCIT-2026-098',
        divisionId: 'div-bscit-a',
        courseId: 'course-bscit',
        semesterNumber: 3,
      );
      expect(created['roll_number'], 'BSCIT-2026-098');
      final auth = AuthService.instance;
      expect(
        await auth.login('no.login@sies.edu', 'whatever123'),
        isNotNull,
        reason: 'no credentials were created, so login must fail',
      );
    });
  });
}
