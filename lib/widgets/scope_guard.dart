import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/auth_service.dart';

/// Shown instead of an unscoped list when an HOD/teacher account has no
/// department assigned (fail-closed scoping).
const String noDepartmentMessage =
    'Your account has no department assigned — contact the administrator.';

/// True when [user] is department-scoped (HOD/teacher) but has no
/// department, so scoped modules must fail closed.
bool lacksDepartment(User? user) =>
    user != null &&
    AuthService.isDepartmentScoped(user.role) &&
    (user.departmentId == null || user.departmentId!.isEmpty);

/// Full-page fail-closed message for department-scoped users with no
/// department assigned.
class NoDepartmentView extends StatelessWidget {
  const NoDepartmentView({super.key});

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Padding(
        padding: EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.domain_disabled_outlined, size: 48),
            SizedBox(height: 12),
            Text(noDepartmentMessage, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}

/// Returns [value] only when it appears exactly once in [values];
/// otherwise null, so a DropdownButtonFormField never gets a stale or
/// duplicated initialValue (which throws in debug / crashes in release).
T? safeDropdownValue<T>(T? value, Iterable<T?> values) {
  if (value == null) return null;
  var count = 0;
  for (final v in values) {
    if (v == value) count++;
  }
  return count == 1 ? value : null;
}

/// Clamps [date] into the [first]..[last] range a date picker accepts,
/// so initialDate never falls outside firstDate/lastDate.
DateTime clampPickerDate(DateTime date, DateTime first, DateTime last) {
  if (date.isBefore(first)) return first;
  if (date.isAfter(last)) return last;
  return date;
}

/// Partial-save dialog for account creation: the profile record was
/// created but the sign-in (auth) account was not. [onRetry] re-attempts
/// only the sign-in setup and returns null on success or a message to
/// show if it still cannot be done.
Future<void> showPartialSaveDialog(
  BuildContext context, {
  required String guidance,
  required Future<String?> Function() onRetry,
}) async {
  var message = guidance;
  while (true) {
    if (!context.mounted) return;
    final retry = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Profile created — sign-in not set up'),
        content: Text(
          'The profile record was saved, but the sign-in account could '
          'not be created, so this person cannot log in yet.\n\n$message',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Do it later'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Retry sign-in setup'),
          ),
        ],
      ),
    );
    if (retry != true) return;
    final error = await onRetry();
    if (error == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Sign-in account is now set up.')),
        );
      }
      return;
    }
    message = error;
  }
}
