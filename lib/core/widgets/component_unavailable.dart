import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../utils/app_navigation.dart';

/// Fallback UI when a widget/module crashes — Reload routes to Home.
class ComponentUnavailableView extends StatelessWidget {
  const ComponentUnavailableView({
    super.key,
    this.message = 'This component is temporarily unavailable.',
    this.onReload,
  });

  final String message;
  final VoidCallback? onReload;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.background,
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.error_outline,
                  color: Colors.grey,
                  size: 40,
                ),
                const SizedBox(height: 12),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.grey,
                    fontSize: 14,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: onReload ?? AppNavigation.goHome,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Reload'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primaryPurple,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 22,
                      vertical: 12,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
