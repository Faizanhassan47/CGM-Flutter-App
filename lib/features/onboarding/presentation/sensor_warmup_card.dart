import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/constants/app_config.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/ui_perf.dart';
import '../../../core/utils/warmup_trusted_clock.dart';

/// Warm-up card with HH:MM:SS countdown (monotonic — ignores phone clock hacks).
class SensorWarmupCard extends StatefulWidget {
  const SensorWarmupCard({
    required this.endAt,
    this.startedAt,
    this.onFinished,
  });
  final DateTime endAt;
  final DateTime? startedAt;
  final VoidCallback? onFinished;

  @override
  State<SensorWarmupCard> createState() => SensorWarmupCardState();
}

class SensorWarmupCardState extends State<SensorWarmupCard>
    with WidgetsBindingObserver {
  Timer? _tick;
  bool _finishedNotified = false;

  Duration get _totalWarmup {
    if (widget.startedAt != null) {
      final span = widget.endAt.difference(widget.startedAt!);
      if (span.inSeconds > 0) return span;
    }
    return Duration(minutes: AppConfig.sensorWarmupMinutes.clamp(1, 24 * 60));
  }

  Duration get _trustedLeft => WarmupTrustedClock.remaining(
        endsAtUtcFallback: widget.endAt.toUtc(),
      );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(WarmupTrustedClock.prime());
    _startTicker();
  }

  void _startTicker() {
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
      _maybeFinish();
    });
  }

  void _maybeFinish() {
    if (_finishedNotified) return;
    // Monotonic remaining — advancing the phone clock cannot force finish.
    if (_trustedLeft > Duration.zero) return;
    _finishedNotified = true;
    // Defer so parent rebuilds don't fight an in-progress route transition.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.onFinished?.call();
    });
  }

  @override
  void didUpdateWidget(covariant SensorWarmupCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.endAt != widget.endAt) {
      _finishedNotified = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (mounted) setState(() {});
      _startTicker();
      _maybeFinish();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    super.dispose();
  }

  String _fmt(Duration d) {
    final total = d.inSeconds.clamp(0, 99 * 3600);
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    return '${h.toString().padLeft(2, '0')}:'
        '${m.toString().padLeft(2, '0')}:'
        '${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final left = _trustedLeft;
    final startAt = widget.startedAt?.toLocal() ??
        widget.endAt.subtract(_totalWarmup);
    final totalMs = _totalWarmup.inMilliseconds.clamp(1, 24 * 60 * 60 * 1000);
    final remainingFraction =
        (left.inMilliseconds / totalMs).clamp(0.0, 1.0);
    final readyAt = DateFormat.jm().format(
      DateTime.now().add(left).toLocal(),
    );
    final startedLabel = DateFormat.jm().format(startAt);
    final lowEnd = UiPerf.isLowEndLayout(context);

    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(20, lowEnd ? 18 : 22, 20, lowEnd ? 18 : 22),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: AppColors.primaryBorder.withValues(alpha: 0.65),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Sensor warm-up',
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 6),
          const Row(
            children: [
              Icon(Icons.bluetooth_connected_rounded,
                  size: 16, color: AppColors.success),
              SizedBox(width: 6),
              Text(
                'Connected',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.success,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Text(
            'Your sensor is preparing for glucose monitoring.',
            style: TextStyle(
              fontSize: 14,
              height: 1.4,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          SizedBox(height: lowEnd ? 16 : 20),
          Center(
            child: SizedBox(
              width: lowEnd ? 180 : 210,
              height: lowEnd ? 180 : 210,
              child: CustomPaint(
                painter: WarmupRingPainter(
                  progress: remainingFraction.toDouble(),
                  trackColor: AppColors.primaryBorder.withValues(alpha: 0.35),
                  progressColor: AppColors.primary,
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _fmt(left),
                        style: TextStyle(
                          fontSize: lowEnd ? 30 : 36,
                          height: 1,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                          letterSpacing: -1.2,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'remaining',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          SizedBox(height: lowEnd ? 14 : 18),
          Text(
            'Started $startedLabel · Ready at $readyAt',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'Sensor status',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Warming up',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: AppColors.primary,
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'Glucose reading',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            '-- mg/dL',
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
              letterSpacing: -0.4,
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Use a blood glucose meter if you need to check your glucose during warm-up.',
            style: TextStyle(
              fontSize: 12.5,
              height: 1.4,
              fontWeight: FontWeight.w600,
              color: AppTheme.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class WarmupRingPainter extends CustomPainter {
  WarmupRingPainter({
    required this.progress,
    required this.trackColor,
    required this.progressColor,
  });

  final double progress;
  final Color trackColor;
  final Color progressColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final stroke = size.shortestSide * 0.08;
    final radius = (size.shortestSide - stroke) / 2;
    const start = -math.pi / 2;

    final track = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;

    final arc = Paint()
      ..color = progressColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(center, radius, track);
    final sweep = (math.pi * 2) * progress.clamp(0.0, 1.0);
    if (sweep > 0.001) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        start,
        sweep,
        false,
        arc,
      );
    }
  }

  @override
  bool shouldRepaint(covariant WarmupRingPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.progressColor != progressColor ||
        oldDelegate.trackColor != trackColor;
  }
}