import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:cgm_sdk/cgm_sdk.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../api/pages/history.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/app_error_report.dart';
import '../../../core/utils/ui_perf.dart';
import '../../../state/app_controller.dart';
import '../../../core/widgets/app_loading.dart';
import '../../../core/widgets/page_top_bar.dart';
import '../../home/domain/glucose_statistics.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({
    super.key,
    required this.controller,
    this.isActive = true,
    this.activeTabListenable,
    this.tabIndex = 1,
  });
  final AppController controller;
  final bool isActive;
  final ValueListenable<int>? activeTabListenable;
  final int tabIndex;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  DateTime selectedDate = DateTime.now();
  String selectedFilter = 'Today'; // 'Today', '7D', '14D', '30D', '300D', 'Custom'
  DateTime? _customFrom;
  DateTime? _customTo;
  Timer? _telemetryDebounce;
  DateTime? _lastHistoryServerRefresh;

  List<GlucoseSample> _serverSamples = [];
  Map<String, dynamic>? _serverSummary;
  bool _loading = false;
  bool _loadingMore = false;
  int _page = 1;
  bool _hasMore = false;
  int _totalCount = 0;
  String? _loadError;
  /// True when last full load used phone/SDK storage because the API failed.
  bool _usingOfflineLocal = false;

  /// Server page size — first 50, then Load more / scroll for the next 50.
  static const _pageSize = HistoryApis.pageSize;
  /// Soft cap for in-memory history rows before paging/trim.
  static const _maxLoadedReadings = 500;
  final GlobalKey<_ZoomableTrendChartState> _trendChartKey =
      GlobalKey<_ZoomableTrendChartState>();

  @override
  void initState() {
    super.initState();
    // Live SDK ticks only matter for "Today"; longer ranges stay on server pages.
    widget.controller.telemetryRevision.addListener(_onTelemetry);
    widget.activeTabListenable?.addListener(_onActiveTabChanged);
    // First open (or standalone route): pull live server history immediately.
    if (_tabActive) {
      unawaited(_refreshLiveOnEnter());
    }
  }

  @override
  void didUpdateWidget(covariant HistoryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.telemetryRevision.removeListener(_onTelemetry);
      widget.controller.telemetryRevision.addListener(_onTelemetry);
    }
    if (oldWidget.activeTabListenable != widget.activeTabListenable) {
      oldWidget.activeTabListenable?.removeListener(_onActiveTabChanged);
      widget.activeTabListenable?.addListener(_onActiveTabChanged);
      if (_tabActive) unawaited(_refreshLiveOnEnter());
    } else if (!oldWidget.isActive && widget.isActive) {
      unawaited(_refreshLiveOnEnter());
    }
  }

  @override
  void dispose() {
    widget.activeTabListenable?.removeListener(_onActiveTabChanged);
    widget.controller.telemetryRevision.removeListener(_onTelemetry);
    _telemetryDebounce?.cancel();
    super.dispose();
  }

  bool get _tabActive {
    final listenable = widget.activeTabListenable;
    if (listenable == null) return widget.isActive;
    return listenable.value == widget.tabIndex;
  }

  /// Bottom-nav / shell: History stays mounted — refetch whenever user opens it.
  void _onActiveTabChanged() {
    if (!mounted || !_tabActive) return;
    unawaited(_refreshLiveOnEnter());
  }

  Future<void> _refreshLiveOnEnter() async {
    _lastHistoryServerRefresh = DateTime.now();
    await _loadFromServer();
  }

  void _onTelemetry() {
    if (!_tabActive || selectedFilter != 'Today') return;
    _telemetryDebounce?.cancel();
    _telemetryDebounce = Timer(const Duration(milliseconds: 1800), () {
      if (!mounted || !_tabActive) return;
      // Rebuild with local live merge (future-dated rows filtered in build).
      setState(() {});
      final last = _lastHistoryServerRefresh;
      if (last == null ||
          DateTime.now().difference(last) >= const Duration(seconds: 30)) {
        _lastHistoryServerRefresh = DateTime.now();
        unawaited(_loadFromServer());
      }
    });
  }

  (DateTime, DateTime) _rangeForFilter() {
    final now = DateTime.now();
    if (selectedFilter == 'Custom' &&
        _customFrom != null &&
        _customTo != null) {
      final start = DateUtils.dateOnly(_customFrom!);
      final endDay = DateUtils.dateOnly(_customTo!);
      final end = DateTime(
        endDay.year,
        endDay.month,
        endDay.day,
        23,
        59,
        59,
        999,
      );
      return (start, end);
    }
    if (selectedFilter == 'Today') {
      final start = DateTime(
        selectedDate.year,
        selectedDate.month,
        selectedDate.day,
      );
      final end = DateTime(
        selectedDate.year,
        selectedDate.month,
        selectedDate.day,
        23,
        59,
        59,
        999,
      );
      return (start, end);
    }
    int days = 7;
    if (selectedFilter == '14D') days = 14;
    if (selectedFilter == '30D') days = 30;
    if (selectedFilter == '300D') days = 300;
    return (now.subtract(Duration(days: days)), now);
  }

  /// Local SDK + in-memory controller history for [start]..[end] (newest first).
  Future<List<GlucoseSample>> _localSamplesForRange(
    DateTime start,
    DateTime end,
  ) async {
    final out = <GlucoseSample>[];
    final keys = <String>{};
    final now = DateTime.now();

    void consider(GlucoseSample s) {
      if (s.value == null) return;
      if (GlucoseStatistics.isFutureDated(s, now: now)) return;
      if (s.measuredAt.isBefore(start) || s.measuredAt.isAfter(end)) return;
      final key =
          '${s.wearId}:${s.seq}:${s.measuredAt.millisecondsSinceEpoch}';
      if (keys.add(key)) out.add(s);
    }

    for (final s in widget.controller.history) {
      consider(s);
    }

    try {
      final queried = await CgmSdk.query(
        from: start,
        to: end,
        limit: _maxLoadedReadings,
      );
      for (final s in queried) {
        consider(s);
      }
    } catch (_) {}

    out.sort((a, b) => b.measuredAt.compareTo(a.measuredAt));
    if (out.length > _maxLoadedReadings) {
      return out.sublist(0, _maxLoadedReadings);
    }
    return out;
  }

  Future<void> _applyLocalOfflineFallback(DateTime start, DateTime end) async {
    final local = await _localSamplesForRange(start, end);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _loadingMore = false;
      _hasMore = false;
      _page = 1;
      _usingOfflineLocal = true;
      _serverSummary = null;
      if (local.isNotEmpty) {
        _serverSamples = local;
        _totalCount = local.length;
        _loadError = 'Offline — showing local readings.';
      } else {
        // Keep whatever was already on screen if we had prior server data.
        if (_serverSamples.isEmpty) {
          _loadError = 'Could not load history. Pull to refresh.';
        } else {
          _loadError = 'Offline — showing last loaded readings.';
        }
      }
    });
  }

  Future<void> _loadFromServer({bool append = false}) async {
    if (append) {
      if (_loadingMore || !_hasMore || _usingOfflineLocal) return;
      setState(() => _loadingMore = true);
    } else {
      // Avoid stacking identical full refreshes (tab enter + telemetry).
      if (_loading) return;
      setState(() {
        _loading = true;
        _loadError = null;
        _page = 1;
        _hasMore = false;
        _totalCount = 0;
      });
    }

    final range = _rangeForFilter();
    final page = append ? _page + 1 : 1;
    try {
      final historyPage = await widget.controller.fetchGlucoseHistoryPage(
        startUtc: range.$1,
        endUtc: range.$2,
        page: page,
        pageSize: _pageSize,
      );
      final rawItems = historyPage['items'];
      final mapped = <GlucoseSample>[];
      if (rawItems is List) {
        for (final row in rawItems) {
          if (row is! Map) continue;
          final sample = AppController.sampleFromServerRow(
            Map<String, dynamic>.from(row),
          );
          if (sample == null || sample.value == null) continue;
          if (GlucoseStatistics.isFutureDated(sample)) continue;
          mapped.add(sample);
        }
      }

      Map<String, dynamic>? summary = _serverSummary;
      if (!append) {
        try {
          summary = await widget.controller.fetchGlucoseSummary(
            startUtc: range.$1,
            endUtc: range.$2,
          );
        } catch (_) {
          summary = null;
        }
      }

      if (!mounted) return;
      setState(() {
        _usingOfflineLocal = false;
        _loadError = null;
        if (append) {
          // Server returns newest-first; keep that order when appending pages.
          final existing = {
            for (final s in _serverSamples)
              '${s.wearId}:${s.seq}:${s.measuredAt.millisecondsSinceEpoch}',
          };
          for (final s in mapped) {
            final key =
                '${s.wearId}:${s.seq}:${s.measuredAt.millisecondsSinceEpoch}';
            if (existing.add(key)) _serverSamples.add(s);
          }
          if (_serverSamples.length > _maxLoadedReadings) {
            _serverSamples = _serverSamples.sublist(0, _maxLoadedReadings);
          }
        } else {
          _serverSamples = mapped.length > _maxLoadedReadings
              ? mapped.sublist(0, _maxLoadedReadings)
              : mapped;
        }
        _serverSummary = summary;
        _page = page;
        final total = historyPage['totalCount'] is num
            ? (historyPage['totalCount'] as num).toInt()
            : _serverSamples.length;
        final flag = historyPage['hasMore'];
        final serverHasMore = flag == true ||
            flag == 1 ||
            flag == 'true' ||
            historyPage['nextPage'] != null ||
            (mapped.length >= _pageSize && _serverSamples.length < total);
        // Cap in-memory rows; more data stays on server / file queue.
        _hasMore =
            serverHasMore && _serverSamples.length < _maxLoadedReadings;
        _totalCount = total;
        _loading = false;
        _loadingMore = false;
      });

      // Server OK but empty — still show any local readings for this range.
      if (!append && mapped.isEmpty) {
        final local = await _localSamplesForRange(range.$1, range.$2);
        if (!mounted || local.isEmpty) return;
        setState(() {
          _serverSamples = local;
          _totalCount = local.length;
          _hasMore = false;
        });
      }
    } catch (e, stack) {
      reportAppError('HistoryScreen.load', e, stack);
      if (!mounted) return;
      if (append) {
        setState(() {
          _loadingMore = false;
          _loadError = 'Could not load more. Showing what you have.';
        });
        return;
      }
      await _applyLocalOfflineFallback(range.$1, range.$2);
    }
  }

  Future<void> _openCalendarPicker() async {
    final result = await showModalBottomSheet<_HistoryCalendarResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.transparent,
      builder: (context) => _HistoryCalendarSheet(
        selectedFilter: selectedFilter,
        selectedDate: selectedDate,
        customFrom: _customFrom,
        customTo: _customTo,
      ),
    );
    if (result == null || !mounted) return;

    setState(() {
      if (result.filter != null && result.filter != 'Custom') {
        selectedFilter = result.filter!;
        _customFrom = null;
        _customTo = null;
        if (result.filter == 'Today') {
          selectedDate = result.singleDay ?? DateTime.now();
        }
      } else if (result.singleDay != null) {
        selectedDate = result.singleDay!;
        selectedFilter = 'Today';
        _customFrom = null;
        _customTo = null;
      } else if (result.from != null && result.to != null) {
        selectedFilter = 'Custom';
        _customFrom = DateUtils.dateOnly(result.from!);
        _customTo = DateUtils.dateOnly(result.to!);
        selectedDate = _customTo!;
      }
    });
    _trendChartKey.currentState?.reset(animate: false);
    unawaited(_loadFromServer());
  }

  @override
  Widget build(BuildContext context) {
    final lowTarget = widget.controller.targetLow.toDouble();
    final highTarget = widget.controller.targetHigh.toDouble();
    final range = _rangeForFilter();
    final rangeStart = range.$1;
    final rangeEnd = range.$2;

    // Server page (newest-first) + unsynced / offline local points in range.
    // Drop future-dated stamps (Excel pocket / bad skew) or History stays
    // stuck on e.g. 1:19 while live wall-clock readings are already earlier.
    final now = DateTime.now();
    final samplesNewestFirst = <GlucoseSample>[
      for (final s in _serverSamples)
        if (s.value != null && !GlucoseStatistics.isFutureDated(s, now: now)) s,
    ];
    // Always merge in-memory local buffer for the visible range (Today live
    // ticks, and offline when server pages are empty / failed).
    if (selectedFilter == 'Today' ||
        _usingOfflineLocal ||
        samplesNewestFirst.isEmpty) {
      final keys = {
        for (final s in samplesNewestFirst)
          '${s.wearId}:${s.seq}:${s.measuredAt.millisecondsSinceEpoch}',
      };
      for (var i = widget.controller.history.length - 1; i >= 0; i--) {
        final s = widget.controller.history[i];
        if (s.value == null) continue;
        if (GlucoseStatistics.isFutureDated(s, now: now)) continue;
        if (s.measuredAt.isBefore(rangeStart) ||
            s.measuredAt.isAfter(rangeEnd)) {
          continue;
        }
        final key =
            '${s.wearId}:${s.seq}:${s.measuredAt.millisecondsSinceEpoch}';
        if (keys.add(key)) samplesNewestFirst.insert(0, s);
      }
    }

    // Server pages and the live SDK buffer can arrive in different orders.
    // Normalize the merged collection before building the list and chart.
    samplesNewestFirst.sort((a, b) => b.measuredAt.compareTo(a.measuredAt));

    // Chronological for the chart painter.
    final samplesForView = samplesNewestFirst.reversed.toList();
    final hasRealData = samplesForView.isNotEmpty;
    // List shows loaded pages (50 per page + Load more). Chart uses same set.
    final readings = samplesNewestFirst;
    // Keep denser points so pinch-zoom stays smooth and detailed.
    final lowEnd = UiPerf.isLowEndLayout(context);
    final chartSamples = hasRealData
        ? UiPerf.downsample(
            samplesForView,
            maxPoints: lowEnd ? 96 : 360,
          )
        : const <GlucoseSample>[];

    final summary = _serverSummary;
    final avg = summary?['averageGlucose'] is num
        ? (summary!['averageGlucose'] as num).round()
        : (hasRealData
              ? (samplesForView
                            .map((r) => (r.value! * 18.0182).round())
                            .reduce((a, b) => a + b) /
                        samplesForView.length)
                    .round()
              : 119);
    final highest = summary?['highestGlucose'] is num
        ? (summary!['highestGlucose'] as num).round()
        : (hasRealData
              ? samplesForView
                    .map((r) => (r.value! * 18.0182).round())
                    .reduce((a, b) => a > b ? a : b)
              : 110);
    final lowest = summary?['lowestGlucose'] is num
        ? (summary!['lowestGlucose'] as num).round()
        : (hasRealData
              ? samplesForView
                    .map((r) => (r.value! * 18.0182).round())
                    .reduce((a, b) => a < b ? a : b)
              : 100);
    final tir = summary?['timeInRangePercentage'] is num
        ? (summary!['timeInRangePercentage'] as num).round()
        : (hasRealData
              ? ((samplesForView.where((r) {
                              final mg = (r.value! * 18.0182);
                              return mg >= lowTarget && mg <= highTarget;
                            }).length /
                            samplesForView.length) *
                        100)
                    .round()
              : 0);

    DateTime? highAt;
    DateTime? lowAt;
    for (final r in samplesForView) {
      if (r.value == null) continue;
      final mg = (r.value! * 18.0182).round();
      if (mg == highest) highAt = r.measuredAt;
      if (mg == lowest) lowAt = r.measuredAt;
    }
    final highestTimeStr = highAt == null
        ? '--'
        : DateFormat('h:mm a').format(highAt).toLowerCase();
    final lowestTimeStr = lowAt == null
        ? '--'
        : DateFormat('h:mm a').format(lowAt).toLowerCase();

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: AppLoadingOverlay(
          busy: _loading || _loadingMore,
          message: _loadingMore
              ? 'Loading more readings…'
              : 'Loading history…',
          child: RefreshIndicator(
            color: AppTheme.primaryPurple,
            onRefresh: () async {
              // History pull: push all pending + live queue to DB now, reload.
              await widget.controller.flushPendingUploads();
              await widget.controller.refreshHistory();
              await _loadFromServer();
            },
            child: NotificationListener<ScrollNotification>(
              onNotification: (n) {
                if (n is ScrollUpdateNotification &&
                    n.metrics.extentAfter < 240 &&
                    _hasMore &&
                    !_loadingMore &&
                    !_loading) {
                  unawaited(_loadMoreReadings());
                }
                return false;
              },
              child: ListView(
              cacheExtent: UiPerf.listCacheExtent(context),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              children: [
                _buildTopHeader(),
                const SizedBox(height: 12),
                _buildSelectedRangeLabel(),
                const SizedBox(height: 18),
                if (_loadError != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      _loadError!,
                      style: TextStyle(
                        color: _usingOfflineLocal
                            ? AppTheme.textMuted
                            : AppColors.danger,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                _buildGlucoseTrendCard(
                  samples: chartSamples,
                  lowTarget: lowTarget,
                  highTarget: highTarget,
                  startTime: rangeStart,
                  endTime: rangeEnd,
                ),
                const SizedBox(height: 20),
                _buildGlucoseReadingsCard(
                  readings,
                  lowTarget,
                  highTarget,
                  hasRealData: hasRealData,
                ),
                const SizedBox(height: 24),
                if (hasRealData || (summary?['hasData'] == true))
                  _buildDailySummarySection(
                    avg: avg,
                    tir: tir,
                    highest: highest,
                    highestTime: highestTimeStr,
                    lowest: lowest,
                    lowestTime: lowestTimeStr,
                  ),
                const SizedBox(height: 24),
              ],
            ),
            ),
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // 1. Top Header
  // ===========================================================================
  Widget _buildTopHeader() {
    return PageTopBar(
      title: 'History',
      subtitle: 'View your glucose data and past readings.',
      trailing: PageTopAction(
        tooltip: 'Calendar',
        icon: Icons.calendar_month_outlined,
        onPressed: _openCalendarPicker,
      ),
    );
  }

  Widget _buildSelectedRangeLabel() {
    final fmt = DateFormat('MMM d, yyyy');
    final String text;
    if (selectedFilter == 'Custom' &&
        _customFrom != null &&
        _customTo != null) {
      text = DateUtils.isSameDay(_customFrom!, _customTo!)
          ? fmt.format(_customFrom!)
          : '${fmt.format(_customFrom!)} → ${fmt.format(_customTo!)}';
    } else if (selectedFilter == 'Today') {
      text = fmt.format(selectedDate);
    } else {
      text = selectedFilter;
    }

    return Material(
      color: AppColors.transparent,
      child: InkWell(
        onTap: _openCalendarPicker,
        borderRadius: AppRadii.r16,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
          decoration: BoxDecoration(
            color: AppColors.primarySoft,
            borderRadius: AppRadii.r16,
            border: Border.all(color: AppColors.primaryBorder),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.calendar_month_outlined,
                size: 18,
                color: AppColors.primaryDark,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  text,
                  style: AppTextStyles.caption.copyWith(
                    color: AppColors.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const Icon(
                Icons.edit_calendar_outlined,
                size: 18,
                color: AppColors.primaryDark,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // 4. Glucose Trend Chart Card
  // ===========================================================================
  Widget _buildGlucoseTrendCard({
    required List<GlucoseSample> samples,
    required double lowTarget,
    required double highTarget,
    required DateTime startTime,
    required DateTime endTime,
  }) {
    return Container(
      padding: AppInsets.all18,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadii.r22,
        border: Border.all(color: AppColors.surfaceBorder),
        boxShadow: UiPerf.softShadow(
          context,
          color: AppColors.black.withValues(alpha: 0.02),
          blurRadius: 10,
          offset: const Offset(0, 4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Expanded(
                child: Text(
                  'Glucose Trend',
                  style: TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    color: AppPalette.hexFF2E1A47,
                  ),
                ),
              ),
              Text(
                'mg/dL',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppPalette.hexFF8A7D9D,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          const Text(
            'Pinch to zoom · Double-tap to reset',
            style: TextStyle(fontSize: 12, color: AppPalette.hexFF8A7D9D),
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 188,
            child: samples.length < 2
                ? const Center(
                    child: Text(
                      'No readings for this period',
                      style: TextStyle(
                        color: AppColors.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  )
                : _ZoomableTrendChart(
                    key: _trendChartKey,
                    samples: samples,
                    fullStart: startTime,
                    fullEnd: endTime,
                    lowTarget: lowTarget,
                    highTarget: highTarget,
                  ),
          ),
        ],
      ),
    );
  }

  // ignore: unused_element
  Widget _buildLegendBullet(String label, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ],
    );
  }

  // ===========================================================================
  // 5. Glucose Readings List Card
  // ===========================================================================
  Widget _buildGlucoseReadingsCard(
    List<GlucoseSample> readings,
    double lowTarget,
    double highTarget, {
    required bool hasRealData,
  }) {
    final dateDisplay = DateFormat('EEEE, MMM d, yyyy').format(selectedDate);
    final displayed = readings;

    return Container(
      padding: AppInsets.all18,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadii.r22,
        border: Border.all(color: AppColors.surfaceBorder),
        boxShadow: UiPerf.softShadow(
          context,
          color: AppColors.black.withValues(alpha: 0.02),
          blurRadius: 10,
          offset: const Offset(0, 4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Glucose Readings',
                style: TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w800,
                  color: AppPalette.hexFF2E1A47,
                ),
              ),
              Text(
                _totalCount > 0
                    ? '${displayed.length}/$_totalCount · mg/dL'
                    : 'mg/dL',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppPalette.hexFF8A7D9D,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            dateDisplay,
            style: const TextStyle(fontSize: 12, color: AppPalette.hexFF8A7D9D),
          ),
          const SizedBox(height: 14),

          // Items or Empty State
          if (!hasRealData || readings.isEmpty) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: const [
                    Icon(
                      Icons.history_toggle_off_rounded,
                      size: 36,
                      color: AppPalette.hexFF7E6E91,
                    ),
                    SizedBox(height: 8),
                    Text(
                      'No stored readings for this date',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: AppPalette.hexFF7E6E91,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ] else ...[
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: displayed.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final r = displayed[index];
                final mg = (r.value! * 18.0182).round();
                final timeStr = DateFormat(
                  'h:mm a',
                ).format(r.measuredAt).toLowerCase();

                final isUrgent = mg < 55 || mg > 250;
                final isLow = mg < lowTarget;
                final isHigh = mg > highTarget;

                Color statusColor = AppPalette.hexFF10B981; // in range
                String statusText = 'In range';
                if (isUrgent) {
                  statusColor = AppPalette.hexFF3C096C;
                  statusText = mg < 55 ? 'Urgent Low' : 'Urgent High';
                } else if (isLow) {
                  statusColor = AppPalette.hexFF0096C7;
                  statusText = 'Low';
                } else if (isHigh) {
                  statusColor = AppPalette.hexFF7B2CBF;
                  statusText = 'High';
                }

                return InkWell(
                  onTap: () =>
                      _showReadingDetailDialog(r, mg, statusText, statusColor),
                  borderRadius: AppRadii.r12,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 4,
                      horizontal: 2,
                    ),
                    child: Row(
                      children: [
                        // Time
                        SizedBox(
                          width: 75,
                          child: Text(
                            timeStr,
                            style: const TextStyle(
                              fontSize: 13,
                              color: AppPalette.hexFF7E6E91,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),

                        // Value
                        SizedBox(
                          width: 45,
                          child: Text(
                            '$mg',
                            style: const TextStyle(
                              fontSize: 16.5,
                              fontWeight: FontWeight.w800,
                              color: AppPalette.hexFF2E1A47,
                            ),
                          ),
                        ),
                        const Spacer(),

                        // Dot & Status
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: statusColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 80,
                          child: Text(
                            statusText,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppPalette.hexFF4A3E5C,
                            ),
                          ),
                        ),

                        // Arrow
                        const Icon(
                          Icons.arrow_forward_rounded,
                          size: 16,
                          color: AppPalette.hexFF5E2B97,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            if (_hasMore) ...[
              const SizedBox(height: 12),
              Center(
                child: TextButton(
                  onPressed: _loadingMore ? null : _loadMoreReadings,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _totalCount > 0
                            ? 'Load more (${_serverSamples.length}/$_totalCount)'
                            : 'Load more',
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: AppPalette.hexFF5E2B97,
                        ),
                      ),
                      const SizedBox(width: 4),
                      const Icon(
                        Icons.expand_more,
                        size: 18,
                        color: AppPalette.hexFF5E2B97,
                      ),
                    ],
                  ),
                ),
              ),
            ] else if (_serverSamples.length > _pageSize) ...[
              const SizedBox(height: 8),
              Center(
                child: Text(
                  'Showing all ${_serverSamples.length} readings',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppPalette.hexFF8A7D9D,
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  /// Fetch the next page of 50 readings from the server.
  Future<void> _loadMoreReadings() async {
    if (!_hasMore || _loadingMore || _loading) return;
    await _loadFromServer(append: true);
  }

  void _showReadingDetailDialog(
    GlucoseSample sample,
    int mg,
    String statusText,
    Color statusColor,
  ) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: AppRadii.r20),
        title: Row(
          children: [
            Container(
              padding: AppInsets.all8,
              decoration: BoxDecoration(
                color: statusColor.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.speed_rounded, color: statusColor, size: 22),
            ),
            const SizedBox(width: 12),
            const Text(
              'Reading Details',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 18,
                color: AppPalette.hexFF2E1A47,
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Glucose Value:',
                  style: TextStyle(color: AppPalette.hexFF7E6E91),
                ),
                Text(
                  '$mg mg/dL',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: statusColor,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Status:',
                  style: TextStyle(color: AppPalette.hexFF7E6E91),
                ),
                Text(
                  statusText,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: statusColor,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Timestamp:',
                  style: TextStyle(color: AppPalette.hexFF7E6E91),
                ),
                Text(
                  DateFormat('MMM d, yyyy h:mm a').format(sample.measuredAt),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ],
            ),
            if (sample.voltage != null) ...[
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Transmitter Voltage:',
                    style: TextStyle(color: AppPalette.hexFF7E6E91),
                  ),
                  Text(
                    '${sample.voltage} mV',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ],
            if (sample.temperature != null) ...[
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Temperature:',
                    style: TextStyle(color: AppPalette.hexFF7E6E91),
                  ),
                  Text(
                    '${sample.temperature}Â°C',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text(
              'Close',
              style: TextStyle(
                color: AppPalette.hexFF5E2B97,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // 6. Daily Summary Section (4 cards in a row)
  // ===========================================================================
  Widget _buildDailySummarySection({
    required int avg,
    required int tir,
    required int highest,
    required String highestTime,
    required int lowest,
    required String lowestTime,
  }) {
    final dateDisplay = DateFormat('MMM d, yyyy').format(selectedDate);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Daily Summary',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: AppTheme.darkPurple,
              ),
            ),
            Text(
              dateDisplay,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppTheme.textMuted,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _buildMetricPillCard(
                icon: Icons.water_drop_outlined,
                iconColor: AppPalette.hexFF0284C7,
                title: 'Average',
                value: '$avg',
                subText: 'mg/dL',
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _buildMetricPillCard(
                icon: Icons.adjust_rounded,
                iconColor: AppPalette.hexFF16A34A,
                title: 'In Target',
                value: '$tir%',
                subText: 'TIR',
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _buildMetricPillCard(
                icon: Icons.arrow_upward_rounded,
                iconColor: AppPalette.hexFFDC2626,
                title: 'Highest',
                value: '$highest',
                subText: highestTime,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _buildMetricPillCard(
                icon: Icons.arrow_downward_rounded,
                iconColor: AppPalette.hexFF0284C7,
                title: 'Lowest',
                value: '$lowest',
                subText: lowestTime,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildMetricPillCard({
    required IconData icon,
    required Color iconColor,
    required String title,
    required String value,
    required String subText,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadii.r16,
        border: Border.all(color: AppColors.surfaceBorder),
        boxShadow: UiPerf.softShadow(
          context,
          color: AppColors.black.withValues(alpha: 0.02),
          blurRadius: 8,
          offset: const Offset(0, 3),
        ),
      ),
      child: Column(
        children: [
          Icon(icon, color: iconColor, size: 22),
          const SizedBox(height: 8),
          Text(
            title,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w500,
              color: AppPalette.hexFF7E6E91,
              height: 1.15,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: AppPalette.hexFF2E1A47,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            subText,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w500,
              color: AppPalette.hexFF8A7D9D,
            ),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // Fallbacks
  // ===========================================================================
  // ignore: unused_element
  List<GlucoseSample> _generateFallbackReadings() {
    final now = DateTime.now();
    final items = <GlucoseSample>[];
    final values = [119, 117, 115, 114, 112, 111, 111, 110, 110];
    for (int i = 0; i < values.length; i++) {
      items.add(
        GlucoseSample(
          wearId: 1,
          seq: 100 - i,
          measuredAt: now.subtract(Duration(minutes: (i + 1) * 4)),
          value: values[i] / 18.0182,
          warmup: false,
          abnormal: false,
          source: 'live',
        ),
      );
    }
    return items;
  }

  // ignore: unused_element
  List<GlucoseSample> _generateFallbackSamplesForChart() {
    final now = DateTime.now();
    final todayStart = DateTime(
      selectedDate.year,
      selectedDate.month,
      selectedDate.day,
      0,
      0,
    );
    final items = <GlucoseSample>[];
    for (int i = 0; i < 72; i++) {
      final t = todayStart.add(Duration(minutes: i * 20));
      if (t.isAfter(now)) break;
      final val =
          110 + 15 * math.sin(i * 0.3) + ((i == 22 || i == 50) ? 35 : 0);
      items.add(
        GlucoseSample(
          wearId: 1,
          seq: i,
          measuredAt: t,
          value: val / 18.0182,
          warmup: false,
          abnormal: false,
          source: 'seed',
        ),
      );
    }
    return items;
  }
}

// =============================================================================
// Smooth pinch-zoom / pan glucose trend
// =============================================================================
class _ZoomableTrendChart extends StatefulWidget {
  const _ZoomableTrendChart({
    super.key,
    required this.samples,
    required this.fullStart,
    required this.fullEnd,
    required this.lowTarget,
    required this.highTarget,
  });

  final List<GlucoseSample> samples;
  final DateTime fullStart;
  final DateTime fullEnd;
  final double lowTarget;
  final double highTarget;

  @override
  State<_ZoomableTrendChart> createState() => _ZoomableTrendChartState();
}

class _ZoomableTrendChartState extends State<_ZoomableTrendChart>
    with SingleTickerProviderStateMixin {
  static const _minScale = 1.0;
  static const _maxScale = 20.0;

  /// scale, focus (0—1)
  final ValueNotifier<Offset> _view = ValueNotifier(const Offset(1, 0.5));

  double _gestureBaseScale = 1.0;
  double _gestureBaseFocus = 0.5;
  double _gestureAccumPanPx = 0.0;
  double _gestureStartFocalFrac = 0.5;
  bool _zoomedChrome = false;

  late final AnimationController _resetCtrl;
  Animation<Offset>? _resetAnim;
  bool _resetConfigured = false;

  @override
  void initState() {
    super.initState();
    _resetCtrl =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 280),
        )..addListener(() {
          final anim = _resetAnim;
          if (anim != null) _view.value = anim.value;
        });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_resetConfigured) return;
    _resetConfigured = true;
    _resetCtrl.duration = UiPerf.pageTransition(context);
  }

  @override
  void didUpdateWidget(covariant _ZoomableTrendChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.fullStart != widget.fullStart ||
        oldWidget.fullEnd != widget.fullEnd) {
      reset(animate: false);
    }
  }

  @override
  void dispose() {
    _resetCtrl.dispose();
    _view.dispose();
    super.dispose();
  }

  void reset({bool animate = true}) {
    _resetCtrl.stop();
    final skipMotion = UiPerf.skipDecorativeMotion(context);
    if (!animate ||
        skipMotion ||
        (_view.value.dx == 1.0 && _view.value.dy == 0.5)) {
      _view.value = const Offset(1, 0.5);
      if (_zoomedChrome) setState(() => _zoomedChrome = false);
      return;
    }
    _resetAnim = Tween<Offset>(
      begin: _view.value,
      end: const Offset(1, 0.5),
    ).animate(CurvedAnimation(parent: _resetCtrl, curve: Curves.easeOutCubic));
    _resetCtrl.forward(from: 0).whenComplete(() {
      if (mounted && _zoomedChrome) setState(() => _zoomedChrome = false);
    });
  }

  (DateTime, DateTime) _window(double scale, double focus) {
    final fullMs = math.max(
      1,
      widget.fullEnd.difference(widget.fullStart).inMilliseconds,
    );
    final visibleMs = math.max(1.0, fullMs / scale);
    var startMs = focus * fullMs - visibleMs / 2;
    startMs = startMs.clamp(0.0, fullMs - visibleMs);
    final viewStart = widget.fullStart.add(
      Duration(milliseconds: startMs.round()),
    );
    final viewEnd = viewStart.add(Duration(milliseconds: visibleMs.round()));
    return (viewStart, viewEnd);
  }

  void _onScaleStart(ScaleStartDetails details, double width) {
    _resetCtrl.stop();
    _gestureBaseScale = _view.value.dx;
    _gestureBaseFocus = _view.value.dy;
    _gestureAccumPanPx = 0.0;
    _gestureStartFocalFrac = (details.localFocalPoint.dx / width).clamp(
      0.0,
      1.0,
    );
  }

  void _onScaleUpdate(ScaleUpdateDetails details, double width) {
    if (width <= 0) return;
    final fullMs = math.max(
      1,
      widget.fullEnd.difference(widget.fullStart).inMilliseconds,
    );

    final nextScale = (_gestureBaseScale * details.scale).clamp(
      _minScale,
      _maxScale,
    );

    // Keep the time under the starting focal point stable while pinching.
    final visibleBefore = fullMs / _gestureBaseScale;
    var startBefore = _gestureBaseFocus * fullMs - visibleBefore / 2;
    startBefore = startBefore.clamp(0.0, fullMs - visibleBefore);
    final focalTimeMs = startBefore + _gestureStartFocalFrac * visibleBefore;

    final visibleAfter = fullMs / nextScale;
    var nextFocus =
        (focalTimeMs - (_gestureStartFocalFrac - 0.5) * visibleAfter) / fullMs;

    // Smooth pan: accumulate total drag since gesture start (not per-frame only).
    _gestureAccumPanPx += details.focalPointDelta.dx;
    if (nextScale > 1.01) {
      nextFocus -= (_gestureAccumPanPx / width) / nextScale;
    }

    // Keep viewport inside full range.
    final half = (1 / nextScale) / 2;
    nextFocus = nextFocus.clamp(half, 1.0 - half);

    _view.value = Offset(nextScale, nextFocus);

    final nowZoomed = nextScale > 1.04;
    if (nowZoomed != _zoomedChrome) {
      setState(() => _zoomedChrome = nowZoomed);
    }
  }

  List<String> _axisLabels(DateTime viewStart, DateTime viewEnd) {
    final span = viewEnd.difference(viewStart);
    final format = span.inHours <= 6
        ? DateFormat('h:mm a')
        : span.inHours <= 36
        ? DateFormat('h a')
        : DateFormat('MMM d');
    const ticks = 5;
    final ms = math.max(1, span.inMilliseconds);
    return List.generate(ticks, (i) {
      final t = viewStart.add(
        Duration(milliseconds: (ms * i / (ticks - 1)).round()),
      );
      return format.format(t);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        if (_zoomedChrome)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                const Spacer(),
                GestureDetector(
                  onTap: () => reset(animate: true),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.primarySoft,
                      borderRadius: AppRadii.r12,
                    ),
                    child: ValueListenableBuilder<Offset>(
                      valueListenable: _view,
                      builder: (_, v, __) => Text(
                        'Reset ${v.dx.toStringAsFixed(1)}x',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primary,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onDoubleTap: () => reset(animate: true),
                onScaleStart: (d) => _onScaleStart(d, constraints.maxWidth),
                onScaleUpdate: (d) => _onScaleUpdate(d, constraints.maxWidth),
                child: ValueListenableBuilder<Offset>(
                  valueListenable: _view,
                  builder: (context, view, _) {
                    final window = _window(view.dx, view.dy);
                    final labels = _axisLabels(window.$1, window.$2);
                    final lowEnd = UiPerf.isLowEndLayout(context);
                    // Further downsample the visible window while zooming.
                    final paintSamples = lowEnd
                        ? UiPerf.downsample(
                            widget.samples,
                            maxPoints: view.dx > 2 ? 80 : 96,
                          )
                        : widget.samples;
                    return Column(
                      children: [
                        Expanded(
                          child: RepaintBoundary(
                            child: CustomPaint(
                              painter: _HistoryTrendPainter(
                                samples: paintSamples,
                                startTime: window.$1,
                                endTime: window.$2,
                                lowTarget: widget.lowTarget,
                                highTarget: widget.highTarget,
                                lowEnd: lowEnd,
                              ),
                              child: const SizedBox.expand(),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            for (final label in labels)
                              Flexible(
                                child: Text(
                                  label,
                                  textAlign: TextAlign.center,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 10,
                                    color: AppPalette.hexFF8A7D9D,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

// =============================================================================
// CustomPainter for Trend Chart Corridor & Dynamic Wave
// =============================================================================
class _HistoryTrendPainter extends CustomPainter {
  _HistoryTrendPainter({
    required this.samples,
    required this.startTime,
    required this.endTime,
    required this.lowTarget,
    required this.highTarget,
    this.lowEnd = false,
  });

  final List<GlucoseSample> samples;
  final DateTime startTime;
  final DateTime endTime;
  final double lowTarget;
  final double highTarget;
  final bool lowEnd;

  @override
  void paint(Canvas canvas, Size size) {
    const double minMg = 40.0;
    const double maxMg = 320.0;
    final double h = size.height;
    final double w = size.width;

    double yForMg(double mg) {
      final clamped = mg.clamp(minMg, maxMg);
      final ratio = (clamped - minMg) / (maxMg - minMg);
      return h - (ratio * h);
    }

    // 1. Draw Target Corridor Band (e.g. 90 - 130)
    final targetTop = yForMg(highTarget);
    final targetBottom = yForMg(lowTarget);
    final targetRect = Rect.fromLTRB(0, targetTop, w, targetBottom);

    final corridorPaint = Paint()
      ..color = AppPalette.hexFFC7F9CC.withValues(alpha: 0.45)
      ..style = PaintingStyle.fill
      ..isAntiAlias = !lowEnd;
    canvas.drawRRect(
      RRect.fromRectAndRadius(targetRect, const Radius.circular(6)),
      corridorPaint,
    );

    // Corridor / urgent guide lines — solid on low-end (cheaper than dashes).
    final dashCorridorPaint = Paint()
      ..color = AppPalette.hexFF57CC99.withValues(alpha: 0.6)
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke
      ..isAntiAlias = !lowEnd;
    if (lowEnd) {
      canvas.drawLine(Offset(0, targetTop), Offset(w, targetTop), dashCorridorPaint);
      canvas.drawLine(
        Offset(0, targetBottom),
        Offset(w, targetBottom),
        dashCorridorPaint,
      );
    } else {
      _drawDashedLine(
        canvas,
        Offset(0, targetTop),
        Offset(w, targetTop),
        dashCorridorPaint,
      );
      _drawDashedLine(
        canvas,
        Offset(0, targetBottom),
        Offset(w, targetBottom),
        dashCorridorPaint,
      );
    }

    final urgentTop = yForMg(250);
    final urgentBottom = yForMg(55);
    if (!lowEnd) {
      final dashUrgentPaint = Paint()
        ..color = AppPalette.hexFFB39DDB.withValues(alpha: 0.7)
        ..strokeWidth = 1.2
        ..style = PaintingStyle.stroke;
      _drawDashedLine(
        canvas,
        Offset(0, urgentTop),
        Offset(w, urgentTop),
        dashUrgentPaint,
      );
      final dashLowPaint = Paint()
        ..color = AppPalette.hexFF80DEEA.withValues(alpha: 0.7)
        ..strokeWidth = 1.2
        ..style = PaintingStyle.stroke;
      _drawDashedLine(
        canvas,
        Offset(0, urgentBottom),
        Offset(w, urgentBottom),
        dashLowPaint,
      );
    }

    // 2. Y-Axis Value Labels (fewer on low-end)
    _drawYLabel(canvas, '300', yForMg(300));
    if (!lowEnd) _drawYLabel(canvas, '180', yForMg(180));
    _drawYLabel(canvas, '130', yForMg(130));
    _drawYLabel(canvas, '90', yForMg(90));
    if (!lowEnd) _drawYLabel(canvas, '55', yForMg(55));

    // 3. Draw Samples Wave
    if (samples.isEmpty) return;

    final totalSpanMs = math.max(
      1,
      endTime.difference(startTime).inMilliseconds,
    );
    final points = <Offset>[];

    for (final s in samples) {
      if (s.value == null) continue;
      if (s.measuredAt.isBefore(startTime) || s.measuredAt.isAfter(endTime)) {
        continue;
      }
      final ms = s.measuredAt.difference(startTime).inMilliseconds;
      final x = (ms / totalSpanMs).clamp(0.0, 1.0) * w;
      final mg = s.value! * 18.0182;
      final y = yForMg(mg);
      points.add(Offset(x, y));
    }

    if (points.length < 2) {
      if (points.isNotEmpty) {
        canvas.drawCircle(points.first, 5, Paint()..color = AppColors.primary);
      }
      return;
    }

    final curvePaint = Paint()
      ..color = AppColors.primary
      ..strokeWidth = 2.4
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    final path = Path()..moveTo(points.first.dx, points.first.dy);
    // Dense zoomed views look smoother with straight segments; sparse
    // overview still uses soft mid-point curves.
    if (points.length >= 40) {
      for (var i = 1; i < points.length; i++) {
        path.lineTo(points[i].dx, points[i].dy);
      }
    } else {
      for (var i = 0; i < points.length - 1; i++) {
        final p0 = points[i];
        final p1 = points[i + 1];
        final midX = (p0.dx + p1.dx) / 2;
        path.cubicTo(midX, p0.dy, midX, p1.dy, p1.dx, p1.dy);
      }
    }
    canvas.drawPath(path, curvePaint);

    // Latest dot
    final last = points.last;
    canvas.drawCircle(last, 4.5, Paint()..color = AppColors.primary);
    canvas.drawCircle(
      last,
      8,
      Paint()..color = AppColors.primary.withValues(alpha: 0.25),
    );
  }

  void _drawYLabel(Canvas canvas, String text, double y) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(
          color: AppPalette.hexFF8A7D9D,
          fontSize: 9.5,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: ui.TextDirection.ltr,
    );
    tp.layout();
    tp.paint(canvas, Offset(0, y - tp.height / 2));
  }

  void _drawDashedLine(Canvas canvas, Offset p1, Offset p2, Paint paint) {
    const dashWidth = 4.0;
    const dashSpace = 3.5;
    double currentX = p1.dx + 26; // leave room for labels
    while (currentX < p2.dx) {
      canvas.drawLine(
        Offset(currentX, p1.dy),
        Offset(math.min(currentX + dashWidth, p2.dx), p1.dy),
        paint,
      );
      currentX += dashWidth + dashSpace;
    }
  }

  @override
  bool shouldRepaint(covariant _HistoryTrendPainter oldDelegate) {
    return !identical(oldDelegate.samples, samples) ||
        oldDelegate.startTime != startTime ||
        oldDelegate.endTime != endTime ||
        oldDelegate.lowTarget != lowTarget ||
        oldDelegate.highTarget != highTarget ||
        oldDelegate.lowEnd != lowEnd;
  }
}

// =============================================================================
// Calendar bottom sheet — filters + Single day / From–To
// =============================================================================

class _HistoryCalendarResult {
  const _HistoryCalendarResult({
    this.filter,
    this.singleDay,
    this.from,
    this.to,
  });

  final String? filter;
  final DateTime? singleDay;
  final DateTime? from;
  final DateTime? to;
}

class _HistoryCalendarSheet extends StatefulWidget {
  const _HistoryCalendarSheet({
    required this.selectedFilter,
    required this.selectedDate,
    this.customFrom,
    this.customTo,
  });

  final String selectedFilter;
  final DateTime selectedDate;
  final DateTime? customFrom;
  final DateTime? customTo;

  @override
  State<_HistoryCalendarSheet> createState() => _HistoryCalendarSheetState();
}

class _HistoryCalendarSheetState extends State<_HistoryCalendarSheet> {
  static const _filters = <({String id, String label, IconData icon})>[
    (id: 'Today', label: 'Day', icon: Icons.today_outlined),
    (id: '7D', label: '7D', icon: Icons.date_range_outlined),
    (id: '14D', label: '14D', icon: Icons.calendar_view_week_outlined),
    (id: '30D', label: '30D', icon: Icons.calendar_month_outlined),
  ];

  late bool _rangeMode;
  late DateTime _singleDay;
  DateTime? _from;
  DateTime? _to;
  /// In range mode: true = next tap sets From, false = next tap sets To.
  bool _pickingFrom = true;

  DateTime get _firstDate => DateTime(2020);
  DateTime get _lastDate => DateUtils.dateOnly(DateTime.now());

  @override
  void initState() {
    super.initState();
    final today = _lastDate;
    _rangeMode = widget.selectedFilter == 'Custom' &&
        widget.customFrom != null &&
        widget.customTo != null &&
        !DateUtils.isSameDay(widget.customFrom!, widget.customTo!);
    _singleDay = DateUtils.dateOnly(
      widget.selectedFilter == 'Custom' && widget.customTo != null
          ? widget.customTo!
          : widget.selectedDate,
    );
    if (_singleDay.isAfter(today)) _singleDay = today;
    _from = widget.customFrom != null
        ? DateUtils.dateOnly(widget.customFrom!)
        : _singleDay;
    _to = widget.customTo != null
        ? DateUtils.dateOnly(widget.customTo!)
        : _singleDay;
    _pickingFrom = true;
  }

  void _applyPreset(String filterId) {
    Navigator.of(context).pop(_HistoryCalendarResult(filter: filterId));
  }

  void _applySelection() {
    if (_rangeMode) {
      final from = _from;
      final to = _to;
      if (from == null || to == null) return;
      final start = from.isBefore(to) ? from : to;
      final end = from.isBefore(to) ? to : from;
      Navigator.of(context).pop(
        _HistoryCalendarResult(filter: 'Custom', from: start, to: end),
      );
      return;
    }
    Navigator.of(context).pop(
      _HistoryCalendarResult(singleDay: _singleDay),
    );
  }

  void _onDaySelected(DateTime day) {
    final picked = DateUtils.dateOnly(day);
    if (picked.isBefore(_firstDate) || picked.isAfter(_lastDate)) return;

    setState(() {
      if (_rangeMode) {
        if (_pickingFrom || _from == null) {
          _from = picked;
          _to = null;
          _pickingFrom = false;
        } else {
          _to = picked;
          if (_from != null && _to!.isBefore(_from!)) {
            final swap = _from!;
            _from = _to;
            _to = swap;
          }
          _pickingFrom = true;
        }
      } else {
        _singleDay = picked;
      }
    });
  }

  bool get _canApply {
    if (_rangeMode) return _from != null && _to != null;
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final fmt = DateFormat('MMM d, yyyy');

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.92,
        ),
        decoration: const BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: AppSpacing.sm),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.surfaceBorder,
                  borderRadius: AppRadii.r4,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.xl,
                  AppSpacing.lg,
                  AppSpacing.xl,
                  AppSpacing.sm,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Select dates',
                        style: AppTextStyles.sectionTitle,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                      color: AppColors.textSecondary,
                    ),
                  ],
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.xl,
                    0,
                    AppSpacing.xl,
                    AppSpacing.lg,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Quick filters',
                        style: AppTextStyles.caption.copyWith(
                          color: AppColors.textSecondary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      _buildFilterRow(),
                      const SizedBox(height: AppSpacing.lg),
                      Text(
                        'Calendar',
                        style: AppTextStyles.caption.copyWith(
                          color: AppColors.textSecondary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      _buildModeToggle(),
                      const SizedBox(height: AppSpacing.md),
                      if (_rangeMode) ...[
                        Row(
                          children: [
                            Expanded(
                              child: _DateChip(
                                label: 'From',
                                value: _from == null ? 'Select' : fmt.format(_from!),
                                active: _pickingFrom || _from == null,
                                onTap: () => setState(() => _pickingFrom = true),
                              ),
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: _DateChip(
                                label: 'To',
                                value: _to == null ? 'Select' : fmt.format(_to!),
                                active: !_pickingFrom && _from != null,
                                onTap: () {
                                  if (_from == null) return;
                                  setState(() => _pickingFrom = false);
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        Text(
                          _pickingFrom || _from == null
                              ? 'Tap a day for From'
                              : 'Tap a day for To',
                          style: AppTextStyles.caption.copyWith(
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ] else
                        Text(
                          'Selected: ${fmt.format(_singleDay)}',
                          style: AppTextStyles.caption.copyWith(
                            color: AppColors.textSecondary,
                          ),
                        ),
                      const SizedBox(height: AppSpacing.sm),
                      Theme(
                        data: Theme.of(context).copyWith(
                          colorScheme: const ColorScheme.light(
                            primary: AppColors.primary,
                            onPrimary: AppColors.surface,
                            surface: AppColors.surface,
                            onSurface: AppColors.textPrimary,
                          ),
                        ),
                        child: CalendarDatePicker(
                          key: ValueKey<String>(
                            _rangeMode
                                ? 'range-${_pickingFrom ? 'from' : 'to'}-${_from?.millisecondsSinceEpoch}-${_to?.millisecondsSinceEpoch}'
                                : 'single-${_singleDay.millisecondsSinceEpoch}',
                          ),
                          initialDate: _rangeMode
                              ? (_pickingFrom
                                  ? (_from ?? _singleDay)
                                  : (_to ?? _from ?? _singleDay))
                              : _singleDay,
                          firstDate: _firstDate,
                          lastDate: _lastDate,
                          currentDate: _lastDate,
                          onDateChanged: _onDaySelected,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: _canApply ? _applySelection : null,
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.primary,
                            foregroundColor: AppColors.surface,
                            disabledBackgroundColor: AppColors.primaryBorder,
                            padding: AppInsets.button,
                            shape: const RoundedRectangleBorder(
                              borderRadius: AppRadii.r16,
                            ),
                          ),
                          child: Text(
                            _rangeMode ? 'Apply range' : 'Apply day',
                            style: AppTextStyles.button,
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

  Widget _buildFilterRow() {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.xxs),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: AppRadii.r28,
        border: Border.all(color: AppColors.surfaceBorder),
      ),
      child: Row(
        children: [
          for (final filter in _filters)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xxs / 2,
                ),
                child: Material(
                  color: AppColors.transparent,
                  child: InkWell(
                    onTap: () => _applyPreset(filter.id),
                    borderRadius: AppRadii.r22,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.symmetric(
                        vertical: AppSpacing.sm + 2,
                      ),
                      decoration: BoxDecoration(
                        color: !_rangeMode &&
                                widget.selectedFilter == filter.id
                            ? AppColors.primarySoft
                            : AppColors.transparent,
                        borderRadius: AppRadii.r22,
                        border: !_rangeMode &&
                                widget.selectedFilter == filter.id
                            ? Border.all(color: AppColors.primaryBorder)
                            : null,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            filter.icon,
                            size: 18,
                            color: !_rangeMode &&
                                    widget.selectedFilter == filter.id
                                ? AppColors.primaryDark
                                : AppColors.textSecondary,
                          ),
                          const SizedBox(height: AppSpacing.xxs),
                          Text(
                            filter.label,
                            style: AppTextStyles.caption.copyWith(
                              fontWeight: FontWeight.w700,
                              color: !_rangeMode &&
                                      widget.selectedFilter == filter.id
                                  ? AppColors.textPrimary
                                  : AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildModeToggle() {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.xxs),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: AppRadii.r28,
        border: Border.all(color: AppColors.surfaceBorder),
      ),
      child: Row(
        children: [
          Expanded(
            child: _ModeChip(
              label: 'Single day',
              icon: Icons.today_outlined,
              selected: !_rangeMode,
              onTap: () => setState(() {
                _rangeMode = false;
                _pickingFrom = true;
              }),
            ),
          ),
          Expanded(
            child: _ModeChip(
              label: 'From – To',
              icon: Icons.date_range_outlined,
              selected: _rangeMode,
              onTap: () => setState(() {
                _rangeMode = true;
                _from ??= _singleDay;
                _to ??= _singleDay;
                _pickingFrom = true;
              }),
            ),
          ),
        ],
      ),
    );
  }
}

class _ModeChip extends StatelessWidget {
  const _ModeChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadii.r22,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(
            vertical: AppSpacing.sm + 2,
            horizontal: AppSpacing.sm,
          ),
          decoration: BoxDecoration(
            color: selected ? AppColors.primarySoft : AppColors.transparent,
            borderRadius: AppRadii.r22,
            border: selected ? Border.all(color: AppColors.primaryBorder) : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 18,
                color: selected
                    ? AppColors.primaryDark
                    : AppColors.textSecondary,
              ),
              const SizedBox(width: AppSpacing.xs),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.caption.copyWith(
                    fontWeight: FontWeight.w700,
                    color: selected
                        ? AppColors.textPrimary
                        : AppColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DateChip extends StatelessWidget {
  const _DateChip({
    required this.label,
    required this.value,
    required this.active,
    required this.onTap,
  });

  final String label;
  final String value;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadii.r16,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
          decoration: BoxDecoration(
            color: active ? AppColors.primarySoft : AppColors.background,
            borderRadius: AppRadii.r16,
            border: Border.all(
              color: active ? AppColors.primaryBorder : AppColors.surfaceBorder,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: AppTextStyles.caption.copyWith(
                  color: active
                      ? AppColors.primaryDark
                      : AppColors.textSecondary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: AppTextStyles.body.copyWith(
                  color: AppColors.textPrimary,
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
