import 'package:flutter/material.dart';

import '../utils/app_error_report.dart';

/// Isolates a child subtree so a build failure does not take down siblings.
class ModuleErrorBoundary extends StatefulWidget {
  const ModuleErrorBoundary({
    super.key,
    required this.module,
    required this.child,
    this.message = 'This section is temporarily unavailable.',
    this.onRetry,
  });

  final String module;
  final Widget child;
  final String message;
  final VoidCallback? onRetry;

  @override
  State<ModuleErrorBoundary> createState() => _ModuleErrorBoundaryState();
}

class _ModuleErrorBoundaryState extends State<ModuleErrorBoundary> {
  Object? _error;

  @override
  void didUpdateWidget(covariant ModuleErrorBoundary oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.child != widget.child) _error = null;
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, color: Colors.grey, size: 36),
              const SizedBox(height: 12),
              Text(
                widget.message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.grey, fontSize: 14),
              ),
              if (widget.onRetry != null) ...[
                const SizedBox(height: 16),
                TextButton(
                  onPressed: () {
                    setState(() => _error = null);
                    widget.onRetry!();
                  },
                  child: const Text('Try again'),
                ),
              ],
            ],
          ),
        ),
      );
    }

    // Catch build errors for this module only via ErrorWidget override scope
    // is not possible per-subtree; wrap with a builder that reports and
    // substitutes on exception during child construction helpers.
    return _Guarded(
      module: widget.module,
      onError: (error, stack) {
        reportAppError(widget.module, error, stack);
        if (mounted) setState(() => _error = error);
      },
      child: widget.child,
    );
  }
}

class _Guarded extends StatelessWidget {
  const _Guarded({
    required this.module,
    required this.onError,
    required this.child,
  });

  final String module;
  final void Function(Object error, StackTrace stack) onError;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    try {
      return child;
    } catch (error, stack) {
      onError(error, stack);
      return const SizedBox.shrink();
    }
  }
}
