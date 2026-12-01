import 'package:flutter/material.dart';

import '../../../core/app_theme.dart';
import '../models/floating_widget_settings.dart';
import '../models/overlay_glucose_data.dart';

/// Compact bubble — app brand colors only: value, trend, unit.
class CompactGlucoseWidget extends StatelessWidget {
  const CompactGlucoseWidget({
    super.key,
    required this.data,
    required this.settings,
    required this.onTap,
  });

  final OverlayGlucoseData data;
  final FloatingWidgetSettings settings;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = _bubbleColor(data);
    final size = settings.compactLogicalSize().toDouble();
    final valueSize = size <= 84 ? 22.0 : (size <= 96 ? 24.0 : 28.0);
    final unitSize = size <= 84 ? 9.0 : 10.0;
    final trendSize = size <= 84 ? 13.0 : 15.0;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(22),
          boxShadow: [
            BoxShadow(
              color: bg.withValues(alpha: 0.35),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: size - 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (data.warmingUp) ...[
                  Text(
                    'Warm',
                    style: TextStyle(
                      color: AppColors.surface,
                      fontWeight: FontWeight.w800,
                      fontSize: valueSize * 0.72,
                      height: 1,
                      fontFamily: 'Manrope',
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'up',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppColors.surface.withValues(alpha: 0.92),
                      fontWeight: FontWeight.w600,
                      fontSize: unitSize,
                      height: 1.1,
                      fontFamily: 'Manrope',
                    ),
                  ),
                ] else ...[
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Text(
                        data.hasReading ? (data.displayValue ?? '—') : '—',
                        style: TextStyle(
                          color: AppColors.surface,
                          fontWeight: FontWeight.w800,
                          fontSize: valueSize,
                          height: 1,
                          fontFamily: 'Manrope',
                        ),
                      ),
                      if (settings.showTrendArrow) ...[
                        const SizedBox(width: 2),
                        Text(
                          data.trend.arrow,
                          style: TextStyle(
                            color: AppColors.surface,
                            fontWeight: FontWeight.w700,
                            fontSize: trendSize,
                            height: 1,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    data.hasReading ? data.unit : '—',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppColors.surface.withValues(alpha: 0.92),
                      fontWeight: FontWeight.w600,
                      fontSize: unitSize,
                      height: 1.1,
                      fontFamily: 'Manrope',
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Only app palette colors — primary / danger / warning / muted primary.
  Color _bubbleColor(OverlayGlucoseData data) {
    if (!data.hasReading ||
        data.warmingUp ||
        data.connection == OverlayConnectionStatus.disconnected) {
      return AppColors.primaryDark;
    }
    if (!data.fresh) return AppColors.accentDark;
    switch (data.range) {
      case OverlayGlucoseRange.urgentLow:
        return AppColors.dangerDark;
      case OverlayGlucoseRange.low:
        return AppColors.danger;
      case OverlayGlucoseRange.high:
        return AppColors.warning;
      case OverlayGlucoseRange.urgentHigh:
        return AppColors.primaryDark;
      case OverlayGlucoseRange.inRange:
      case OverlayGlucoseRange.none:
        return AppColors.primary;
    }
  }
}
