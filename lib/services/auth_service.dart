import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../config/supabase_config.dart';
import '../core/app_errors.dart';
import '../data/demo_seed.dart';
import '../models/models.dart';
import 'database_service.dart';

/// How a role may use a module. `scoped` means access limited to the
/// user's own department (HOD / Teacher) or own child (Parent).
enum AccessLevel { allow, deny, scoped }

/// Authentication + RBAC for SIES CampusConnect.
///
/// Two modes:
/// * **Supabase mode** — when SUPABASE_URL and SUPABASE_ANON_KEY are passed
///   via --dart-define. Real Supabase Auth + the `users` table.
/// * **Demo mode** — when Supabase is NOT configured. Users are stored in
///   SharedPreferences with salted SHA-256 password hashes (never plaintext).
///   The UI shows a "Demo mode" banner. Demo accounts use password
///   `Demo@1234` (see [DemoSeed]).
///
/// There is NO self-registration for students: accounts are created by an
/// administrator (see [Admin] feature agent) or seeded in demo mode.
class AuthService extends ChangeNotifier {
  AuthService._();
  static final AuthService instance = AuthService._();

  static const int maxFailedAttempts = 5;
  static const Duration lockoutDuration = Duration(minutes: 15);
  static const int maxLoginHistoryEntries = 50;

  static const String _kDemoUsers = 'auth_demo_users';
  static const String _kSessionUserId = 'auth_session_user_id';
  static const String _kLoginHistory = 'auth_login_history';
  static const String _kFailedAttempts = 'auth_failed_attempts';

  User? _currentUser;
  bool _initialised = false;
  bool _busy = false;

  User? get currentUser => _currentUser;
  bool get isLoggedIn => _currentUser != null;
  bool get isInitialised => _initialised;
  bool get isBusy => _busy;
  bool get isDemoMode => SupabaseConfig.isDemoMode;
  AppRole? get currentRole => _currentUser?.role;

  // ------------------------------------------------------------------
  // Initialisation / session persistence
  // ------------------------------------------------------------------

  Future<void> init() async {
    if (_initialised) return;
    if (SupabaseConfig.isConfigured) {
      final session = sb.Supabase.instance.client.auth.currentSession;
      if (session != null) {
        await _loadSupabaseUser(session.user.id, session.user.email);
      }
    } else {
      await _seedDemoUsersIfNeeded();
      final prefs = await SharedPreferences.getInstance();
      final userId = prefs.getString(_kSessionUserId);
      if (userId != null) {
        final users = await _readDemoUsers();
        final row = users[userId];
        if (row != null) {
          final userMap = Map<String, dynamic>.from(row['user'] as Map);
          // Unknown role strings are an error, never a silent student.
          if (isKnownRole(userMap['role'])) {
            final user = User.fromJson(userMap);
            if (user.isActive) _currentUser = user;
          }
        }
      }
    }
    _initialised = true;
    notifyListeners();
  }

  /// True when [value] is a recognised role string from the database.
  /// Unknown roles must be treated as an error — never silently
  /// defaulted to student.
  static bool isKnownRole(Object? value) {
    return value is String && AppRole.values.any((r) => r.name == value);
  }

  /// Loads the `users` profile for a signed-in Supabase Auth user.
  /// Returns null on success (and sets [_currentUser]), or a distinct
  /// user-facing error: profile missing, deactivated, unknown role, or
  /// network failure.
  Future<String?> _loadSupabaseUser(String authUserId, [String? email]) async {
    try {
      var row = await sb.Supabase.instance.client
          .from('users')
          .select()
          .eq('id', authUserId)
          .maybeSingle();
      // Seeded demo profiles use fixed ids, while Auth users created in the
      // Supabase dashboard get fresh ids — fall back to the email address
      // so the seeded demo accounts can sign in.
      row ??= email == null
          ? null
          : await sb.Supabase.instance.client
                .from('users')
                .select()
                .eq('email', email.toLowerCase())
                .maybeSingle();
      if (row == null) {
        _currentUser = null;
        return 'Your account profile is missing. Contact the administrator.';
      }
      final userMap = Map<String, dynamic>.from(row);
      if (!isKnownRole(userMap['role'])) {
        _currentUser = null;
        return 'Your account role is not recognised. '
            'Contact the administrator.';
      }
      final user = User.fromJson(userMap);
      if (!user.isActive) {
        _currentUser = null;
        return 'Your account is deactivated. Contact the administrator.';
      }
      _currentUser = user;
      return null;
    } on Exception catch (e) {
      _currentUser = null;
      if (isNetworkError(e)) {
        return 'Could not reach the server. Check your connection.';
      }
      return friendlyError(e);
    }
  }

