import 'package:flutter/material.dart';

import '../utils/app_error_report.dart';
import '../utils/app_navigation.dart';
import 'component_unavailable.dart';

/// Isolates a child subtree so a build failure does not take down siblings.
class ModuleErrorBoundary extends StatefulWidget {
  const ModuleErrorBoundary({
    super.key,
    required this.module,
    required this.child,
    this.message = 'This component is temporarily unavailable.',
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

  void _reloadHome() {
    setState(() => _error = null);
    widget.onRetry?.call();
    AppNavigation.goHome();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return ComponentUnavailableView(
        message: widget.message,
        onReload: _reloadHome,
      );
    }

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
