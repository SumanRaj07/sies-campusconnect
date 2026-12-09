import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import 'app_router.dart';
import 'config/supabase_config.dart';
import 'core/theme/app_theme.dart';
import 'providers/providers.dart';
import 'services/auth_service.dart';
import 'services/database_service.dart';
import 'services/notification_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Supabase is initialised only when credentials were passed via
  // --dart-define. Otherwise the app runs in demo mode (local store).
  if (SupabaseConfig.isConfigured) {
    await sb.Supabase.initialize(
      url: SupabaseConfig.url,
      // The --dart-define value is SUPABASE_ANON_KEY; supabase_flutter
      // 2.18 renamed the parameter to publishableKey.
      publishableKey: SupabaseConfig.anonKey,
    );
  }

  await AuthService.instance.init();
  await DatabaseService.instance.init();
  // FCM only activates when google-services.json was bundled; otherwise
  // notifications stay in-app only. Never crashes the startup.
  await NotificationService.instance.init();

  runApp(const ProviderScope(child: CampusConnectApp()));
}

class CampusConnectApp extends ConsumerWidget {
  const CampusConnectApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Rebuild the router when auth state changes so redirects react to
    // login/logout immediately.
    ref.watch(authServiceProvider);
    return MaterialApp.router(
      title: 'SIES CampusConnect',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      routerConfig: buildRouter(),
    );
  }
}
