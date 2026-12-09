import 'package:flutter_test/flutter_test.dart';
import 'package:sies_campusconnect/config/supabase_config.dart';
import 'package:sies_campusconnect/core/theme/app_theme.dart';
import 'package:sies_campusconnect/models/models.dart';
import 'package:sies_campusconnect/services/auth_service.dart';

void main() {
  test('theme palette matches the spec exactly', () {
    expect(AppTheme.background.toARGB32(), 0xFFFFFDF5);
    expect(AppTheme.surface.toARGB32(), 0xFFFFFFFF);
    expect(AppTheme.primary.toARGB32(), 0xFFF4C84A);
    expect(AppTheme.secondary.toARGB32(), 0xFFF9E8A5);
    expect(AppTheme.textPrimary.toARGB32(), 0xFF252525);
    expect(AppTheme.textSecondary.toARGB32(), 0xFF777777);
    expect(AppTheme.success.toARGB32(), 0xFF34865A);
    expect(AppTheme.warning.toARGB32(), 0xFFD99A27);
    expect(AppTheme.error.toARGB32(), 0xFFD9534F);
    expect(AppTheme.border.toARGB32(), 0xFFEAE6D8);
  });

  test('all six roles exist with labels', () {
    expect(AppRole.values.length, 6);
    expect(AppRole.principal.label, 'Principal');
    expect(AppRole.administrator.label, 'Administrator');
    expect(AppRole.hod.label, 'HOD');
    expect(AppRole.teacher.label, 'Teacher');
    expect(AppRole.student.label, 'Student');
    expect(AppRole.parent.label, 'Parent');
  });

  test('all 18 in-scope modules exist — no placement, library or digital ID', () {
    expect(AppModule.values.length, 18);
    final names = AppModule.values.map((m) => m.name).toSet();
    expect(names.contains('placement'), isFalse);
    expect(names.contains('library'), isFalse);
    expect(names.contains('digitalId'), isFalse);
  });

  test('RBAC: principal can access everything, student cannot manage faculty', () {
    for (final module in AppModule.values) {
      expect(AuthService.canAccess(AppRole.principal, module), isTrue);
    }
    expect(AuthService.canAccess(AppRole.student, AppModule.faculty), isFalse);
    expect(AuthService.canAccess(AppRole.student, AppModule.logbook), isFalse);
    expect(AuthService.canAccess(AppRole.teacher, AppModule.fees), isFalse);
    expect(AuthService.canAccess(AppRole.parent, AppModule.attendance), isTrue);
    expect(AuthService.canAccess(AppRole.parent, AppModule.assignments), isFalse);
    expect(AuthService.isDepartmentScoped(AppRole.hod), isTrue);
    expect(AuthService.isDepartmentScoped(AppRole.teacher), isTrue);
    expect(AuthService.isDepartmentScoped(AppRole.principal), isFalse);
    expect(
      AuthService.accessLevel(AppRole.teacher, AppModule.attendance),
      AccessLevel.scoped,
    );
  });

  test('demo mode is on when no --dart-define credentials are passed', () {
    expect(SupabaseConfig.isConfigured, isFalse);
    expect(SupabaseConfig.isDemoMode, isTrue);
  });
}
