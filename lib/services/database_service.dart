import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../config/supabase_config.dart';
import '../data/demo_seed.dart';

/// Sync state of the local store against Supabase.
enum SyncStatus { synced, pending, offline }

/// Generates a random UUID (version 4).
///
/// Every table's `id` column is a Postgres `uuid`, so new rows must carry
/// a real UUID — a readable id like `users-1797677391923` is rejected by
/// the database (error 22P02) and nothing saves.
String newUuid() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40; // version 4
  bytes[8] = (bytes[8] & 0x3f) | 0x80; // variant 10xx
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// Data access for SIES CampusConnect.
///
/// * **Supabase mode** — every read/write goes to the Supabase client.
/// * **Demo mode** — reads/writes go to an in-memory store seeded from
///   [DemoSeed] and persisted to SharedPreferences, so demo data survives
///   restarts on the device.
///
/// HARD RULE (both modes): an operation is never reported as saved until
/// the server confirms it. In demo mode a write that cannot be persisted
/// locally is labelled "Pending sync" and [syncStatus] becomes
/// [SyncStatus.pending]; while Supabase is unreachable it becomes
/// [SyncStatus.offline].
///
/// Feature agents: use [fetchAll], [fetchById], [insert], [update] and
/// [delete] — do not touch the Supabase client or SharedPreferences
/// directly. Every important change must ALSO go through
/// [AuditService.logChange].
class DatabaseService extends ChangeNotifier {
  DatabaseService._();
  static final DatabaseService instance = DatabaseService._();

  static const String _kDemoTables = 'db_demo_tables';
  static const String _kPendingOps = 'db_pending_ops';

  Map<String, List<Map<String, dynamic>>> _demoTables = {};
  bool _demoLoaded = false;
  SyncStatus _syncStatus = SyncStatus.synced;
  final StreamController<SyncStatus> _syncController =
      StreamController<SyncStatus>.broadcast();

  SyncStatus get syncStatus => _syncStatus;
  Stream<SyncStatus> get syncStatusStream => _syncController.stream;
  bool get isDemoMode => SupabaseConfig.isDemoMode;

  void _setSyncStatus(SyncStatus status) {
    if (_syncStatus == status) return;
    _syncStatus = status;
    _syncController.add(status);
    notifyListeners();
  }

  Future<void> init() async {
    if (isDemoMode) await _loadDemoTables();
  }

  // ------------------------------------------------------------------
  // Reads
  // ------------------------------------------------------------------

