/// Supabase configuration.
///
/// Credentials are NEVER hardcoded and NEVER stored in a file. They are
/// passed at build/run time with --dart-define:
///
///   flutter run --dart-define=SUPABASE_URL=`https://<project>.supabase.co` \
///               --dart-define=SUPABASE_ANON_KEY=`<anon-key>`
///
/// When either value is missing the app runs in DEMO MODE: all data lives
/// in the local demo store (SharedPreferences) and the UI shows a
/// "Demo mode" banner. See [AuthService] and [DatabaseService].
class SupabaseConfig {
  SupabaseConfig._();

  static const String url = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: '',
  );
  static const String anonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue: '',
  );

  /// True only when both values were supplied via --dart-define.
  static bool get isConfigured => url.isNotEmpty && anonKey.isNotEmpty;

  /// True when the app must run against the local demo store.
  static bool get isDemoMode => !isConfigured;
}
