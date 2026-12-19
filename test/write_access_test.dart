import 'package:flutter_test/flutter_test.dart';
import 'package:sies_campusconnect/models/models.dart';
import 'package:sies_campusconnect/services/auth_service.dart';

void main() {
  group('Write-access matrix (AuthService.canWrite)', () {
    test('principal and administrator can write everywhere', () {
      for (final module in AppModule.values) {
        expect(
          AuthService.canWrite(AppRole.principal, module),
          isTrue,
          reason: 'principal / $module',
        );
        expect(
          AuthService.canWrite(AppRole.administrator, module),
          isTrue,
          reason: 'administrator / $module',
        );
      }
    });

    test('HOD manages department modules but not logbook/feedback', () {
      const writable = [
        AppModule.admissions,
        AppModule.students,
        AppModule.faculty,
        AppModule.attendance,
        AppModule.timetable,
        AppModule.syllabus,
        AppModule.notices,
        AppModule.notes,
        AppModule.examinations,
        AppModule.events,
        AppModule.fees,
        AppModule.assignments,
        AppModule.leave,
        AppModule.reports,
      ];
      for (final module in writable) {
        expect(
          AuthService.canWrite(AppRole.hod, module),
          isTrue,
          reason: 'hod / $module',
        );
      }
      expect(AuthService.canWrite(AppRole.hod, AppModule.logbook), isFalse);
      expect(AuthService.canWrite(AppRole.hod, AppModule.feedback), isFalse);
      expect(
        AuthService.canWrite(AppRole.hod, AppModule.notifications),
        isFalse,
      );
      expect(AuthService.canWrite(AppRole.hod, AppModule.dashboards), isFalse);
    });

    test('teacher writes only teaching modules', () {
      const writable = [
        AppModule.attendance,
        AppModule.assignments,
        AppModule.syllabus,
        AppModule.notes,
        AppModule.notices,
        AppModule.examinations,
        AppModule.logbook,
        AppModule.leave,
      ];
      for (final module in writable) {
        expect(
          AuthService.canWrite(AppRole.teacher, module),
          isTrue,
          reason: 'teacher / $module',
        );
      }
      const readOnly = [
        AppModule.timetable,
        AppModule.students,
        AppModule.faculty,
        AppModule.admissions,
        AppModule.fees,
        AppModule.events,
        AppModule.feedback,
        AppModule.reports,
        AppModule.dashboards,
        AppModule.notifications,
      ];
      for (final module in readOnly) {
        expect(
          AuthService.canWrite(AppRole.teacher, module),
          isFalse,
          reason: 'teacher / $module',
        );
      }
    });

    test('student only submits/applies, never manages', () {
      const writable = [
        AppModule.assignments,
        AppModule.examinations,
        AppModule.feedback,
        AppModule.leave,
      ];
      for (final module in AppModule.values) {
        expect(
          AuthService.canWrite(AppRole.student, module),
          writable.contains(module),
          reason: 'student / $module',
        );
      }
    });

    test('parent has no write access anywhere', () {
      for (final module in AppModule.values) {
        expect(
          AuthService.canWrite(AppRole.parent, module),
          isFalse,
          reason: 'parent / $module',
        );
      }
    });

    test('isStaff and canManage helpers', () {
      expect(AuthService.isStaff(AppRole.principal), isTrue);
      expect(AuthService.isStaff(AppRole.administrator), isTrue);
      expect(AuthService.isStaff(AppRole.hod), isTrue);
      expect(AuthService.isStaff(AppRole.teacher), isTrue);
      expect(AuthService.isStaff(AppRole.student), isFalse);
      expect(AuthService.isStaff(AppRole.parent), isFalse);

      expect(AuthService.canManage(AppRole.principal), isTrue);
      expect(AuthService.canManage(AppRole.administrator), isTrue);
      expect(AuthService.canManage(AppRole.hod), isFalse);
      expect(AuthService.canManage(AppRole.teacher), isFalse);
      expect(AuthService.canManage(AppRole.student), isFalse);
      expect(AuthService.canManage(AppRole.parent), isFalse);
    });
  });
}
