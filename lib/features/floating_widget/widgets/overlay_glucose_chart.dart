import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/app_theme.dart';
import '../models/overlay_glucose_data.dart';

/// Capsule bar chart matching Home chart mode.
class OverlayGlucoseChart extends StatefulWidget {
  const OverlayGlucoseChart({
    super.key,
    required this.data,
    this.height = 120,
    this.windowMinutes = 60,
  });

  final OverlayGlucoseData data;
  final double height;
  final int windowMinutes;

  @override
  State<OverlayGlucoseChart> createState() => _OverlayGlucoseChartState();
}

class _OverlayGlucoseChartState extends State<OverlayGlucoseChart> {
  int? _picked;

  @override
  void didUpdateWidget(covariant OverlayGlucoseChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.windowMinutes != widget.windowMinutes ||
        oldWidget.data.history.length != widget.data.history.length) {
      _picked = null;
    }
  }

  List<({DateTime t, double mg})> _points() {
    final now = DateTime.now();
    final cutoff = now.subtract(Duration(minutes: widget.windowMinutes));
    final timed = <({DateTime t, double mg})>[];
    for (final p in widget.data.history) {
      final at = p.at?.toLocal();
      if (at == null || at.isBefore(cutoff)) continue;
      timed.add((t: at, mg: p.mgDl));
    }
    timed.sort((a, b) => a.t.compareTo(b.t));
    return _bucket(timed);
  }

  List<({DateTime t, double mg})> _bucket(
    List<({DateTime t, double mg})> samples, {
    int maxBars = 8,
  }) {
    if (samples.length <= maxBars) return samples;
    final out = <({DateTime t, double mg})>[];
    for (var i = 0; i < maxBars; i++) {
      final start = (i * samples.length / maxBars).floor();
      final end = (((i + 1) * samples.length / maxBars).floor())
          .clamp(start + 1, samples.length);
      out.add(samples[end - 1]);
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final points = _points();
    if (points.isEmpty) {
      return SizedBox(
        height: widget.height,
        child: Center(
          child: Text(
            'No readings in this range',
            style: TextStyle(
              fontSize: 11,
              color: AppColors.textSecondary.withValues(alpha: 0.9),
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );
    }

    final values = points.map((e) => e.mg).toList();
    final times = points.map((e) => e.t).toList();
    final mmol = widget.data.unit.toLowerCase().contains('mmol');
    final focus = (_picked ?? values.length - 1).clamp(0, values.length - 1);
    final focusMg = values[focus];
    final label = mmol
        ? (focusMg / 18.0182).toStringAsFixed(1)
        : focusMg.round().toString();

    return SizedBox(
      height: widget.height,
      width: double.infinity,
      child: LayoutBuilder(
        builder: (context, constraints) {
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (details) {
              final n = values.length;
              if (n == 0) return;
              const leftGutter = 28.0;
              final plotW = constraints.maxWidth - leftGutter - 6;
              if (plotW <= 0) return;
              final slot = plotW / n;
              final i = ((details.localPosition.dx - leftGutter) / slot)
                  .floor()
                  .clamp(0, n - 1);
              setState(() => _picked = i);
            },
            child: CustomPaint(
              painter: _OverlayBarPainter(
                values: values,
                times: times,
                label: label,
                index: focus,
                low: widget.data.targetLow,
                high: widget.data.targetHigh,
                mmol: mmol,
              ),
              child: const SizedBox.expand(),
            ),
          );
        },
      ),
    );
  }
}

class _OverlayBarPainter extends CustomPainter {
  _OverlayBarPainter({
    required this.values,
    required this.times,
    required this.label,
    required this.index,
    required this.low,
    required this.high,
    this.mmol = false,
  });

  final List<double> values;
  final List<DateTime> times;
  final String label;
  final int index;
  final double low;
  final double high;
  final bool mmol;

  static const _accent = AppColors.primary;
  static const _barIdle = Color(0xFFE6E7EA);
  static const _grid = Color(0xFFD8D9DD);
  static const _axis = Color(0xFFAEAEB2);

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty || size.width < 40 || size.height < 40) return;
    const leftGutter = 28.0;
    const bottomGutter = 18.0;
    const topGutter = 28.0;
    final plot = Rect.fromLTWH(
      leftGutter,
      topGutter,
      size.width - leftGutter - 6,
      size.height - topGutter - bottomGutter,
    );

    final dataMin = values.reduce((a, b) => a < b ? a : b);
    final dataMax = values.reduce((a, b) => a > b ? a : b);
    var minV = (dataMin - 20).clamp(40.0, 300.0);
    var maxV = (dataMax + 20).clamp(minV + 40.0, 400.0);
    minV = (minV / 20).floor() * 20.0;
    maxV = (maxV / 20).ceil() * 20.0;
    if (maxV <= minV) maxV = minV + 40;
    final span = maxV - minV;
    double yOf(double v) =>
        plot.bottom - ((v - minV) / span).clamp(0.0, 1.0) * plot.height;

    const ticks = 4;
    final dashPaint = Paint()
      ..color = _grid
      ..strokeWidth = 1;
    for (var i = 0; i <= ticks; i++) {
      final v = maxV - (span * i / ticks);
      final y = yOf(v);
      _drawDashedLine(
        canvas,
        Offset(plot.left, y),
        Offset(plot.right, y),
        dashPaint,
      );
      final axisText =
          mmol ? (v / 18.0182).toStringAsFixed(0) : v.round().toString();
      final tp = TextPainter(
        text: TextSpan(
          text: axisText,
          style: const TextStyle(
            color: _axis,
            fontSize: 9,
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(plot.left - tp.width - 6, y - tp.height / 2));
    }

    final n = values.length;
    final slot = plot.width / n;
    final barW = (slot * 0.55).clamp(8.0, 22.0);
    final focus = index.clamp(0, n - 1);
    const baselinePad = 3.0;

    for (var i = 0; i < n; i++) {
      final v = values[i];
      final cx = plot.left + slot * i + slot / 2;
      final top = yOf(v).clamp(plot.top, plot.bottom - baselinePad - barW);
      final bottom = plot.bottom - baselinePad;
      final radius = barW / 2;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTRB(cx - barW / 2, top, cx + barW / 2, bottom),
        Radius.circular(radius),
      );
      canvas.drawRRect(
        rect,
        Paint()..color = i == focus ? _accent : _barIdle,
      );
    }

    final lastCx = plot.left + slot * focus + slot / 2;
    final lastTop =
        yOf(values[focus]).clamp(plot.top, plot.bottom - baselinePad - barW);
    final tip = TextPainter(
      text: TextSpan(
        text: label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w800,
          height: 1.1,
        ),
      ),
      textDirection: ui.TextDirection.ltr,
    )..layout();
    const tipPadX = 8.0;
    const tipPadY = 5.0;
    final tipW = tip.width + tipPadX * 2;
    final tipH = tip.height + tipPadY * 2;
    final tipLeft = (lastCx - tipW / 2).clamp(2.0, size.width - tipW - 2);
    final tipTop = (lastTop - tipH - 10).clamp(1.0, size.height);
    final tipRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(tipLeft, tipTop, tipW, tipH),
      const Radius.circular(10),
    );
    canvas.drawRRect(tipRect, Paint()..color = _accent);
    final caret = Path()
      ..moveTo(lastCx - 5, tipTop + tipH - 0.5)
      ..lineTo(lastCx, tipTop + tipH + 5)
      ..lineTo(lastCx + 5, tipTop + tipH - 0.5)
      ..close();
    canvas.drawPath(caret, Paint()..color = _accent);
    tip.paint(canvas, Offset(tipLeft + tipPadX, tipTop + tipPadY));

    for (var i = 0; i < n; i++) {
      final text = DateFormat('h:mm').format(times[i]);
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            color: i == focus ? const Color(0xFF1C1C1E) : _axis,
            fontSize: 8,
            fontWeight: i == focus ? FontWeight.w700 : FontWeight.w600,
          ),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout(maxWidth: slot);
      final cx = plot.left + slot * i + slot / 2;
      final x = (cx - tp.width / 2).clamp(0.0, size.width - tp.width);
      tp.paint(canvas, Offset(x, size.height - tp.height));
    }
  }

  void _drawDashedLine(Canvas canvas, Offset a, Offset b, Paint paint) {
    const dash = 3.0;
    const gap = 3.0;
    final total = (b.dx - a.dx).abs();
    var x = a.dx;
    while (x < b.dx) {
      final end = math.min(x + dash, b.dx);
      canvas.drawLine(Offset(x, a.dy), Offset(end, a.dy), paint);
      x += dash + gap;
      if (x >= a.dx + total) break;
    }
  }

  @override
  bool shouldRepaint(covariant _OverlayBarPainter oldDelegate) =>
      oldDelegate.values != values ||
      oldDelegate.times != times ||
      oldDelegate.label != label ||
      oldDelegate.index != index ||
      oldDelegate.low != low ||
      oldDelegate.high != high ||
      oldDelegate.mmol != mmol;
}
