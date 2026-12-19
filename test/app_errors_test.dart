import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sies_campusconnect/core/app_errors.dart';
import 'package:sies_campusconnect/models/models.dart';
import 'package:sies_campusconnect/services/auth_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide User;

User _user(AppRole role, {String id = 'user-1', String? departmentId}) {
  return User(
    id: id,
    email: '$id@example.com',
    fullName: 'Test User',
    role: role,
    departmentId: departmentId,
    createdAt: DateTime.utc(2026, 1, 1),
  );
}

void main() {
  group('friendlyError', () {
    test('maps permission denial', () {
      const e = PostgrestException(message: 'denied', code: '42501');
      expect(friendlyError(e), contains('permission'));
    });

    test('maps duplicate', () {
      const e = PostgrestException(message: 'dup', code: '23505');
      expect(friendlyError(e), contains('already exists'));
    });

    test('maps invalid data', () {
      for (final code in ['22P02', '23514']) {
        final e = PostgrestException(message: 'bad', code: code);
        expect(friendlyError(e), contains('invalid'), reason: code);
      }
    });

    test('maps missing referenced record', () {
      const e = PostgrestException(message: 'fk', code: '23503');
      expect(friendlyError(e), contains('linked record'));
    });

    test('maps network/timeout', () {
      expect(friendlyError(TimeoutException('slow')), contains('connection'));
      expect(
        friendlyError(Exception('SocketException: failed host lookup')),
        contains('connection'),
      );
    });

    test('maps deactivated and missing profile', () {
      expect(
        friendlyError(StateError('account deactivated')),
        contains('deactivated'),
      );
      expect(
        friendlyError(StateError('profile missing')),
        contains('profile is missing'),
      );
    });

    test('keeps authored StateError messages, generic fallback otherwise', () {
      expect(friendlyError(StateError('Select a subject')), 'Select a subject');
      expect(
        friendlyError(Exception('boom')),
        contains('Something went wrong'),
      );
    });

    test('maps wrong password distinctly from network', () {
      const wrong = AuthException(
        'Invalid login credentials',
        statusCode: '400',
      );
      expect(friendlyError(wrong), contains('Incorrect email or password'));
      final offline = AuthRetryableFetchException();
      expect(friendlyError(offline), contains('connection'));
    });
  });

  group('isPermanentError / isNetworkError', () {
    test('permanent codes are permanent and not network', () {
      for (final code in [
        '42501',
        '22P02',
        '23503',
        '23505',
        '23514',
        'PGRST116',
        'PGRST301',
      ]) {
        final e = PostgrestException(message: 'x', code: code);
        expect(isPermanentError(e), isTrue, reason: code);
        expect(isNetworkError(e), isFalse, reason: code);
      }
    });

    test('network failures are not permanent', () {
      expect(isPermanentError(TimeoutException('slow')), isFalse);
      expect(isNetworkError(TimeoutException('slow')), isTrue);
      expect(isNetworkError(AuthRetryableFetchException()), isTrue);
      expect(isPermanentError(AuthRetryableFetchException()), isFalse);
    });
  });

  group('AuthService.canManageOwnContent', () {
    test('staff author can manage own content', () {
      expect(
        AuthService.canManageOwnContent(_user(AppRole.teacher), 'user-1'),
        isTrue,
      );
      expect(
        AuthService.canManageOwnContent(_user(AppRole.hod), 'user-1'),
        isTrue,
      );
    });

    test('staff cannot manage someone else\'s content', () {
      expect(
        AuthService.canManageOwnContent(_user(AppRole.teacher), 'other'),
        isFalse,
      );
      expect(
        AuthService.canManageOwnContent(_user(AppRole.hod), 'other'),
        isFalse,
      );
    });

    test('student/parent author never manages content', () {
      expect(
        AuthService.canManageOwnContent(_user(AppRole.student), 'user-1'),
        isFalse,
      );
      expect(
        AuthService.canManageOwnContent(_user(AppRole.parent), 'user-1'),
        isFalse,
      );
    });

    test('principal/administrator manage any content', () {
      expect(
        AuthService.canManageOwnContent(_user(AppRole.principal), 'other'),
        isTrue,
      );
      expect(
        AuthService.canManageOwnContent(_user(AppRole.administrator), null),
        isTrue,
      );
    });
  });

  group('fail-closed department helpers', () {
    test('requireDepartmentId throws when missing', () {
      expect(
        () => AuthService.requireDepartmentId(_user(AppRole.hod)),
        throwsStateError,
      );
      expect(
        AuthService.requireDepartmentId(
          _user(AppRole.hod, departmentId: 'dept-1'),
        ),
        'dept-1',
      );
    });

    test('unknown role strings are not known roles', () {
      expect(AuthService.isKnownRole('student'), isTrue);
      expect(AuthService.isKnownRole('superuser'), isFalse);
      expect(AuthService.isKnownRole(null), isFalse);
      expect(AuthService.isKnownRole(''), isFalse);
    });
  });
}
