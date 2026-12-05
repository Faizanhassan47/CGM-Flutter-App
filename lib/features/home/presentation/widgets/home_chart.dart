import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cgm_sdk/cgm_sdk.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/ui_perf.dart';
import '../../../../core/widgets/app_loading.dart';
import '../../../wellness/presentation/daily_activities_screen.dart';
import '../../data/home_repository.dart';
import '../../../../state/app_controller.dart';
import 'live_gauge.dart';

class ChartTab {
  const ChartTab({
    required this.id,
    required this.label,
    required this.span,
    required this.fetchHours,
  });
  final int id;
  final String label;
  final Duration span;
  /// Hours sent to history API (0 = live / local only).
  final int fetchHours;
}

class HomeChart extends StatefulWidget {
  const HomeChart({
    required this.samples,
    this.latest,
    required this.low,
    required this.high,
    required this.mmol,
    required this.connected,
    required this.onConnect,
    required this.api,
    this.bleLive = false,
    this.warming = false,
    this.sensorActiveSince,
  });
  final List<GlucoseSample> samples;
  final GlucoseSample? latest;
  final double low;
  final double high;
  final bool mmol;
  final bool connected;
  /// True only when BLE is actually connected (not "reconnecting" hold).
  final bool bleLive;
  final bool warming;
  /// Sensor session start — used with history age to unlock chart tabs.
  final DateTime? sensorActiveSince;
  final VoidCallback onConnect;
  final dynamic api;

  @override
  State<HomeChart> createState() => HomeChartState();
}

