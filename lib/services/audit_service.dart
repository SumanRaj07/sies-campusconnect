import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../config/supabase_config.dart';
import '../models/models.dart';
import 'database_service.dart';

/// Approval state of an audited change.
enum AuditApprovalStatus { approved, pending, rejected }

/// Audit log for SIES CampusConnect.
///
/// EVERY important change (create / update / delete / status change /
/// approval / fee or marks change) must go through [logChange] so the
/// Principal Control Center and Reports can show a complete trail.
///
/// In Supabase mode entries are written to the `audit_logs` table. In
/// demo mode they are written to the local demo store (table
/// `audit_logs`) via [DatabaseService].
class AuditService {
  AuditService._();
  static final AuditService instance = AuditService._();

  /// Records one change. [oldValue] / [newValue] are JSON-safe maps (or
  /// plain values) describing the record before and after the change.
  /// Returns the saved audit row id, or null if the write could not be
  /// confirmed (callers must surface that failure, not pretend it logged).
  Future<String?> logChange({
    required User user,
    required String recordType,
    required String recordId,
    required String action,
    dynamic oldValue,
    dynamic newValue,
    String? reason,
    AuditApprovalStatus approvalStatus = AuditApprovalStatus.approved,
  }) async {
    final row = <String, dynamic>{
      'user_id': user.id,
      'user_role': user.role.name,
      'record_type': recordType,
      'record_id': recordId,
      'action': action,
      'old_value': oldValue,
      'new_value': newValue,
      'reason': reason,
      'approval_status': approvalStatus.name,
      'created_at': DateTime.now().toIso8601String(),
    };
    try {
      final saved = await DatabaseService.instance.insert(
        'audit_logs',
        row,
      );
      return saved['id'] as String?;
    } on Exception {
      return null;
    }
  }

  /// Audit entries for one record, newest first.
  Future<List<Map<String, dynamic>>> historyFor(
    String recordType,
    String recordId, {
    int limit = 50,
  }) {
    return DatabaseService.instance.fetchAll(
      'audit_logs',
      equals: {'record_type': recordType, 'record_id': recordId},
      orderBy: 'created_at',
      ascending: false,
      limit: limit,
    );
  }

  /// Audit entries by one user, newest first.
  Future<List<Map<String, dynamic>>> historyByUser(
    String userId, {
    int limit = 50,
  }) {
    return DatabaseService.instance.fetchAll(
      'audit_logs',
      equals: {'user_id': userId},
      orderBy: 'created_at',
      ascending: false,
      limit: limit,
    );
  }

  /// Recent audit entries across the college (Principal / Admin only).
  Future<List<Map<String, dynamic>>> recent({int limit = 100}) {
    return DatabaseService.instance.fetchAll(
      'audit_logs',
      orderBy: 'created_at',
      ascending: false,
      limit: limit,
    );
  }
}

/// Extension point for the admin agent: role-aware RLS policies are
/// enforced in Supabase; this helper only guards the client-side read so
/// a teacher/HOD never requests another department's audit trail.
bool auditVisibleTo(AppRole role) {
  return role == AppRole.principal || role == AppRole.administrator;
}

/// Direct Supabase access for the admin agent ONLY when a raw query is
/// unavoidable — prefer [DatabaseService] / [AuditService].
sb.SupabaseClient? get supabaseClientOrNull =>
    SupabaseConfig.isConfigured ? sb.Supabase.instance.client : null;
