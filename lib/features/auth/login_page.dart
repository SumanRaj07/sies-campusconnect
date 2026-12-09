import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../models/models.dart';
import '../../services/auth_service.dart';
import '../../widgets/app_shell.dart';

/// Real login page for SIES CampusConnect.
///
/// Email + password. In demo mode (Supabase not configured) the demo
/// accounts below sign in against the local salted-hash store and a
/// "Demo mode" banner is shown. In Supabase mode the same form signs in
/// through Supabase Auth. No self-registration: students never register
/// themselves; accounts are created by an administrator.
class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _obscurePassword = true;
  String? _error;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _error = null);
    final error = await AuthService.instance.login(
      _emailController.text,
      _passwordController.text,
    );
    if (!mounted) return;
    if (error != null) setState(() => _error = error);
    // On success the router redirect (refreshListenable on AuthService)
    // sends the user to the dashboard.
  }

  void _fillDemoAccount(String email) {
    _emailController.text = email;
    _passwordController.text = 'Demo@1234';
    setState(() => _error = null);
  }

  Future<void> _forgotPassword() async {
    final emailController = TextEditingController(
      text: _emailController.text,
    );
    final newPasswordController = TextEditingController();
    final auth = AuthService.instance;
    final result = await showDialog<String?>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reset password'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: emailController,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: 'Email'),
            ),
            if (auth.isDemoMode) ...[
              const SizedBox(height: 12),
              TextField(
                controller: newPasswordController,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'New password (min 8 characters)',
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Demo mode: there is no email delivery, so set the new '
                'password here.',
                style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
              ),
            ] else
              const SizedBox(height: 8),
            if (!auth.isDemoMode)
              const Text(
                'A password reset link will be emailed to you.',
                style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(null),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () async {
              final email = emailController.text.trim();
              if (email.isEmpty) {
                Navigator.of(context).pop('Enter your email first.');
                return;
              }
              if (auth.isDemoMode) {
                final err = await auth.resetDemoPassword(
                  email,
                  newPasswordController.text,
                );
                if (context.mounted) {
                  Navigator.of(context).pop(
                    err ?? 'Password updated. Sign in with the new password.',
                  );
                }
              } else {
                final err = await auth.requestPasswordReset(email);
                if (context.mounted) {
                  Navigator.of(context).pop(
                    err ?? 'Reset link sent. Check your email.',
                  );
                }
              }
            },
            child: const Text('Reset'),
          ),
        ],
      ),
    );
    if (result != null && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(result)));
    }
  }

  static const List<(String, AppRole)> _demoAccounts = [
    ('principal@demo.sies.edu', AppRole.principal),
    ('admin@demo.sies.edu', AppRole.administrator),
    ('hod@demo.sies.edu', AppRole.hod),
    ('teacher@demo.sies.edu', AppRole.teacher),
    ('student@demo.sies.edu', AppRole.student),
    ('parent@demo.sies.edu', AppRole.parent),
  ];

  @override
  Widget build(BuildContext context) {
    final auth = AuthService.instance;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: AppTheme.pagePadding,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (auth.isDemoMode) const DemoModeBanner(),
                  const SizedBox(height: 24),
                  const Icon(
                    Icons.school,
                    size: 64,
                    color: AppTheme.primary,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'SIES CampusConnect',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineLarge,
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'SIES College of Commerce and Economics, Mumbai',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppTheme.textSecondary),
                  ),
                  const SizedBox(height: 24),
                  AppTheme.card(
                    child: Form(
                      key: _formKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TextFormField(
                            controller: _emailController,
                            keyboardType: TextInputType.emailAddress,
                            decoration: const InputDecoration(
                              labelText: 'Email',
                              prefixIcon: Icon(Icons.email_outlined),
                            ),
                            validator: (v) {
                              if (v == null || v.trim().isEmpty) {
                                return 'Enter your email.';
                              }
                              if (!v.contains('@')) {
                                return 'Enter a valid email.';
                              }
                              return null;
                            },
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _passwordController,
                            obscureText: _obscurePassword,
                            decoration: InputDecoration(
                              labelText: 'Password',
                              prefixIcon: const Icon(Icons.lock_outlined),
                              suffixIcon: IconButton(
                                icon: Icon(
                                  _obscurePassword
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined,
                                ),
                                onPressed: () => setState(
                                  () => _obscurePassword = !_obscurePassword,
                                ),
                              ),
                            ),
                            validator: (v) {
                              if (v == null || v.isEmpty) {
                                return 'Enter your password.';
                              }
                              return null;
                            },
                            onFieldSubmitted: (_) => _submit(),
                          ),
                          if (_error != null) ...[
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: AppTheme.error.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: AppTheme.error.withValues(alpha: 0.4),
                                ),
                              ),
                              child: Text(
                                _error!,
                                style: const TextStyle(color: AppTheme.error),
                              ),
                            ),
                          ],
                          const SizedBox(height: 16),
                          ListenableBuilder(
                            listenable: auth,
                            builder: (context, _) => ElevatedButton(
                              onPressed: auth.isBusy ? null : _submit,
                              child: auth.isBusy
                                  ? const SizedBox(
                                      height: 20,
                                      width: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Text('Sign in'),
                            ),
                          ),
                          TextButton(
                            onPressed: _forgotPassword,
                            child: const Text('Forgot password?'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (auth.isDemoMode) ...[
                    const SizedBox(height: 24),
                    const Text(
                      'Demo accounts (password Demo@1234)',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppTheme.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: [
                        for (final (email, role) in _demoAccounts)
                          OutlinedButton(
                            onPressed: () => _fillDemoAccount(email),
                            child: Text(role.label),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