class HomeChartState extends State<HomeChart>
    with SingleTickerProviderStateMixin {
  int range = 0;
  int? picked;
  /// false = gauge (Live) / line spark; true = line trend of readings.
  bool _barMode = false;
  List<DateTime> marks = [];
  String? _pointsCacheKey;
  List<GlucoseSample> _cachedPoints = const [];
  List<GlucoseSample> _serverSamples = const [];
  String? _serverKey;
  bool _loadingServer = false;
  Timer? _unlockTimer;
  int _lastSeenGraphTabCount = 0;

  Duration get _sensorAge {
    final since = widget.sensorActiveSince;
    if (since == null) return Duration.zero;
    final age = DateTime.now().difference(since);
    return age.isNegative ? Duration.zero : age;
  }

  /// Tabs unlock only after the sensor has been active that long.
  List<ChartTab> get _availableTabs {
    if (!widget.connected || widget.sensorActiveSince == null) {
      return const [];
    }
    final age = _sensorAge;
    final tabs = <ChartTab>[
      const ChartTab(
        id: 0,
        label: 'Live',
        span: Duration.zero,
        fetchHours: 0,
      ),
    ];
    if (age >= const Duration(minutes: 10)) {
      tabs.add(
        const ChartTab(
          id: 1,
          label: '10m',
          span: Duration(minutes: 10),
          fetchHours: 1,
        ),
      );
    }
    if (age >= const Duration(minutes: 30)) {
      tabs.add(
        const ChartTab(
          id: 2,
          label: '30m',
          span: Duration(minutes: 30),
          fetchHours: 1,
        ),
      );
    }
    if (age >= const Duration(hours: 1)) {
      tabs.add(
        const ChartTab(
          id: 3,
          label: '1h',
          span: Duration(hours: 1),
          fetchHours: 1,
        ),
      );
    }
    if (age >= const Duration(hours: 6)) {
      tabs.add(
        const ChartTab(
          id: 4,
          label: '6h',
          span: Duration(hours: 6),
          fetchHours: 6,
        ),
      );
    }
    if (age >= const Duration(hours: 12)) {
      tabs.add(
        const ChartTab(
          id: 5,
          label: '12h',
          span: Duration(hours: 12),
          fetchHours: 12,
        ),
      );
    }
    return tabs;
  }

  static const _allGraphTabs = <ChartTab>[
    ChartTab(
      id: 1,
      label: '10m',
      span: Duration(minutes: 10),
      fetchHours: 1,
    ),
    ChartTab(
      id: 2,
      label: '30m',
      span: Duration(minutes: 30),
      fetchHours: 1,
    ),
    ChartTab(
      id: 3,
      label: '1h',
      span: Duration(hours: 1),
      fetchHours: 1,
    ),
    ChartTab(
      id: 4,
      label: '6h',
      span: Duration(hours: 6),
      fetchHours: 6,
    ),
    ChartTab(
      id: 5,
      label: '12h',
      span: Duration(hours: 12),
      fetchHours: 12,
    ),
  ];

  /// Graph tabs stay available after disconnect/restart so prior readings can
  /// still be reviewed from local DB / server history.
  List<ChartTab> get _graphTabs => _allGraphTabs;

  /// Prefer stored same-day history over the current BLE session length so a
  /// reconnect at 10am still unlocks 6h/12h when 12am—6am readings exist.
  Duration get _unlockAge {
    final sensor = _sensorAge;
    final history = _historyCoverageAge;
    return history > sensor ? history : sensor;
  }

  bool _graphTabUnlocked(ChartTab tab) {
    if (tab.id == 1) return true; // 10m always available in graph mode
    final age = _unlockAge;
    if (tab.id == 2) return age >= const Duration(minutes: 30);
    if (tab.id == 3) return age >= const Duration(hours: 1);
    if (tab.id == 4) return age >= const Duration(hours: 6);
    if (tab.id == 5) return age >= const Duration(hours: 12);
    return false;
  }

  /// How far back local+server samples reach (for unlocking tabs offline).
  Duration get _historyCoverageAge {
    final pool = <GlucoseSample>[
      ...widget.samples,
      ..._serverSamples,
    ];
    DateTime? oldest;
    final now = DateTime.now();
    for (final s in pool) {
      if (s.value == null) continue;
      final at = s.measuredAt.toLocal();
      if (oldest == null || at.isBefore(oldest)) oldest = at;
    }
    if (oldest == null) return Duration.zero;
    final age = now.difference(oldest);
    return age.isNegative ? Duration.zero : age;
  }

  /// Unlocked graph ranges only (for selection fallbacks).
  List<ChartTab> get _unlockedGraphTabs =>
      _graphTabs.where(_graphTabUnlocked).toList(growable: false);

  ChartTab get _currentTab {
    if (_barMode) {
      final unlocked = _unlockedGraphTabs;
      for (final t in unlocked) {
        if (t.id == range) return t;
      }
      // Default graph window is always 10m.
      return unlocked.isNotEmpty
          ? unlocked.first
          : _allGraphTabs.first;
    }
    final tabs = _availableTabs;
    for (final t in tabs) {
      if (t.id == range) return t;
    }
    return tabs.isEmpty
        ? const ChartTab(
            id: 0,
            label: 'Live',
            span: Duration.zero,
            fetchHours: 0,
          )
        : tabs.first;
  }

  Duration get _span => _currentTab.span;
  int get _hours => _currentTab.fetchHours;

  late final AnimationController _draw;

  @override
  void initState() {
    super.initState();
    final reduceMotion = WidgetsBinding
        .instance
        .platformDispatcher
        .accessibilityFeatures
        .disableAnimations;
    _draw = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: reduceMotion ? 0 : 280),
    );
    if (reduceMotion) {
      _draw.value = 1;
    } else {
      _draw.forward();
    }
    _loadMarks();
    _lastSeenGraphTabCount = _unlockedGraphTabs.length;
    // Re-evaluate unlocked tabs as sensor age crosses 10m / 1h / 6h.
    _unlockTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted) return;
      final tabs = _barMode ? _unlockedGraphTabs : _availableTabs;
      // Only rebuild when the selected range is invalid or a new tab unlocks.
      if (tabs.every((t) => t.id != range)) {
        setState(() {
          range = tabs.isEmpty ? (_barMode ? 1 : 0) : tabs.first.id;
          picked = null;
        });
        return;
      }
      if (_barMode && tabs.length != _lastSeenGraphTabCount) {
        _lastSeenGraphTabCount = tabs.length;
        setState(() {});
      }
    });
    // Never fetch from build() — that caused wrong-build-scope crashes.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _ensureLiveServerFallback();
    });
  }

  @override
  void didUpdateWidget(covariant HomeChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    final hadLocal = oldWidget.samples.any((s) => s.value != null);
    final hasLocal = widget.samples.any((s) => s.value != null);
    final lostLink = oldWidget.connected && !widget.connected;
    if ((hadLocal && !hasLocal) || lostLink) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (lostLink || _barMode) {
          _serverKey = null;
          unawaited(_loadServerRange(forLive: !_barMode || range == 0));
        } else {
          _ensureLiveServerFallback();
        }
      });
    }
  }

  void _ensureLiveServerFallback() {
    if (_loadingServer) return;
    // Chart mode / disconnected: always hydrate so restart still shows
    // previous readings from the server/DB for today / selected window.
    if (_barMode || !widget.connected) {
      if (_serverKey == null ||
          (_barMode && range > 0 && (_serverKey?.startsWith('live') ?? false))) {
        unawaited(_loadServerRange(forLive: range == 0 || !_barMode));
      }
      return;
    }
    if (range != 0) return;
    if (_serverKey == 'live6h') return;
    final hasLocal = widget.samples.any((s) => s.value != null);
    if (hasLocal) return;
    unawaited(_loadServerRange(forLive: true));
  }

  int get _hoursSinceLocalMidnight {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day);
    return now.difference(start).inHours.clamp(1, 24) + 1;
  }

  Future<void> _loadServerRange({bool forLive = false}) async {
    // Prefer the selected tab window; always pull at least since local midnight
    // so same-day readings survive disconnect / reconnect / app reopen.
    var hours = forLive ? 12 : _hours;
    if (!forLive && hours <= 0) return;
    final dayHours = _hoursSinceLocalMidnight;
    if (hours < dayHours) hours = dayHours;
    if (hours < 12 && (_barMode || !widget.connected)) hours = 12;
    if (hours > 24) hours = 24;
    final key = forLive ? 'live12h' : 'r$range-h$hours';
    if (_serverKey == key || _loadingServer) return;

    // Seed from Home dashboard (same visit) so we don't always re-fetch history.
    final dashRows = HomeRepository.instance.cached?.historyRows;
    if (dashRows != null && dashRows.isNotEmpty && _serverSamples.isEmpty) {
      final seeded = <GlucoseSample>[];
      for (final row in dashRows) {
        final sample = AppController.sampleFromServerRow(row);
        if (sample != null) seeded.add(sample);
      }
      seeded.sort((a, b) => a.measuredAt.compareTo(b.measuredAt));
      if (seeded.isNotEmpty) {
        _serverSamples = seeded;
        _serverKey = key;
        _pointsCacheKey = null;
        if (mounted) setState(() {});
        // Live window: dashboard page is enough. Chart range tabs may still
        // page denser history when the selected key differs.
        if (forLive) return;
      }
    }

    _loadingServer = true;
    if (mounted) setState(() {});
    try {
      final mapped = <GlucoseSample>[];
      var pageNum = 1;
      var hasMore = true;
      // API hard-caps pageSize at 250 — page through a full day of samples.
      while (hasMore && pageNum <= 8) {
        final page = await widget.api.getGlucoseHistory(
          hours: hours,
          page: pageNum,
          pageSize: 250,
        );
        final rawItems = page['items'];
        if (rawItems is List) {
          for (final row in rawItems) {
            if (row is! Map) continue;
            final sample = AppController.sampleFromServerRow(
              Map<String, dynamic>.from(row),
            );
            if (sample != null) mapped.add(sample);
          }
        }
        hasMore = page['hasMore'] == true;
        pageNum++;
        if (rawItems is! List || rawItems.isEmpty) break;
      }
      mapped.sort((a, b) => a.measuredAt.compareTo(b.measuredAt));
      if (!mounted) return;
      setState(() {
        _serverSamples = mapped;
        _serverKey = key;
        _pointsCacheKey = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _serverSamples = const [];
        _serverKey = key;
        _pointsCacheKey = null;
      });
    } finally {
      _loadingServer = false;
      if (mounted) setState(() {});
    }
  }

  List<GlucoseSample> _pointsForRange(BuildContext context) {
    // Merge local SDK/DB buffer with server hydrate so chart mode still works
    // after restart or sensor disconnect.
    final merged = <String, GlucoseSample>{};
    void take(GlucoseSample s) {
      if (s.value == null) return;
      final key = '${s.wearId}:${s.seq}:${s.measuredAt.toIso8601String()}';
      merged[key] = s;
    }
    for (final s in widget.samples) {
      take(s);
    }
    for (final s in _serverSamples) {
      take(s);
    }
    final source = merged.values.toList()
      ..sort((a, b) => a.measuredAt.compareTo(b.measuredAt));
    final last = source.isEmpty ? null : source.last;
    final live = widget.latest;
    final key =
        '$range|$_barMode|${source.length}|${last?.seq}|${last?.wearId}|${live?.seq}|${live?.value}|${widget.connected}|$_serverKey|${widget.sensorActiveSince}';
    if (_pointsCacheKey == key) return _cachedPoints;
    // Live gauge uses a short window; chart tabs use their span. When
    // disconnected in chart mode with no span, fall back to "today".
    final cutoff = range == 0
        ? DateTime.now().subtract(
            _barMode
                ? Duration(hours: _hoursSinceLocalMidnight)
                : const Duration(minutes: 15),
          )
        : DateTime.now().subtract(_span);
    final raw = <GlucoseSample>[];
    for (var i = source.length - 1; i >= 0; i--) {
      final s = source[i];
      if (!s.measuredAt.isAfter(cutoff)) break;
      if (s.value != null) raw.add(s);
    }
    _cachedPoints = UiPerf.downsample(
      raw.reversed.toList(),
      maxPoints: UiPerf.chartMaxPoints(context),
    );
    _pointsCacheKey = key;
    return _cachedPoints;
  }

  Future<void> _loadMarks() async {
    final from = DateTime.now()
        .toUtc()
        .subtract(const Duration(hours: 24))
        .toIso8601String();
    final found = <DateTime>[];
    try {
      // Prefer Home dashboard cache for today's meals when present.
      Map<String, dynamic>? today =
          HomeRepository.instance.cached?.wellnessToday;
      today ??= await widget.api.getWellnessToday(startUtc: from) as Map<String, dynamic>?;
      for (final item in (today?['meals'] as List?) ?? const []) {
        final at = DateTime.tryParse(
          '${item['occurredAtUtc'] ?? ''}',
        )?.toLocal();
        if (at != null) found.add(at);
      }
    } catch (_) {}
    try {
      final activities = await widget.api.getActivities(from: from);
      for (final item in activities) {
        if (item is! Map) continue;
        final at = DateTime.tryParse(
          '${item['occurredAtUtc'] ?? ''}',
        )?.toLocal();
        if (at != null) found.add(at);
      }
    } catch (_) {}
    if (mounted) setState(() => marks = found);
  }

  Future<void> _noteSheet() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => DailyActivitiesScreen(api: widget.api)),
    );
    if (mounted) _loadMarks();
  }

  @override
  void dispose() {
    _unlockTimer?.cancel();
    _draw.dispose();
    super.dispose();
  }

  void _select(int item) {
    final allowed = _barMode
        ? _unlockedGraphTabs.any((t) => t.id == item)
        : _availableTabs.any((t) => t.id == item);
    if (!allowed) return;
    setState(() {
      range = item;
      picked = null;
      _serverKey = null;
      _pointsCacheKey = null;
    });
    if (UiPerf.skipDecorativeMotion(context)) {
      _draw.value = 1;
    } else {
      _draw.forward(from: 0);
    }
    if (item > 0 || _barMode || !widget.connected) {
      unawaited(_loadServerRange());
    }
  }

  void _pick(double dx, double width, int count) {
    if (count < 2 || width <= 8) return;
    // Bar chart leaves room for the Y-axis gutter on the left.
    final left = _barMode ? 36.0 : 4.0;
    final usable = (width - left - 8).clamp(1.0, width);
    final t = ((dx - left) / usable).clamp(0.0, 1.0);
    setState(() => picked = (t * (count - 1)).round());
  }

  double _toMg(GlucoseSample s) {
    final v = s.value!;
    return v > 30 ? v : v * 18.0182;
  }

  /// Downsample dense history so the line trend stays smooth and readable.
  List<GlucoseSample> _bucketForTrend(
    List<GlucoseSample> samples, {
    int maxPoints = 48,
  }) {
    if (samples.length <= maxPoints) return samples;
    final out = <GlucoseSample>[];
    for (var i = 0; i < maxPoints; i++) {
      final start = (i * samples.length / maxPoints).floor();
      final end = (((i + 1) * samples.length / maxPoints).floor())
          .clamp(start + 1, samples.length);
      out.add(samples[end - 1]);
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final tabs = _barMode ? _unlockedGraphTabs : _availableTabs;
    if (_barMode) {
      if (range == 0 || tabs.every((t) => t.id != range)) {
        range = 1; // default graph tab
      }
    } else if (tabs.isNotEmpty && tabs.every((t) => t.id != range)) {
      range = tabs.first.id;
    }
    final rawPoints = widget.warming ? const <GlucoseSample>[] : _pointsForRange(context);
    final points = _barMode ? _bucketForTrend(rawPoints) : rawPoints;
    final values = points.map(_toMg).toList();
    final times = points.map((s) => s.measuredAt).toList();
    String shown(double mg) =>
        widget.mmol ? (mg / 18.0182).toStringAsFixed(1) : mg.round().toString();
    // Live tip matches Home card (5â€‘min cadence / reload via homeDisplayedLatest).
    // Never show a live reading while the 2-hour warmup timer is active.
    final liveSample = widget.warming
        ? null
        : (range == 0 && widget.latest?.value != null
            ? widget.latest!
            : (points.isNotEmpty ? points.last : null));
    final liveMg = liveSample == null ? null : _toMg(liveSample);
    final focus = values.isEmpty
        ? 0
        : (picked ?? values.length - 1).clamp(0, values.length - 1);
    final focusLabel = values.isEmpty
        ? ''
        : _barMode
        ? shown(values[focus])
        : '${shown(values[focus])}\n${DateFormat('h:mm a').format(times[focus])}';
    final delta = values.length < 2 ? 0.0 : values.last - values.first;
    final trend = delta.abs() < 8 ? 0 : delta.sign.toInt();
    Widget chartToggle() {
      Widget chip({
        required IconData icon,
        required String tip,
        required bool selected,
        required VoidCallback onTap,
      }) {
        return Tooltip(
          message: tip,
          child: Material(
            color: selected ? AppColors.primary : AppColors.primarySoft,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Icon(
                  icon,
                  size: 18,
                  color: selected ? Colors.white : AppColors.primary,
                ),
              ),
            ),
          ),
        );
      }

      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          chip(
            icon: Icons.speed_rounded,
            tip: 'Live gauge / line',
            selected: !_barMode,
            onTap: () {
              if (_barMode) {
                setState(() {
                  _barMode = false;
                  range = 0;
                  picked = null;
                  _pointsCacheKey = null;
                });
              }
            },
          ),
          const SizedBox(width: 6),
          chip(
            icon: Icons.show_chart_rounded,
            tip: 'Line trend — all readings',
            selected: _barMode,
            onTap: () {
              if (!_barMode) {
                setState(() {
                  _barMode = true;
                  // Always open graph on 10m; longer tabs unlock over time.
                  range = 1;
                  picked = null;
                  _pointsCacheKey = null;
                  _serverKey = null; // force reload for this window
                });
                if (UiPerf.skipDecorativeMotion(context)) {
                  _draw.value = 1;
                } else {
                  _draw.forward(from: 0);
                }
                unawaited(_loadServerRange());
              }
            },
          ),
        ],
      );
    }

    Widget softRangeTabs() {
      // Always show 10m / 30m / 1h / 6h; locked ranges stay visible but muted.
      final items = _graphTabs;
      if (items.isEmpty) return const SizedBox.shrink();
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: const Color(0xFFF0F1F3),
          borderRadius: BorderRadius.circular(24),
        ),
        child: Row(
          children: [
            for (final tab in items)
              Expanded(
                child: Builder(
                  builder: (context) {
                    final unlocked = _graphTabUnlocked(tab);
                    final selected = range == tab.id && unlocked;
                    return GestureDetector(
                      onTap: unlocked
                          ? () => _select(tab.id)
                          : () {
                              final need = tab.id == 2
                                  ? '30 minutes'
                                  : tab.id == 3
                                  ? '1 hour'
                                  : tab.id == 4
                                  ? '6 hours'
                                  : '12 hours';
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Available after $need of readings (today or this session)',
                                  ),
                                  behavior: SnackBarBehavior.floating,
                                  duration: const Duration(seconds: 2),
                                ),
                              );
                            },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOut,
                        margin: const EdgeInsets.symmetric(horizontal: 1),
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        decoration: BoxDecoration(
                          color: selected ? Colors.white : Colors.transparent,
                          borderRadius: BorderRadius.circular(20),
                          boxShadow: selected
                              ? [
                                  BoxShadow(
                                    color:
                                        Colors.black.withValues(alpha: 0.07),
                                    blurRadius: 6,
                                    offset: const Offset(0, 2),
                                  ),
                                ]
                              : null,
                        ),
                        child: Text(
                          tab.label,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight:
                                selected ? FontWeight.w800 : FontWeight.w600,
                            color: selected
                                ? const Color(0xFF1C1C1E)
                                : unlocked
                                ? const Color(0xFF8E8E93)
                                : const Color(0xFFC7C7CC),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      );
    }

    Widget paintChart(double progress, BoxConstraints constraints) {
      final painter = _barMode
          ? TrendLinePainter(
              values: values,
              times: times,
              label: focusLabel,
              index: focus,
              low: widget.low,
              high: widget.high,
              progress: progress,
              mmol: widget.mmol,
            )
          : SparkPainter(
              values: values,
              times: times,
              label: focusLabel,
              index: focus,
              low: widget.low,
              high: widget.high,
              marks: marks,
              progress: progress,
            );
      return GestureDetector(
        onTapDown: (details) => _pick(
          details.localPosition.dx,
          constraints.maxWidth,
          values.length,
        ),
        child: CustomPaint(
          painter: painter,
          child: const SizedBox.expand(),
        ),
      );
    }

    final showTrendPlot = _barMode && values.isNotEmpty;
    final showLinePlot = !_barMode && range != 0 && values.length >= 2;
    final showGauge = !_barMode && range == 0 && liveMg != null;

    return Container(
      padding: EdgeInsets.fromLTRB(14, 14, 14, _barMode ? 14 : 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(22),
        border: _barMode ? null : Border.all(color: AppColors.surfaceBorder),
        boxShadow: _barMode
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.06),
                  blurRadius: 18,
                  offset: const Offset(0, 8),
                ),
              ]
            : null,
      ),
      child: Stack(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_barMode) ...[
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Glucose trend',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    chartToggle(),
                  ],
                ),
                if (_graphTabs.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  softRangeTabs(),
                ],
              ] else
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.bleLive ? 'Live readings' : 'Last reading',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    chartToggle(),
                  ],
                ),
              const SizedBox(height: 12),
              SizedBox(
                height: values.isNotEmpty || liveMg != null ? 250 : 190,
                child: showTrendPlot
                    ? LayoutBuilder(
                        builder: (context, constraints) {
                          return UiPerf.skipDecorativeMotion(context)
                              ? paintChart(1.0, constraints)
                              : AnimatedBuilder(
                                  animation: _draw,
                                  builder: (_, __) => paintChart(
                                    Curves.easeOutCubic.transform(_draw.value),
                                    constraints,
                                  ),
                                );
                        },
                      )
                    : (!widget.connected && !_barMode)
                    ? GestureDetector(
                        onTap: widget.onConnect,
                        child: const Center(
                          child: Padding(
                            padding: EdgeInsets.symmetric(horizontal: 24),
                            child: Text(
                              'Device is not connected. Connect your device to see live glucose readings.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: AppColors.danger,
                                fontWeight: FontWeight.w700,
                                height: 1.35,
                              ),
                            ),
                          ),
                        ),
                      )
                    : showGauge
                    ? GestureDetector(
                        onTap: _noteSheet,
                        child: LiveGauge(
                          mg: liveMg!,
                          text: shown(liveMg),
                          unit: widget.mmol ? 'mmol/L' : 'mg/dL',
                          low: widget.low,
                          high: widget.high,
                          trend: trend,
                        ),
                      )
                    : showLinePlot
                    ? LayoutBuilder(
                        builder: (context, constraints) {
                          return UiPerf.skipDecorativeMotion(context)
                              ? paintChart(1.0, constraints)
                              : AnimatedBuilder(
                                  animation: _draw,
                                  builder: (_, __) => paintChart(
                                    Curves.easeOutCubic.transform(_draw.value),
                                    constraints,
                                  ),
                                );
                        },
                      )
                    : Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Text(
                            widget.warming
                                ? 'Sensor is warming up. Live readings will appear after the 2-hour calibration.'
                                : !widget.connected
                                ? (_barMode
                                    ? (_loadingServer
                                        ? 'Loading today\'s readings...'
                                        : 'No saved readings in this time range yet.')
                                    : 'Device is not connected. Connect your device to see live glucose readings.')
                                : _barMode
                                ? (_loadingServer
                                    ? 'Loading today\'s readings...'
                                    : 'No readings yet for this time range')
                                : range == 0
                                ? 'Collecting live glucose readings'
                                : 'Collecting ${_currentTab.label} trend...',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: widget.warming
                                  ? AppColors.primary
                                  : !widget.connected
                                  ? AppColors.danger
                                  : AppColors.textSecondary,
                              fontWeight: widget.warming || !widget.connected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              height: 1.35,
                            ),
                          ),
                        ),
                      ),
              ),
            ],
          ),
          if (_loadingServer)
            Positioned.fill(
              child: ColoredBox(
                color: AppColors.surface.withValues(alpha: 0.78),
                child: const Center(
                  child: AppLoadingMark(compact: true, message: 'Loading...'),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class TrendLinePainter extends CustomPainter {
  TrendLinePainter({
    required this.values,
    required this.times,
    required this.label,
    required this.index,
    required this.progress,
    required this.low,
    required this.high,
    this.mmol = false,
  });
  final List<double> values;
  final List<DateTime> times;
  final String label;
  final int index;
  final double progress;
  final double low;
  final double high;
  final bool mmol;

  static const _accent = AppColors.primary;
  static const _grid = Color(0xFFD8D9DD);
  static const _axis = Color(0xFFAEAEB2);

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty || size.width < 40 || size.height < 40) return;
    const leftGutter = 36.0;
    const bottomGutter = 26.0;
    const topGutter = 36.0;
    final plot = Rect.fromLTWH(
      leftGutter,
      topGutter,
      size.width - leftGutter - 8,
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
    double xOf(int i) => values.length == 1
        ? plot.center.dx
        : plot.left + plot.width * i / (values.length - 1);

    const ticks = 5;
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
      final axisText = mmol
          ? (v / 18.0182).toStringAsFixed(0)
          : v.round().toString();
      final tp = TextPainter(
        text: TextSpan(
          text: axisText,
          style: const TextStyle(
            color: _axis,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(plot.left - tp.width - 8, y - tp.height / 2));
    }

    // Target range band.
    final bandTop = yOf(high).clamp(plot.top, plot.bottom);
    final bandBottom = yOf(low).clamp(plot.top, plot.bottom);
    canvas.drawRect(
      Rect.fromLTRB(
        plot.left,
        math.min(bandTop, bandBottom),
        plot.right,
        math.max(bandTop, bandBottom),
      ),
      Paint()..color = AppColors.success.withValues(alpha: 0.12),
    );

    final n = values.length;
    final focus = index.clamp(0, n - 1);
    final points = <Offset>[
      for (var i = 0; i < n; i++) Offset(xOf(i), yOf(values[i])),
    ];

    final linePath = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < points.length; i++) {
      linePath.lineTo(points[i].dx, points[i].dy);
    }
    final metrics = linePath.computeMetrics().toList();
    final drawn = metrics.isEmpty
        ? linePath
        : metrics.first.extractPath(
            0,
            metrics.first.length * progress.clamp(0.0, 1.0),
          );

    // Soft fill under the visible line.
    if (points.length >= 2) {
      final fill = Path.from(drawn)
        ..lineTo(points[focus].dx, plot.bottom)
        ..lineTo(points.first.dx, plot.bottom)
        ..close();
      canvas.drawPath(
        fill,
        Paint()
          ..shader = ui.Gradient.linear(
            Offset(plot.left, plot.top),
            Offset(plot.left, plot.bottom),
            [
              _accent.withValues(alpha: 0.22),
              _accent.withValues(alpha: 0.02),
            ],
          ),
      );
    }

    canvas.drawPath(
      drawn,
      Paint()
        ..color = _accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.8
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    final focusPt = points[focus];
    canvas.drawLine(
      Offset(focusPt.dx, focusPt.dy),
      Offset(focusPt.dx, plot.bottom),
      Paint()
        ..color = _grid
        ..strokeWidth = 1,
    );
    canvas.drawCircle(focusPt, 5.5, Paint()..color = _accent);
    canvas.drawCircle(focusPt, 2.4, Paint()..color = Colors.white);

    final tip = TextPainter(
      text: TextSpan(
        text: label.isEmpty ? values[focus].round().toString() : label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 13,
          fontWeight: FontWeight.w800,
          height: 1.1,
        ),
      ),
      textDirection: ui.TextDirection.ltr,
    )..layout();
    const tipPadX = 12.0;
    const tipPadY = 7.0;
    final tipW = tip.width + tipPadX * 2;
    final tipH = tip.height + tipPadY * 2;
    final tipLeft = (focusPt.dx - tipW / 2).clamp(4.0, size.width - tipW - 4);
    final tipTop = (focusPt.dy - tipH - 14).clamp(2.0, size.height);
    final tipRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(tipLeft, tipTop, tipW, tipH),
      const Radius.circular(12),
    );
    canvas.drawRRect(tipRect, Paint()..color = _accent);
    final caret = Path()
      ..moveTo(focusPt.dx - 6, tipTop + tipH - 0.5)
      ..lineTo(focusPt.dx, tipTop + tipH + 7)
      ..lineTo(focusPt.dx + 6, tipTop + tipH - 0.5)
      ..close();
    canvas.drawPath(caret, Paint()..color = _accent);
    tip.paint(canvas, Offset(tipLeft + tipPadX, tipTop + tipPadY));

    final labelCount = math.min(5, n);
    for (var i = 0; i < labelCount; i++) {
      final idx = labelCount == 1
          ? 0
          : ((n - 1) * i / (labelCount - 1)).round();
      final text = _xLabel(times[idx], times);
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            color: idx == focus ? const Color(0xFF1C1C1E) : _axis,
            fontSize: 11,
            fontWeight: idx == focus ? FontWeight.w700 : FontWeight.w600,
          ),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout();
      final x = (xOf(idx) - tp.width / 2).clamp(0.0, size.width - tp.width);
      tp.paint(canvas, Offset(x, size.height - tp.height));
    }
  }

  String _xLabel(DateTime t, List<DateTime> all) {
    if (all.length >= 2) {
      final span = all.last.difference(all.first).abs();
      if (span >= const Duration(days: 1)) {
        return DateFormat('E').format(t).substring(0, 1);
      }
    }
    return DateFormat('h:mm').format(t);
  }

  void _drawDashedLine(Canvas canvas, Offset a, Offset b, Paint paint) {
    const dash = 4.0;
    const gap = 4.0;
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
  bool shouldRepaint(covariant TrendLinePainter oldDelegate) =>
      oldDelegate.values != values ||
      oldDelegate.label != label ||
      oldDelegate.index != index ||
      oldDelegate.progress != progress ||
      oldDelegate.low != low ||
      oldDelegate.high != high ||
      oldDelegate.mmol != mmol;
}

class SparkPainter extends CustomPainter {
  SparkPainter({
    required this.values,
    required this.times,
    required this.label,
    required this.index,
    required this.progress,
    required this.low,
    required this.high,
    required this.marks,
  });
  final List<double> values;
  final List<DateTime> times;
  final String label;
  final int index;
  final double progress;
  final double low;
  final double high;
  final List<DateTime> marks;
  static const line = AppColors.primary;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2 || size.width < 40 || size.height < 40) return;
    const bottomGutter = 22.0;
    final plot = Rect.fromLTWH(
      4,
      28,
      size.width - 8,
      size.height - 28 - bottomGutter,
    );
    final minV = values.reduce((a, b) => a < b ? a : b) - 12;
    final maxV = values.reduce((a, b) => a > b ? a : b) + 18;
    final span = (maxV - minV).abs() < 1 ? 1.0 : (maxV - minV);
    double yOf(double v) => plot.bottom - ((v - minV) / span) * plot.height;
    double xOf(int i) => plot.left + plot.width * i / (values.length - 1);
    final bandTop = yOf(high).clamp(plot.top, plot.bottom);
    final bandBottom = yOf(low).clamp(plot.top, plot.bottom);
    canvas.drawRect(
      Rect.fromLTRB(plot.left, bandTop, plot.right, bandBottom),
      Paint()..color = AppColors.success.withValues(alpha: 0.14),
    );

    final path = Path();
    final points = <Offset>[];
    for (var i = 0; i < values.length; i++) {
      final p = Offset(xOf(i), yOf(values[i]));
      points.add(p);
      if (i == 0) {
        path.moveTo(p.dx, p.dy);
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    final metrics = path.computeMetrics().toList();
    final drawn = metrics.isEmpty
        ? path
        : metrics.first.extractPath(
            0,
            metrics.first.length * progress.clamp(0, 1),
          );
    canvas.drawPath(
      drawn,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.8
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    final last = points[index.clamp(0, points.length - 1)];
    canvas.drawLine(
      Offset(last.dx, last.dy),
      Offset(last.dx, plot.bottom),
      Paint()
        ..color = AppColors.surfaceBorder
        ..strokeWidth = 1,
    );
    canvas.drawCircle(last, 5, Paint()..color = AppColors.primary);
    canvas.drawCircle(last, 2.2, Paint()..color = AppColors.surface);
    for (final mark in marks) {
      var nearest = 0;
      var best = 1 << 30;
      for (var i = 0; i < times.length; i++) {
        final gap = times[i].difference(mark).inMinutes.abs();
        if (gap < best) {
          best = gap;
          nearest = i;
        }
      }
      if (best > 30) continue;
      canvas.drawCircle(
        points[nearest].translate(0, -12),
        5,
        Paint()..color = AppColors.primary,
      );
    }

    final badge = TextPainter(
      text: TextSpan(
        children: [
          for (final line in label.split('\n'))
            TextSpan(
              text: line == label.split('\n').first ? '$line\n' : line,
              style: line == label.split('\n').first
                  ? const TextStyle(
                      fontSize: 15,
                      height: 1.1,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                    )
                  : const TextStyle(
                      fontSize: 11,
                      height: 1.2,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSecondary,
                    ),
            ),
        ],
      ),
      textAlign: TextAlign.center,
      textDirection: ui.TextDirection.ltr,
    )..layout();
    final maxX = size.width - badge.width;
    final maxY = (last.dy - badge.height - 8).clamp(0.0, size.height);
    badge.paint(
      canvas,
      Offset(
        maxX <= 0 ? 0 : (last.dx - badge.width / 2).clamp(0.0, maxX),
        maxY,
      ),
    );

    for (var i = 0; i < 5; i++) {
      final index = ((values.length - 1) * i / 4).round();
      final tp = TextPainter(
        text: TextSpan(
          text: DateFormat('h:mm').format(times[index]),
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 11),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout();
      final limit = size.width - tp.width;
      final x = limit <= 0
          ? 0.0
          : (xOf(index) - tp.width / 2).clamp(0.0, limit);
      tp.paint(canvas, Offset(x, size.height - tp.height));
    }
  }

  @override
  bool shouldRepaint(covariant SparkPainter oldDelegate) =>
      oldDelegate.values != values ||
      oldDelegate.label != label ||
      oldDelegate.index != index ||
      oldDelegate.marks.length != marks.length ||
      oldDelegate.progress != progress;
}