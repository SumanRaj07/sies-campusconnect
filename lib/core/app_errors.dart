import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

/// Central error mapping for SIES CampusConnect.
///
/// Raw exception text (Postgres codes, SQL details, stack-ish messages)
/// must never reach snackbars/dialogs — always show `friendlyError(e)`.
///
/// Import from feature pages with:
/// `import '../../core/app_errors.dart';`
///
/// API:
/// * [friendlyError] — plain user-facing message for any thrown object.
/// * [isPermanentError] — the server rejected the operation for good
///   (permission / duplicate / invalid data / missing reference). Such
///   operations must NOT be queued for offline retry; retrying the same
///   payload will fail the same way.
/// * [isNetworkError] — connectivity/timeout failure. Only these may be
///   queued for offline retry and flip the sync chip to Offline.

/// Postgres / PostgREST codes that will never succeed on retry with the
/// same payload.
const Set<String> _permanentCodes = {
  '42501', // insufficient_privilege / RLS denial
  '22P02', // invalid_text_representation (e.g. malformed uuid)
  '23502', // not_null_violation
  '23503', // foreign_key_violation
  '23505', // unique_violation
  '23514', // check_violation
  '22001', // string_data_right_truncation
  '42P01', // undefined_table
  '42703', // undefined_column
};

String? _errorCode(Object e) {
  if (e is PostgrestException) return e.code;
  return null;
}

/// True when [e] is a connectivity or timeout failure — the only kind
/// of failure that may be queued for offline retry.
bool isNetworkError(Object e) {
  if (e is TimeoutException) return true;
  if (e is AuthRetryableFetchException) return true;
  // SocketException / ClientException / HttpException are matched by
  // name so this file stays web-safe (no dart:io import).
  final type = e.runtimeType.toString();
  if (type == 'SocketException' ||
      type == 'ClientException' ||
      type == 'HttpException' ||
      type == 'HandshakeException') {
    return true;
  }
  if (e is AuthException) {
    // No HTTP status means the request never reached the server.
    if (e.statusCode == null || e.statusCode == '0') return true;
  }
  final text = e.toString().toLowerCase();
  return text.contains('socketexception') ||
      text.contains('clientexception') ||
      text.contains('failed host lookup') ||
      text.contains('connection refused') ||
      text.contains('connection closed') ||
      text.contains('connection reset') ||
      text.contains('network is unreachable') ||
      text.contains('no internet') ||
      text.contains('timed out') ||
      text.contains('timeout');
}

/// True when the server permanently rejected the operation: permission
/// denied, duplicate, invalid data, missing referenced record, or any
/// PostgREST-level rejection (`PGRST*`). Never queue these for retry.
bool isPermanentError(Object e) {
  if (isNetworkError(e)) return false;
  final code = _errorCode(e);
  if (code != null) {
    if (_permanentCodes.contains(code)) return true;
    if (code.startsWith('PGRST')) return true;
    // Any other coded Postgrest rejection came from the server, so the
    // same payload will not succeed later either. Statement timeouts
    // and connection-class SQLSTATEs (08xxx) are the exception.
    if (code == '57014' || code.startsWith('08')) return false;
    return true;
  }
  if (e is PostgrestException) return true;
  final text = e.toString().toLowerCase();
  return text.contains('42501') ||
      text.contains('row-level security') ||
      text.contains('23505') ||
      text.contains('duplicate key') ||
      text.contains('23503') ||
      text.contains('foreign key') ||
      text.contains('22p02') ||
      text.contains('23514');
}

/// Maps any thrown error to a plain, user-facing message.
String friendlyError(Object e) {
  if (e is PostgrestException) {
    switch (e.code) {
      case '42501': // insufficient_privilege / RLS denial
      case 'PGRST301':
        return 'You do not have permission to do this.';
      case '23505': // unique_violation
        return 'This record already exists. Check for a duplicate entry.';
      case '23503': // foreign_key_violation
        return 'A linked record is missing or still in use, so this '
            'cannot be saved.';
      case '22P02': // invalid_text_representation
      case '23514': // check_violation
      case '23502': // not_null_violation
      case '22001': // string_data_right_truncation
        return 'Some values are invalid or missing. Please check the '
            'form and try again.';
      case 'PGRST116':
        return 'The record could not be found.';
    }
    if (isNetworkError(e)) {
      return 'No connection. Check your internet and try again.';
    }
    return 'Something went wrong while saving. Please try again.';
  }
  if (e is AuthException) {
    if (isNetworkError(e)) {
      return 'Could not reach the server. Check your connection.';
    }
    final msg = e.message.toLowerCase();
    if (msg.contains('invalid login') ||
        msg.contains('invalid credentials') ||
        msg.contains('invalid email or password')) {
      return 'Incorrect email or password.';
    }
    if (msg.contains('email not confirmed') || msg.contains('not confirmed')) {
      return 'Your email is not confirmed yet. Contact the administrator.';
    }
    if (msg.contains('already registered') || msg.contains('already exists')) {
      return 'An account with this email already exists.';
    }
    if (msg.contains('password')) {
      return 'The password does not meet the requirements.';
    }
    if (msg.contains('rate limit') || msg.contains('too many')) {
      return 'Too many attempts. Please wait a while and try again.';
    }
    return 'Sign-in failed. Please try again.';
  }
  if (isNetworkError(e)) {
    return 'No connection. Check your internet and try again.';
  }
  final text = e.toString().toLowerCase();
  if (text.contains('deactivated')) {
    return 'Your account is deactivated. Contact the administrator.';
  }
  if (text.contains('profile') &&
      (text.contains('missing') || text.contains('not found'))) {
    return 'Your account profile is missing. Contact the administrator.';
  }
  if (text.contains('42501') || text.contains('row-level security')) {
    return 'You do not have permission to do this.';
  }
  if (text.contains('23505') || text.contains('duplicate key')) {
    return 'This record already exists. Check for a duplicate entry.';
  }
  if (text.contains('23503') || text.contains('foreign key')) {
    return 'A linked record is missing or still in use, so this '
        'cannot be saved.';
  }
  if (text.contains('22p02') || text.contains('23514')) {
    return 'Some values are invalid or missing. Please check the '
        'form and try again.';
  }
  // StateError/ArgumentError messages in this codebase are written for
  // users (e.g. "Select a subject"); keep those, strip the prefix.
  if (e is StateError) return e.message;
  if (e is ArgumentError && e.message != null) return '${e.message}';
  return 'Something went wrong. Please try again.';
}
