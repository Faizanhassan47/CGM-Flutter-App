import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';

class LiveGauge extends StatelessWidget {
  const LiveGauge({
    required this.mg,
    required this.text,
    required this.unit,
    required this.low,
    required this.high,
    required this.trend,
  });
  final double mg;
  final String text;
  final String unit;
  final double low;
  final double high;
  final int trend;

  @override
  Widget build(BuildContext context) {
    final color = mg < low || mg > high ? AppColors.danger : AppColors.success;
    final arrow = trend > 0
        ? Icons.trending_up_rounded
        : trend < 0
        ? Icons.trending_down_rounded
        : Icons.trending_flat_rounded;
    return CustomPaint(
      painter: GaugePainter(mg: mg),
      child: Center(
        child: Container(
          width: 118,
          height: 118,
          decoration: const BoxDecoration(
            color: AppColors.surface,
            shape: BoxShape.circle,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(arrow, color: color, size: 22),
              Text(
                text,
                style: TextStyle(
                  fontSize: 40,
                  height: 1,
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
              Text(
                unit,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class GaugePainter extends CustomPainter {
  GaugePainter({required this.mg});
  final double mg;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2 + 8);
    final radius = math.min(size.width, size.height) / 2 - 8;
    const start = math.pi * 0.85;
    const sweep = math.pi * 1.3;
    final track = Paint()
      ..color = AppColors.primarySoft
      ..style = PaintingStyle.stroke
      ..strokeWidth = 16
      ..strokeCap = StrokeCap.round;
    final arc = Paint()
      ..color = AppColors.primary
      ..style = PaintingStyle.stroke
      ..strokeWidth = 16
      ..strokeCap = StrokeCap.round;
    final rect = Rect.fromCircle(center: center, radius: radius);
    canvas.drawArc(rect, start, sweep, false, track);
    final t = ((mg - 40) / 260).clamp(0.0, 1.0);
    canvas.drawArc(rect, start, sweep * t, false, arc);
  }

  @override
  bool shouldRepaint(covariant GaugePainter oldDelegate) =>
      oldDelegate.mg != mg;
}