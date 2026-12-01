import '../models/floating_widget_settings.dart';

class OverlayPositionManager {
  const OverlayPositionManager._();

  /// Clamp saved position into the current screen (dp).
  static ({double x, double y}) clamp({
    required double x,
    required double y,
    required double screenW,
    required double screenH,
    required double widgetW,
    required double widgetH,
    double margin = 8,
  }) {
    final maxX = (screenW - widgetW - margin).clamp(margin, screenW);
    final maxY = (screenH - widgetH - margin).clamp(margin, screenH);
    return (
      x: x.clamp(margin, maxX).toDouble(),
      y: y.clamp(margin, maxY).toDouble(),
    );
  }

  static ({double x, double y}) snapToNearestEdge({
    required double x,
    required double y,
    required double screenW,
    required double screenH,
    required double widgetW,
    required double widgetH,
    double margin = 8,
  }) {
    final midX = x + widgetW / 2;
    final snapX = midX < screenW / 2 ? margin : screenW - widgetW - margin;
    final clamped = clamp(
      x: snapX,
      y: y,
      screenW: screenW,
      screenH: screenH,
      widgetW: widgetW,
      widgetH: widgetH,
      margin: margin,
    );
    return clamped;
  }

  static Future<FloatingWidgetSettings> persistPosition(
    FloatingWidgetSettings settings, {
    required double x,
    required double y,
  }) async {
    if (!settings.rememberPosition) return settings;
    final next = settings.copyWith(posX: x, posY: y);
    await next.save();
    return next;
  }
}
