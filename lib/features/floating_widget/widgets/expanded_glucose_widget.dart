import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/app_theme.dart';
import '../models/floating_widget_settings.dart';
import '../models/overlay_glucose_data.dart';
import 'overlay_glucose_chart.dart';

class ExpandedGlucoseWidget extends StatefulWidget {
  const ExpandedGlucoseWidget({
    super.key,
    required this.data,
    required this.settings,
    required this.onCollapse,
    required this.onOpenApp,
    required this.onChartRangeChanged,
  });

  final OverlayGlucoseData data;
  final FloatingWidgetSettings settings;
  final VoidCallback onCollapse;
  final VoidCallback onOpenApp;
  final ValueChanged<int> onChartRangeChanged;

  @override
  State<ExpandedGlucoseWidget> createState() => _ExpandedGlucoseWidgetState();
}

class _ExpandedGlucoseWidgetState extends State<ExpandedGlucoseWidget> {
  static const _ranges = <int>[10, 30, 60];
  late int _chartMinutes;

  @override
  void initState() {
    super.initState();
    _chartMinutes = _normalize(widget.settings.chartMinutes);
  }

  @override
  void didUpdateWidget(covariant ExpandedGlucoseWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = _normalize(widget.settings.chartMinutes);
    if (next != _normalize(oldWidget.settings.chartMinutes) &&
        next != _chartMinutes) {
      _chartMinutes = next;
    }
  }

  int _normalize(int minutes) {
    if (_ranges.contains(minutes)) return minutes;
    return 60;
  }

  void _selectRange(int minutes) {
    if (minutes == _chartMinutes) return;
    setState(() => _chartMinutes = minutes);
    widget.onChartRangeChanged(minutes);
  }

  String _rangeLabel(int minutes) {
    switch (minutes) {
      case 10:
        return '10m';
      case 30:
        return '30m';
      default:
        return '1h';
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final settings = widget.settings;
    final accent = data.hasReading && data.fresh
        ? data.statusColor()
        : AppColors.primaryDark;
    final timeLabel = _timeLabel(data);

    return Material(
      color: Colors.transparent,
      child: SizedBox.expand(
        child: Container(
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.surfaceBorder, width: 1.2),
            boxShadow: [
              BoxShadow(
                color: AppColors.primary.withValues(alpha: 0.18),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                decoration: const BoxDecoration(
                  color: AppColors.primarySoft,
                  borderRadius: BorderRadius.vertical(
                    top: Radius.circular(20),
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: AppColors.primary,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      alignment: Alignment.center,
                      child: const Text(
                        'C',
                        style: TextStyle(
                          color: AppColors.surface,
                          fontWeight: FontWeight.w800,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Circle CGM',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                          color: AppColors.textPrimary,
                          fontFamily: 'Manrope',
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                      tooltip: 'Collapse',
                      onPressed: widget.onCollapse,
                      icon: const Icon(Icons.unfold_less_rounded, size: 20),
                      color: AppColors.textSecondary,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (data.warmingUp) ...[
                        Text(
                          'Warming up',
                          style: TextStyle(
                            fontSize: 28,
                            height: 1.1,
                            fontWeight: FontWeight.w800,
                            color: accent,
                            fontFamily: 'Manrope',
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'No readings until the 2-hour calibration finishes.',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                            height: 1.35,
                          ),
                        ),
                      ] else ...[
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                data.hasReading
                                    ? (data.displayValue ?? '—')
                                    : '—',
                                style: TextStyle(
                                  fontSize: 36,
                                  height: 1,
                                  fontWeight: FontWeight.w800,
                                  color: accent,
                                  fontFamily: 'Manrope',
                                ),
                              ),
                              const SizedBox(width: 6),
                              Padding(
                                padding: const EdgeInsets.only(bottom: 5),
                                child: Text(
                                  data.unit,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ),
                              if (settings.showTrendArrow) ...[
                                const SizedBox(width: 6),
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: Text(
                                    data.trend.arrow,
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w700,
                                      color: accent,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          data.statusLabel,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: accent,
                          ),
                        ),
                        if (settings.showLastUpdateTime || !data.fresh) ...[
                          const SizedBox(height: 2),
                          Text(
                            timeLabel,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ],
                      if (settings.showConnectionStatus ||
                          data.connection !=
                              OverlayConnectionStatus.connected) ...[
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Icon(
                              data.connection ==
                                      OverlayConnectionStatus.connected
                                  ? Icons.sensors_rounded
                                  : Icons.sensors_off_rounded,
                              size: 14,
                              color: data.connection ==
                                      OverlayConnectionStatus.connected
                                  ? AppColors.success
                                  : AppColors.textSecondary,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                data.warmingUp
                                    ? 'Sensor warming up'
                                    : data.connection ==
                                            OverlayConnectionStatus.connected
                                        ? 'Sensor connected'
                                        : data.connection ==
                                                OverlayConnectionStatus
                                                    .reconnecting
                                            ? 'Sensor reconnecting'
                                            : 'Sensor disconnected',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (settings.showMiniChart && !data.warmingUp) ...[
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            for (final minutes in _ranges) ...[
                              if (minutes != _ranges.first)
                                const SizedBox(width: 6),
                              Expanded(
                                child: _RangeChip(
                                  label: _rangeLabel(minutes),
                                  selected: _chartMinutes == minutes,
                                  onTap: () => _selectRange(minutes),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 8),
                        OverlayGlucoseChart(
                          data: data,
                          height: 128,
                          windowMinutes: _chartMinutes,
                        ),
                      ],
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        height: 36,
                        child: FilledButton(
                          onPressed: widget.onOpenApp,
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.primary,
                            foregroundColor: AppColors.surface,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18),
                            ),
                          ),
                          child: const Text(
                            'Open Circle',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _timeLabel(OverlayGlucoseData data) {
    final at = data.measuredAt?.toLocal();
    if (at == null) return 'No timestamp';
    final age = DateTime.now().difference(at).abs();
    final clock = DateFormat.Hm().format(at);
    if (age.inMinutes < 1) return 'Just now · $clock';
    if (age.inMinutes < 60) return '${age.inMinutes} min ago · $clock';
    return '${age.inHours}h ago · $clock';
  }
}

class _RangeChip extends StatelessWidget {
  const _RangeChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? AppColors.primary : AppColors.primarySoft,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: SizedBox(
          height: 28,
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: selected ? AppColors.surface : AppColors.textSecondary,
                fontFamily: 'Manrope',
              ),
            ),
          ),
        ),
      ),
    );
  }
}
