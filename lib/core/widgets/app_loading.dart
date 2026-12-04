import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

import '../theme/app_theme.dart';
import '../utils/ui_perf.dart';

/// Branded Circle loading mark — Lottie spinner tinted to app primary in asset.
class AppLoadingMark extends StatelessWidget {
  const AppLoadingMark({
    super.key,
    this.message,
    this.compact = false,
  });

  final String? message;
  final bool compact;

  static const _asset = 'assets/lottie/loading.json';

  @override
  Widget build(BuildContext context) {
    final lowEnd = UiPerf.isLowEndLayout(context);
    final size = compact
        ? (lowEnd ? 72.0 : 96.0)
        : (lowEnd ? 110.0 : 140.0);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Isolate Lottie paints so Home/MainShell aren\'t dirtied every frame.
        RepaintBoundary(
          child: SizedBox(
            width: size,
            height: size,
            child: ColorFiltered(
              colorFilter: const ColorFilter.mode(
                AppColors.primary,
                BlendMode.srcIn,
              ),
              child: Lottie.asset(
                _asset,
                fit: BoxFit.contain,
                repeat: true,
                // Composition fps (25) — FrameRate.max was burning GPU.
                frameRate: FrameRate.composition,
                addRepaintBoundary: false,
                errorBuilder: (context, error, stackTrace) {
                  return Center(
                    child: SizedBox(
                      width: compact ? 28 : 36,
                      height: compact ? 28 : 36,
                      child: const CircularProgressIndicator(
                        valueColor:
                            AlwaysStoppedAnimation<Color>(AppColors.primary),
                        strokeWidth: 2.5,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
        if (message != null && message!.trim().isNotEmpty) ...[
          SizedBox(height: compact ? 12 : 16),
          Text(
            message!,
            textAlign: TextAlign.center,
            style: AppTextStyles.bodyMuted,
          ),
        ],
      ],
    );
  }
}

/// Full-screen branded loading (splash / session restore).
class AppLoadingView extends StatefulWidget {
  const AppLoadingView({
    super.key,
    this.message,
    this.backgroundColor,
  });

  final String? message;
  final Color? backgroundColor;

  @override
  State<AppLoadingView> createState() => _AppLoadingViewState();
}

class _AppLoadingViewState extends State<AppLoadingView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animController;
  late final Animation<double> _fade;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    _fade = CurvedAnimation(parent: _animController, curve: Curves.easeOut);
    _animController.forward();
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: widget.backgroundColor ?? AppColors.surface,
      body: ColoredBox(
        color: widget.backgroundColor ?? AppColors.surface,
        child: Center(
          child: FadeTransition(
            opacity: _fade,
            child: AppLoadingMark(message: widget.message),
          ),
        ),
      ),
    );
  }
}

/// Inline / page-level branded loader (replaces bare [CircularProgressIndicator]).
class AppLoadingBody extends StatelessWidget {
  const AppLoadingBody({
    super.key,
    this.message,
    this.compact = true,
  });

  final String? message;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppColors.surface,
      child: Center(
        child: AppLoadingMark(message: message, compact: compact),
      ),
    );
  }
}

/// Dimmed branded overlay while [busy] is true — keeps the underlying screen.
class AppLoadingOverlay extends StatelessWidget {
  const AppLoadingOverlay({
    super.key,
    required this.busy,
    required this.child,
    this.message,
  });

  final bool busy;
  final Widget child;
  final String? message;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        // Keep the real UI in its own layer so Lottie ticks don't repaint it.
        RepaintBoundary(child: child),
        if (busy)
          Positioned.fill(
            child: AbsorbPointer(
              child: ColoredBox(
                color: AppColors.surface.withValues(alpha: 0.88),
                child: Center(
                  child: AppLoadingMark(
                    compact: true,
                    message: message,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Listens to a busy revision and wraps [child] with [AppLoadingOverlay].
class AppBusyGate extends StatelessWidget {
  const AppBusyGate({
    super.key,
    required this.busyListenable,
    required this.isBusy,
    required this.child,
    this.message,
  });

  final ValueNotifier<int> busyListenable;
  final bool Function() isBusy;
  final Widget child;
  final String? message;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: busyListenable,
      builder: (context, _, __) {
        return AppLoadingOverlay(
          busy: isBusy(),
          message: message,
          child: child,
        );
      },
    );
  }
}