  /// All rows of [table], optionally filtered by exact column matches.
  Future<List<Map<String, dynamic>>> fetchAll(
    String table, {
    Map<String, dynamic>? equals,
    String? orderBy,
    bool ascending = true,
    int? limit,
  }) async {
    if (isDemoMode) {
      await _loadDemoTables();
      var rows = List<Map<String, dynamic>>.from(_demoTables[table] ?? []);
      if (equals != null) {
        for (final entry in equals.entries) {
          rows = rows
              .where((r) => r[entry.key]?.toString() == entry.value.toString())
              .toList();
        }
      }
      if (orderBy != null) {
        rows.sort((a, b) {
          final av = a[orderBy]?.toString() ?? '';
          final bv = b[orderBy]?.toString() ?? '';
          return ascending ? av.compareTo(bv) : bv.compareTo(av);
        });
      }
      if (limit != null && rows.length > limit) {
        rows = rows.sublist(0, limit);
      }
      return rows;
    }
    try {
      var query = sb.Supabase.instance.client.from(table).select();
      if (equals != null) {
        for (final entry in equals.entries) {
          query = query.eq(entry.key, entry.value);
        }
      }
      final res = await query;
      _setSyncStatus(SyncStatus.synced);
      final list = (res as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      if (orderBy != null) {
        list.sort((a, b) {
          final av = a[orderBy]?.toString() ?? '';
          final bv = b[orderBy]?.toString() ?? '';
          return ascending ? av.compareTo(bv) : bv.compareTo(av);
        });
      }
      if (limit != null && list.length > limit) return list.sublist(0, limit);
      return list;
    } on Exception {
      _setSyncStatus(SyncStatus.offline);
      rethrow;
    }
  }

  Future<Map<String, dynamic>?> fetchById(String table, String id) async {
    final rows = await fetchAll(table, equals: {'id': id}, limit: 1);
    return rows.isEmpty ? null : rows.first;
  }

  // ------------------------------------------------------------------
  // Writes — only report success after confirmation.
  // ------------------------------------------------------------------

  /// Inserts [row] and returns the saved row (with server-generated
  /// fields). Throws on failure — callers must treat a throw as "not
  /// saved" and show "Pending sync" instead of success.
  Future<Map<String, dynamic>> insert(
    String table,
    Map<String, dynamic> row,
  ) async {
    final withId = Map<String, dynamic>.from(row)
      ..putIfAbsent('id', () => _newId(table))
      ..putIfAbsent('created_at', () => DateTime.now().toIso8601String());
    if (isDemoMode) {
      await _loadDemoTables();
      _demoTables.putIfAbsent(table, () => []).add(withId);
      final saved = await _persistDemoTables();
      if (!saved) {
        _setSyncStatus(SyncStatus.pending);
        throw StateError('Could not persist locally — marked Pending sync.');
      }
      _setSyncStatus(SyncStatus.synced);
      return withId;
    }
    try {
      final res = await sb.Supabase.instance.client
          .from(table)
          .insert(withId)
          .select()
          .single();
      _setSyncStatus(SyncStatus.synced);
      return Map<String, dynamic>.from(res);
    } on Exception {
      _setSyncStatus(SyncStatus.offline);
      await _queuePendingOp('insert', table, withId);
      rethrow;
    }
  }

  Future<Map<String, dynamic>> update(
    String table,
    String id,
    Map<String, dynamic> changes,
  ) async {
    final withStamp = Map<String, dynamic>.from(changes)
      ..['updated_at'] = DateTime.now().toIso8601String();
    if (isDemoMode) {
      await _loadDemoTables();
      final rows = _demoTables[table] ?? [];
      final index = rows.indexWhere((r) => r['id'] == id);
      if (index == -1) throw StateError('Record $id not found in $table.');
      rows[index] = {...rows[index], ...withStamp};
      final saved = await _persistDemoTables();
      if (!saved) {
        _setSyncStatus(SyncStatus.pending);
        throw StateError('Could not persist locally — marked Pending sync.');
      }
      _setSyncStatus(SyncStatus.synced);
      return rows[index];
    }
    try {
      final res = await sb.Supabase.instance.client
          .from(table)
          .update(withStamp)
          .eq('id', id)
          .select()
          .single();
      _setSyncStatus(SyncStatus.synced);
      return Map<String, dynamic>.from(res);
    } on Exception {
      _setSyncStatus(SyncStatus.offline);
      await _queuePendingOp('update', table, {'id': id, ...withStamp});
      rethrow;
    }
  }

  Future<void> delete(String table, String id) async {
    if (isDemoMode) {
      await _loadDemoTables();
      _demoTables[table]?.removeWhere((r) => r['id'] == id);
      final saved = await _persistDemoTables();
      if (!saved) {
        _setSyncStatus(SyncStatus.pending);
        throw StateError('Could not persist locally — marked Pending sync.');
      }
      _setSyncStatus(SyncStatus.synced);
      return;
    }
    try {
      await sb.Supabase.instance.client.from(table).delete().eq('id', id);
      _setSyncStatus(SyncStatus.synced);
    } on Exception {
      _setSyncStatus(SyncStatus.offline);
      await _queuePendingOp('delete', table, {'id': id});
      rethrow;
    }
  }

  /// Retries queued offline operations against Supabase. Call when
  /// connectivity returns. Returns the number of operations that synced.
  Future<int> retryPendingOps() async {
    if (isDemoMode) return 0;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kPendingOps);
    if (raw == null || raw.isEmpty) {
      _setSyncStatus(SyncStatus.synced);
      return 0;
    }
    final ops = (jsonDecode(raw) as List)
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    var synced = 0;
    final remaining = <Map<String, dynamic>>[];
    for (final op in ops) {
      try {
        final table = op['table'] as String;
        final data = Map<String, dynamic>.from(op['data'] as Map);
        switch (op['op']) {
          case 'insert':
            await sb.Supabase.instance.client.from(table).insert(data);
          case 'update':
            await sb.Supabase.instance.client
                .from(table)
                .update(data)
                .eq('id', data['id'] as String);
          case 'delete':
            await sb.Supabase.instance.client
                .from(table)
                .delete()
                .eq('id', data['id'] as String);
        }
        synced++;
      } on Exception {
        remaining.add(op);
      }
    }
    await prefs.setString(_kPendingOps, jsonEncode(remaining));
    _setSyncStatus(
      remaining.isEmpty ? SyncStatus.synced : SyncStatus.pending,
    );
    return synced;
  }

  // ------------------------------------------------------------------
  // Demo store persistence
  // ------------------------------------------------------------------

  Future<void> _loadDemoTables() async {
    if (_demoLoaded) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kDemoTables);
    if (raw != null && raw.isNotEmpty) {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      _demoTables = decoded.map(
        (k, v) => MapEntry(
          k,
          (v as List)
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList(),
        ),
      );
    } else {
      _demoTables = DemoSeed.tables();
      await _persistDemoTables();
    }
    _demoLoaded = true;
  }

  Future<bool> _persistDemoTables() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return await prefs.setString(_kDemoTables, jsonEncode(_demoTables));
    } on Exception {
      return false;
    }
  }

  Future<void> _queuePendingOp(
    String op,
    String table,
    Map<String, dynamic> data,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kPendingOps);
    final ops = raw == null
        ? <Map<String, dynamic>>[]
        : (jsonDecode(raw) as List)
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
    ops.add({'op': op, 'table': table, 'data': data});
    await prefs.setString(_kPendingOps, jsonEncode(ops));
  }

  String _newId(String table) => newUuid();

  /// Resets the demo store back to the seed data. Demo mode only.
  Future<void> resetDemoData() async {
    if (!isDemoMode) return;
    _demoTables = DemoSeed.tables();
    await _persistDemoTables();
    notifyListeners();
  }
}