  // ------------------------------------------------------------------
  // Login / logout
  // ------------------------------------------------------------------

  /// Returns null on success, or an error message to show the user.
  Future<String?> login(String email, String password) async {
    final cleanEmail = email.trim().toLowerCase();
    _setBusy(true);
    try {
      if (await _isLockedOut(cleanEmail)) {
        await _recordLoginAttempt(cleanEmail, false, 'Account locked');
        return 'Too many failed attempts. Try again after 15 minutes.';
      }
      if (SupabaseConfig.isConfigured) {
        return await _loginSupabase(cleanEmail, password);
      }
      return await _loginDemo(cleanEmail, password);
    } finally {
      _setBusy(false);
    }
  }

  Future<String?> _loginSupabase(String email, String password) async {
    try {
      final res = await sb.Supabase.instance.client.auth.signInWithPassword(
        email: email,
        password: password,
      );
      final authUser = res.user;
      if (authUser == null) {
        await _recordLoginAttempt(email, false, 'Invalid credentials');
        await _registerFailedAttempt(email);
        return 'Invalid email or password.';
      }
      final profileError = await _loadSupabaseUser(authUser.id, email);
      if (profileError != null) {
        await _recordLoginAttempt(email, false, profileError);
        // Sign the Auth session back out: no profile, no access. A
        // network failure is not counted as a failed password attempt.
        await logout();
        return profileError;
      }
      await _clearFailedAttempts(email);
      await _recordLoginAttempt(email, true, null);
      await _touchLastLogin();
      await _retryQueuedOps();
      notifyListeners();
      return null;
    } on sb.AuthException catch (e) {
      if (isNetworkError(e)) {
        return 'Could not reach the server. Check your connection.';
      }
      await _recordLoginAttempt(email, false, 'Invalid credentials');
      await _registerFailedAttempt(email);
      return friendlyError(e);
    } on Exception catch (e) {
      if (isNetworkError(e)) {
        return 'Could not reach the server. Check your connection.';
      }
      return friendlyError(e);
    }
  }

  /// Flushes the offline queue after a successful login. Best-effort:
  /// a retry failure must never block signing in.
  Future<void> _retryQueuedOps() async {
    try {
      await DatabaseService.instance.retryPendingOps();
    } on Exception {
      // Queued ops stay queued for the next attempt.
    }
  }

