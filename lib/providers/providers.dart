import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/audit_service.dart';
import '../services/auth_service.dart';
import '../services/database_service.dart';
import '../services/notification_service.dart';

/// Riverpod providers for SIES CampusConnect.
///
/// Feature agents: read state through these providers — do not create
/// parallel providers for auth, the current user, sync status or
/// notifications. See docs/CONTRACTS.md for the full contract.

/// The singleton [AuthService]. Listenable via [authServiceProvider].
final authServiceProvider = Provider<AuthService>((ref) {
  return AuthService.instance;
});

/// The currently signed-in user, or null. Rebuilds on login/logout:
/// AuthService is a ChangeNotifier, so listen and invalidate instead
/// of caching the first user for the whole session.
final currentUserProvider = Provider((ref) {
  final auth = ref.watch(authServiceProvider);
  void listener() => ref.invalidateSelf();
  auth.addListener(listener);
  ref.onDispose(() => auth.removeListener(listener));
  return auth.currentUser;
});

/// True while a login/logout is in progress.
final authBusyProvider = Provider((ref) {
  final auth = ref.watch(authServiceProvider);
  void listener() => ref.invalidateSelf();
  auth.addListener(listener);
  ref.onDispose(() => auth.removeListener(listener));
  return auth.isBusy;
});

/// The singleton [DatabaseService].
final databaseServiceProvider = Provider<DatabaseService>((ref) {
  return DatabaseService.instance;
});

/// Current sync state: synced / pending / offline.
/// Emits on every change; use [syncStatusStreamProvider] for a live feed.
final syncStatusProvider = Provider((ref) {
  final db = ref.watch(databaseServiceProvider);
  void listener() => ref.invalidateSelf();
  db.addListener(listener);
  ref.onDispose(() => db.removeListener(listener));
  return db.syncStatus;
});

/// Live stream of sync-state changes.
final syncStatusStreamProvider = StreamProvider(
  (ref) => ref.watch(databaseServiceProvider).syncStatusStream,
);

/// The singleton [AuditService].
final auditServiceProvider = Provider<AuditService>((ref) {
  return AuditService.instance;
});

/// The singleton [NotificationService].
final notificationServiceProvider = Provider<NotificationService>((ref) {
  return NotificationService.instance;
});

/// Live stream of notifications arriving while the app is open.
final incomingNotificationsProvider = StreamProvider(
  (ref) => ref.watch(notificationServiceProvider).incoming,
);

/// Whether the app is running in demo mode (Supabase not configured).
final isDemoModeProvider = Provider(
  (ref) => ref.watch(authServiceProvider).isDemoMode,
);
