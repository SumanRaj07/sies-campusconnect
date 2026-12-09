import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../widgets/app_shell.dart';

/// Shared placeholder body used by every Phase 1 feature page.
///
/// Feature agents replace the body of their page with the real UI but
/// keep the page class name, file path and route from docs/CONTRACTS.md.
class FeaturePlaceholderPage extends StatelessWidget {
  final String title;
  final String description;

  const FeaturePlaceholderPage({
    super.key,
    required this.title,
    required this.description,
  });

  @override
  Widget build(BuildContext context) {
    return AppShell(
      title: title,
      body: Padding(
        padding: AppTheme.pagePadding,
        child: Center(
          child: AppTheme.card(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.construction_outlined,
                  size: 48,
                  color: AppTheme.textSecondary,
                ),
                const SizedBox(height: 16),
                Text(title, style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                Text(
                  description,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AppTheme.textSecondary),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Coming soon — this module is built in a later phase.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppTheme.textSecondary),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