  Future<String?> _loginDemo(String email, String password) async {
    final users = await _readDemoUsers();
    final entry = users.values.cast<Map<String, dynamic>?>().firstWhere(
      (e) => e != null && (e['user'] as Map)['email'] == email,
      orElse: () => null,
    );
    if (entry == null) {
      await _recordLoginAttempt(email, false, 'Unknown email');
      await _registerFailedAttempt(email);
      return 'Invalid email or password.';
    }
    final userMap = Map<String, dynamic>.from(entry['user'] as Map);
    if (!isKnownRole(userMap['role'])) {
      await _recordLoginAttempt(email, false, 'Unknown role');
      return 'Your account role is not recognised. '
          'Contact the administrator.';
    }
    final user = User.fromJson(userMap);
    if (!user.isActive) {
      await _recordLoginAttempt(email, false, 'Account deactivated');
      return 'Your account is deactivated. Contact the administrator.';
    }
    final salt = entry['salt'] as String;
    final hash = _hashPassword(password, salt);
    if (hash != entry['hash']) {
      await _recordLoginAttempt(email, false, 'Wrong password');
      await _registerFailedAttempt(email);
      return 'Invalid email or password.';
    }
    _currentUser = user.copyWith(lastLoginAt: DateTime.now());
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kSessionUserId, user.id);
    await _clearFailedAttempts(email);
    await _recordLoginAttempt(email, true, null);
    notifyListeners();
    return null;
  }

  /// Secure logout: clears the session locally and (in Supabase mode)
  /// signs out server-side.
  Future<void> logout() async {
    _currentUser = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kSessionUserId);
    // Queued offline writes belong to the outgoing user; never replay
    // them under the next account.
    await DatabaseService.instance.clearPendingOps();
    if (SupabaseConfig.isConfigured) {
      try {
        await sb.Supabase.instance.client.auth.signOut();
      } on Exception {
        // Local session is already cleared; a failed server sign-out
        // must not leave the user apparently logged in.
      }
    }
    notifyListeners();
  }

  // ------------------------------------------------------------------
  // Password reset / change password
  // ------------------------------------------------------------------

  /// Demo mode: in-app reset — sets a new password for the demo account
  /// after verifying the email exists. Supabase mode: sends the real
  /// reset email via Supabase Auth.
  Future<String?> requestPasswordReset(String email) async {
    final cleanEmail = email.trim().toLowerCase();
    if (SupabaseConfig.isConfigured) {
      try {
        await sb.Supabase.instance.client.auth.resetPasswordForEmail(
          cleanEmail,
        );
        return null;
      } on Exception catch (e) {
        return 'Could not send the reset email. ${friendlyError(e)}';
      }
    }
    final users = await _readDemoUsers();
    final exists = users.values.any(
      (e) => (e['user'] as Map)['email'] == cleanEmail,
    );
    if (!exists) return 'No account exists for that email.';
    // Demo mode has no email delivery: the in-app reset flow (see
    // [resetDemoPassword]) is used instead. Returning null here means
    // "email recognised — proceed to the in-app reset step".
    return null;
  }

  /// Demo-mode in-app reset: sets [newPassword] for the account.
  /// Only used when Supabase is not configured.
  Future<String?> resetDemoPassword(String email, String newPassword) async {
    if (SupabaseConfig.isConfigured) {
      return 'Use the emailed reset link in Supabase mode.';
    }
    if (newPassword.length < 8) {
      return 'Password must be at least 8 characters.';
    }
    final users = await _readDemoUsers();
    String? key;
    for (final e in users.entries) {
      if ((e.value['user'] as Map)['email'] == email.trim().toLowerCase()) {
        key = e.key;
      }
    }
    if (key == null) return 'No account exists for that email.';
    final salt = _newSalt();
    users[key] = {
      'salt': salt,
      'hash': _hashPassword(newPassword, salt),
      'user': users[key]!['user'],
    };
    await _writeDemoUsers(users);
    return null;
  }

  /// Creates login credentials for a newly created account whose profile
  /// row already exists ([profileId] is the `users` row id, [role] its
  /// role). Used by the admission-approval and teacher/student creation
  /// flows so a new account can actually sign in.
  ///
  /// Demo mode: stores a salted SHA-256 hash in the local demo store
  /// (same scheme as the seeded demo accounts). Returns null on success.
  ///
  /// Supabase mode: returns a guidance message instead of pretending to
  /// work — creating a Supabase Auth user needs the service-role key in
  /// a backend; the anon key cannot do it. Create the Auth user in the
  /// Supabase dashboard (Authentication -> Add user) with the same
  /// email, or via the Admin API with the service-role key. The profile
  /// row already exists and links once the Auth user id matches it.
  Future<String?> createLoginCredentials({
    required String email,
    required String password,
    required AppRole role,
    required String profileId,
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isEmpty || !cleanEmail.contains('@')) {
      return 'Enter a valid email address.';
    }
    if (password.length < 8) {
      return 'Password must be at least 8 characters.';
    }
    if (SupabaseConfig.isConfigured) {
      return 'Supabase Auth user creation needs the service-role key in a '
          'backend and cannot be done from the app. Create the Auth user '
          'in the Supabase dashboard (Authentication -> Add user) with '
          'this email, or use the Admin API with the service-role key. '
          'The profile row already exists.';
    }
    final users = await _readDemoUsers();
    if (users.containsKey(profileId)) {
      return 'This account already has login credentials.';
    }
    if (users.values.any((e) => (e['user'] as Map)['email'] == cleanEmail)) {
      return 'An account with this email already has login credentials.';
    }
    // Build the stored user record from the profile row so the name and
    // department match what the creation flow saved.
    Map<String, dynamic>? profile;
    try {
      profile = await DatabaseService.instance.fetchById('users', profileId);
    } on Exception {
      profile = null;
    }
    final userMap = profile != null
        ? Map<String, dynamic>.from(profile)
        : {
            'id': profileId,
            'email': cleanEmail,
            'full_name': cleanEmail,
            'role': role.name,
            'department_id': null,
            'is_active': true,
            'created_at': DateTime.now().toIso8601String(),
          };
    final salt = _newSalt();
    users[profileId] = {
      'salt': salt,
      'hash': _hashPassword(password, salt),
      'user': userMap,
    };
    await _writeDemoUsers(users);
    return null;
  }

  /// Creation-flow helper around [createLoginCredentials]: when
  /// [password] is null nothing is done and null is returned. In demo
  /// mode a failure throws [StateError] (the profile row already
  /// exists, so the caller reports the error); in Supabase mode the
  /// guidance message is returned so the caller can show it to the
  /// administrator. Returns null when credentials were created.
  static Future<String?> provisionCredentials({
    required String email,
    required String? password,
    required AppRole role,
    required String profileId,
  }) async {
    if (password == null) return null;
    final error = await AuthService.instance.createLoginCredentials(
      email: email,
      password: password,
      role: role,
      profileId: profileId,
    );
    if (error == null) return null;
    if (SupabaseConfig.isDemoMode) throw StateError(error);
    return error;
  }

  /// Change the signed-in user's password.
  Future<String?> changePassword(
    String currentPassword,
    String newPassword,
  ) async {
    if (_currentUser == null) return 'You are not signed in.';
    if (newPassword.length < 8) {
      return 'Password must be at least 8 characters.';
    }
    if (SupabaseConfig.isConfigured) {
      try {
        await sb.Supabase.instance.client.auth.updateUser(
          sb.UserAttributes(password: newPassword),
        );
        return null;
      } on Exception catch (e) {
        return 'Could not change the password. ${friendlyError(e)}';
      }
    }
    final users = await _readDemoUsers();
    final entry = users[_currentUser!.id];
    if (entry == null) return 'Account not found.';
    if (_hashPassword(currentPassword, entry['salt'] as String) !=
        entry['hash']) {
      return 'Current password is incorrect.';
    }
    final salt = _newSalt();
    users[_currentUser!.id] = {
      'salt': salt,
      'hash': _hashPassword(newPassword, salt),
      'user': entry['user'],
    };
    await _writeDemoUsers(users);
    return null;
  }

  // ------------------------------------------------------------------
  // Account activation / deactivation (admin use)
  // ------------------------------------------------------------------

  /// Activates or deactivates an account. Deactivated accounts cannot log
  /// in. In Supabase mode this updates the `users` row; in demo mode the
  /// local store.
  Future<String?> setAccountActive(String userId, bool active) async {
    if (SupabaseConfig.isConfigured) {
      try {
        await sb.Supabase.instance.client
            .from('users')
            .update({'is_active': active})
            .eq('id', userId);
        return null;
      } on Exception catch (e) {
        return 'Could not update the account. ${friendlyError(e)}';
      }
    }
    final users = await _readDemoUsers();
    final entry = users[userId];
    if (entry == null) return 'Account not found.';
    final userMap = Map<String, dynamic>.from(entry['user'] as Map)
      ..['is_active'] = active;
    users[userId] = {
      'salt': entry['salt'],
      'hash': entry['hash'],
      'user': userMap,
    };
    await _writeDemoUsers(users);
    if (_currentUser?.id == userId && !active) await logout();
    return null;
  }

  // ------------------------------------------------------------------
  // Login history + failed-login lockout
  // ------------------------------------------------------------------

  Future<List<LoginHistoryEntry>> loginHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kLoginHistory);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List;
    return list
        .map((e) => LoginHistoryEntry.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<void> _recordLoginAttempt(
    String email,
    bool success,
    String? reason,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final history = await loginHistory();
    history.insert(
      0,
      LoginHistoryEntry(
        email: email,
        at: DateTime.now(),
        success: success,
        reason: reason,
      ),
    );
    final trimmed = history.take(maxLoginHistoryEntries).toList();
    await prefs.setString(
      _kLoginHistory,
      jsonEncode(trimmed.map((e) => e.toJson()).toList()),
    );
  }

  Future<bool> _isLockedOut(String email) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kFailedAttempts);
    if (raw == null) return false;
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final entry = map[email] as Map<String, dynamic>?;
    if (entry == null) return false;
    final lockedUntil = entry['locked_until'] as String?;
    if (lockedUntil == null) return false;
    if (DateTime.now().isBefore(DateTime.parse(lockedUntil))) return true;
    // Lock expired — clear it.
    map.remove(email);
    await prefs.setString(_kFailedAttempts, jsonEncode(map));
    return false;
  }

  Future<void> _registerFailedAttempt(String email) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kFailedAttempts);
    final map = raw == null
        ? <String, dynamic>{}
        : jsonDecode(raw) as Map<String, dynamic>;
    final entry = map[email] as Map<String, dynamic>?;
    final count = ((entry?['count'] as int?) ?? 0) + 1;
    final lockedUntil = count >= maxFailedAttempts
        ? DateTime.now().add(lockoutDuration).toIso8601String()
        : entry?['locked_until'] as String?;
    map[email] = {'count': count, 'locked_until': lockedUntil};
    await prefs.setString(_kFailedAttempts, jsonEncode(map));
  }

  Future<void> _clearFailedAttempts(String email) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kFailedAttempts);
    if (raw == null) return;
    final map = jsonDecode(raw) as Map<String, dynamic>;
    map.remove(email);
    await prefs.setString(_kFailedAttempts, jsonEncode(map));
  }

  // ------------------------------------------------------------------
  // Demo-mode user store (salted SHA-256, never plaintext)
  // ------------------------------------------------------------------

  String _newSalt() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    return base64UrlEncode(bytes);
  }

  String _hashPassword(String password, String salt) {
    return sha256.convert(utf8.encode('$salt::$password')).toString();
  }

  Future<Map<String, dynamic>> _readDemoUsers() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kDemoUsers);
    if (raw == null) return {};
    return jsonDecode(raw) as Map<String, dynamic>;
  }

  Future<void> _writeDemoUsers(Map<String, dynamic> users) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kDemoUsers, jsonEncode(users));
  }

  Future<void> _seedDemoUsersIfNeeded() async {
    final existing = await _readDemoUsers();
    if (existing.isNotEmpty) return;
    final seeded = <String, dynamic>{};
    for (final row in DemoSeed.users()) {
      final salt = _newSalt();
      seeded[row['id'] as String] = {
        'salt': salt,
        'hash': _hashPassword(demoPassword, salt),
        'user': row,
      };
    }
    await _writeDemoUsers(seeded);
  }

  Future<void> _touchLastLogin() async {
    if (_currentUser == null || !SupabaseConfig.isConfigured) return;
    try {
      await sb.Supabase.instance.client
          .from('users')
          .update({'last_login_at': DateTime.now().toIso8601String()})
          .eq('id', _currentUser!.id);
    } on Exception {
      // Non-critical: login already succeeded.
    }
  }

  void _setBusy(bool value) {
    _busy = value;
    notifyListeners();
  }

  // ------------------------------------------------------------------
  // RBAC helpers
  // ------------------------------------------------------------------

  /// Permission matrix: role -> module -> access level.
  /// Mirrors docs/ARCHITECTURE.md. `scoped` = own department / own child.
  static AccessLevel accessLevel(AppRole role, AppModule module) {
    switch (role) {
      case AppRole.principal:
        return AccessLevel.allow;
      case AppRole.administrator:
        // Admin runs operations; the Principal Control Center is
        // principal-only.
        if (module == AppModule.dashboards) return AccessLevel.allow;
        return AccessLevel.allow;
      case AppRole.hod:
        switch (module) {
          case AppModule.dashboards:
          case AppModule.students:
          case AppModule.faculty:
          case AppModule.attendance:
          case AppModule.timetable:
          case AppModule.syllabus:
          case AppModule.notices:
          case AppModule.notes:
          case AppModule.feedback:
          case AppModule.notifications:
          case AppModule.examinations:
          case AppModule.events:
          case AppModule.logbook:
          case AppModule.assignments:
          case AppModule.leave:
          case AppModule.reports:
            return AccessLevel.scoped;
          case AppModule.admissions:
          case AppModule.fees:
            return AccessLevel.scoped;
        }
      case AppRole.teacher:
        switch (module) {
          case AppModule.dashboards:
          case AppModule.attendance:
          case AppModule.timetable:
          case AppModule.syllabus:
          case AppModule.notices:
          case AppModule.notes:
          case AppModule.feedback:
          case AppModule.notifications:
          case AppModule.examinations:
          case AppModule.events:
          case AppModule.logbook:
          case AppModule.assignments:
          case AppModule.leave:
          case AppModule.reports:
            return AccessLevel.scoped;
          case AppModule.students:
            return AccessLevel.scoped;
          case AppModule.admissions:
          case AppModule.faculty:
          case AppModule.fees:
            return AccessLevel.deny;
        }
      case AppRole.student:
        switch (module) {
          case AppModule.dashboards:
          case AppModule.attendance:
          case AppModule.timetable:
          case AppModule.syllabus:
          case AppModule.notices:
          case AppModule.notes:
          case AppModule.feedback:
          case AppModule.notifications:
          case AppModule.examinations:
          case AppModule.events:
          case AppModule.fees:
          case AppModule.assignments:
          case AppModule.leave:
          case AppModule.reports:
            return AccessLevel.scoped;
          case AppModule.admissions:
          case AppModule.students:
          case AppModule.faculty:
          case AppModule.logbook:
            return AccessLevel.deny;
        }
      case AppRole.parent:
        switch (module) {
          case AppModule.dashboards:
          case AppModule.attendance:
          case AppModule.timetable:
          case AppModule.notices:
          case AppModule.notifications:
          case AppModule.examinations:
          case AppModule.fees:
          case AppModule.leave:
          case AppModule.reports:
            return AccessLevel.scoped;
          case AppModule.admissions:
          case AppModule.students:
          case AppModule.faculty:
          case AppModule.syllabus:
          case AppModule.notes:
          case AppModule.feedback:
          case AppModule.events:
          case AppModule.logbook:
          case AppModule.assignments:
            return AccessLevel.deny;
        }
    }
  }

  /// True when [role] may open [module] at all (allow or scoped).
  static bool canAccess(AppRole role, AppModule module) {
    return accessLevel(role, module) != AccessLevel.deny;
  }

  /// True for college staff: principal, administrator, HOD, teacher.
  /// Students and parents are never staff.
  static bool isStaff(AppRole role) {
    return role == AppRole.principal ||
        role == AppRole.administrator ||
        role == AppRole.hod ||
        role == AppRole.teacher;
  }

  /// True for the two roles that manage everything: principal and
  /// administrator. They may perform every write action in every module.
  static bool canManage(AppRole role) {
    return role == AppRole.principal || role == AppRole.administrator;
  }

  /// True when [user] may edit/delete/pin content authored by
  /// [authorId]: principal/administrator always; HOD/teacher only
  /// their own. Students and parents never manage content, even if a
  /// row somehow carries their id as author.
  static bool canManageOwnContent(User user, String? authorId) {
    if (canManage(user.role)) return true;
    return isStaff(user.role) && authorId != null && authorId == user.id;
  }

  /// The department a department-scoped user (HOD/teacher) belongs to.
  /// Throws a clear [StateError] when it is missing: scoping must fail
  /// closed (empty/denied), never fall back to unscoped access.
  static String requireDepartmentId(User user) {
    final deptId = user.departmentId;
    if (deptId == null || deptId.isEmpty) {
      throw StateError(
        'Your account is not assigned to a department. '
        'Contact the administrator.',
      );
    }
    return deptId;
  }

  /// Write-access matrix: may [role] perform write actions in [module]?
  ///
  /// This is the coarse gate for showing create / edit / delete / approve
  /// actions. Finer rules stay in the pages and services:
  /// * Notices and logbook: `true` means "may create their own entries";
  ///   editing or deleting someone else's entry additionally requires
  ///   ownership or [canManage].
  /// * Assignments and examinations: staff create and grade, students
  ///   submit and attempt — both sides count as write here, so pages
  ///   must still pick the right action per role.
  /// * Leave: staff apply and HOD/principal/admin approve; students
  ///   apply; parents are view-only.
  /// * Feedback: students submit; staff only view reports.
  static bool canWrite(AppRole role, AppModule module) {
    if (canManage(role)) return true;
    switch (role) {
      case AppRole.principal:
      case AppRole.administrator:
        return true; // handled by canManage above
      case AppRole.hod:
        // HOD manages their department end to end. Logbook is view-only
        // (teachers write their own), feedback is view-only, and
        // dashboards/notifications have no HOD write action.
        return module != AppModule.dashboards &&
            module != AppModule.notifications &&
            module != AppModule.feedback &&
            module != AppModule.logbook;
      case AppRole.teacher:
        return switch (module) {
          AppModule.attendance ||
          AppModule.assignments ||
          AppModule.syllabus ||
          AppModule.notes ||
          AppModule.notices ||
          AppModule.examinations ||
          AppModule.logbook ||
          AppModule.leave => true,
          _ => false,
        };
      case AppRole.student:
        return switch (module) {
          AppModule.assignments ||
          AppModule.examinations ||
          AppModule.feedback ||
          AppModule.leave => true,
          _ => false,
        };
      case AppRole.parent:
        return false;
    }
  }

  /// True when the role only ever sees its own department's data.
  static bool isDepartmentScoped(AppRole role) {
    return role == AppRole.hod || role == AppRole.teacher;
  }

  /// The [Parent] record linking a parent user to a student, or null.
  /// Feature agents: use this to scope parent views to their own child.
  Future<Parent?> parentOf(String studentId) async {
    if (SupabaseConfig.isConfigured) {
      try {
        final row = await sb.Supabase.instance.client
            .from('parents')
            .select()
            .eq('student_id', studentId)
            .maybeSingle();
        if (row == null) return null;
        return Parent.fromJson(Map<String, dynamic>.from(row));
      } on Exception {
        return null;
      }
    }
    final rows = DemoSeed.parents().where((p) => p['student_id'] == studentId);
    if (rows.isEmpty) return null;
    return Parent.fromJson(rows.first);
  }

  /// The student record linked to a parent user, or null.
  Future<Student?> childOfParent(String parentUserId) async {
    if (SupabaseConfig.isConfigured) {
      try {
        final row = await sb.Supabase.instance.client
            .from('parents')
            .select()
            .eq('user_id', parentUserId)
            .maybeSingle();
        if (row == null) return null;
        final studentRow = await sb.Supabase.instance.client
            .from('students')
            .select()
            .eq('id', row['student_id'] as String)
            .maybeSingle();
        if (studentRow == null) return null;
        return Student.fromJson(Map<String, dynamic>.from(studentRow));
      } on Exception {
        return null;
      }
    }
    final parents = DemoSeed.parents().where(
      (p) => p['user_id'] == parentUserId,
    );
    if (parents.isEmpty) return null;
    final studentId = parents.first['student_id'] as String;
    final students = DemoSeed.students().where((s) => s['id'] == studentId);
    if (students.isEmpty) return null;
    return Student.fromJson(students.first);
  }
}
