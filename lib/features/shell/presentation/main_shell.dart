import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/app_error_report.dart';
import '../../../core/utils/app_navigation.dart';
import '../../../core/widgets/module_error_boundary.dart';
import '../../../state/app_controller.dart';
import '../../history/presentation/history_screen.dart';
import '../../home/presentation/home_screen.dart';
import '../../profile/presentation/profile_screen.dart';
import '../../wellness/presentation/daily_activities_screen.dart';

class MainShell extends StatefulWidget {
  const MainShell({super.key, required this.controller});
  final AppController controller;

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> with SingleTickerProviderStateMixin {
  static const _labelStyle = TextStyle(
    color: Colors.white,
    fontWeight: FontWeight.w700,
    fontSize: 14,
  );

  static const _tabs = <({IconData icon, IconData activeIcon, String label})>[
    (icon: Icons.home_outlined, activeIcon: Icons.home_rounded, label: 'Home'),
    (icon: Icons.schedule_rounded, activeIcon: Icons.schedule_rounded, label: 'History'),
    (icon: Icons.event_note_outlined, activeIcon: Icons.event_note_rounded, label: 'Activities'),
    (icon: Icons.person_outline_rounded, activeIcon: Icons.person_rounded, label: 'Profile'),
  ];

  final GlobalKey _navKey = GlobalKey();
  late final AnimationController _pillController;
  late final List<double> _pillWidths;
  /// Active tab index — tabs listen here so scrubbing the pill does not rebuild bodies.
  final ValueNotifier<int> _activeTab = ValueNotifier(0);

  int _selected = 0;
  int _previewIndex = 0;
  int _lastHaptic = 0;
  bool _scrubbing = false;
  final Set<int> _mountedTabs = {0};
  final Map<int, Widget> _tabCache = {};

  @override
  void initState() {
    super.initState();
    _pillWidths = [for (final tab in _tabs) _widthForLabel(tab.label)];
    _pillController = AnimationController.unbounded(vsync: this, value: 0);
    // Error "Reload" lands on Home tab (see ComponentUnavailableView).
    AppNavigation.goToMainTab = (tabIndex) {
      if (!mounted) return;
      final target = tabIndex.clamp(0, _tabs.length - 1);
      _tabCache.remove(target);
      if (target == 0) {
        // Drop broken pushed routes' sibling tabs so Home remounts clean.
        _tabCache.clear();
      }
      _selectTab(target, animate: false);
    };
    // Build other tabs offstage after Home settles so the first tap isn\'t cold.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_warmInactiveTabs());
    });
  }

  /// Mount History / Activities / Profile while the user is still on Home.
  Future<void> _warmInactiveTabs() async {
    try {
      await Future<void>.delayed(const Duration(milliseconds: 450));
      for (final index in const [1, 2, 3]) {
        if (!mounted) return;
        if (_mountedTabs.contains(index)) continue;
        setState(() => _mountedTabs.add(index));
        // Yield so each offstage build gets its own frame budget.
        await Future<void>.delayed(const Duration(milliseconds: 280));
      }
    } catch (e, stack) {
      reportAppError('MainShell.warmTabs', e, stack);
    }
  }

  @override
  void dispose() {
    AppNavigation.goToMainTab = null;
    _pillController.dispose();
    _activeTab.dispose();
    super.dispose();
  }

  static double _widthForLabel(String label) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: _labelStyle),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    return 16 + 22 + 8 + painter.width + 16;
  }

  void _selectTab(int index, {bool animate = true}) {
    final target = index.clamp(0, _tabs.length - 1);
    final tabChanged = _selected != target;
    if (tabChanged) {
      _mountedTabs.add(target);
      _selected = target;
      _previewIndex = target;
      _activeTab.value = target;
      // Only rebuild body when the committed tab changes — never during scrub.
      setState(() {});
      HapticFeedback.selectionClick();
      _lastHaptic = target;
      // Profile tab uses local "me" cache. Network refresh happens inside
      // ProfileScreen / FamilyCircle only (not on every tab switch).
    }
    if (animate) {
      _pillController.animateTo(
        target.toDouble(),
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    } else {
      _pillController.value = target.toDouble();
    }
  }

  void _onSwitchTab(int index) {
    final page = switch (index) {
      4 => 3,
      _ => index,
    };
    _selectTab(page);
  }

  /// Scrub only moves the pill via the animation controller — no setState / no tab rebuild.
  void _scrubTo(Offset globalPosition) {
    final box = _navKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final x = box.globalToLocal(globalPosition).dx.clamp(0.0, box.size.width);
    final page = (x / box.size.width) * (_tabs.length - 1);
    _scrubbing = true;
    _pillController.value = page;
    final nearest = page.round().clamp(0, _tabs.length - 1);
    _previewIndex = nearest;
    if (nearest != _lastHaptic) {
      _lastHaptic = nearest;
      HapticFeedback.selectionClick();
    }
  }

  void _endScrub() {
    if (!_scrubbing) return;
    _scrubbing = false;
    _selectTab(_previewIndex, animate: true);
  }

  Widget _cachedTab(int index) {
    return _tabCache.putIfAbsent(index, () {
      final body = switch (index) {
        0 => HomeScreen(
            key: const ValueKey('tab-home'),
            controller: widget.controller,
            onSwitchTab: _onSwitchTab,
            activeTabListenable: _activeTab,
            tabIndex: 0,
          ),
        1 => HistoryScreen(
            key: const ValueKey('tab-history'),
            controller: widget.controller,
            activeTabListenable: _activeTab,
            tabIndex: 1,
          ),
        2 => DailyActivitiesScreen(
            key: const ValueKey('tab-activities'),
            api: widget.controller.api,
          ),
        _ => ProfileScreen(
            key: const ValueKey('tab-profile'),
            controller: widget.controller,
            activeTabListenable: _activeTab,
            tabIndex: 3,
          ),
      };
      final module = switch (index) {
        0 => 'HomeTab',
        1 => 'HistoryTab',
        2 => 'ActivitiesTab',
        _ => 'ProfileTab',
      };
      return ModuleErrorBoundary(
        module: module,
        onRetry: () {
          _tabCache.remove(index);
          if (mounted) setState(() {});
        },
        child: body,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: RepaintBoundary(
        child: Stack(
          fit: StackFit.expand,
          children: [
            for (final index in _mountedTabs)
              Offstage(
                offstage: _selected != index,
                child: TickerMode(
                  enabled: _selected == index,
                  child: RepaintBoundary(child: _cachedTab(index)),
                ),
              ),
          ],
        ),
      ),
      bottomNavigationBar: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: SafeArea(
          top: false,
          child: RepaintBoundary(
            child: Container(
              key: _navKey,
              height: 62,
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(31),
                border: Border.all(color: AppColors.surfaceBorder),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x14000000),
                    blurRadius: 22,
                    offset: Offset(0, 8),
                  ),
                ],
              ),
              child: AnimatedBuilder(
                animation: _pillController,
                builder: (context, _) {
                  return LayoutBuilder(
                    builder: (context, constraints) {
                      final slot = constraints.maxWidth / _tabs.length;
                      final page = _pillController.value
                          .clamp(0.0, (_tabs.length - 1).toDouble());
                      final lower = page.floor().clamp(0, _tabs.length - 1);
                      final upper = page.ceil().clamp(0, _tabs.length - 1);
                      final t = lower == upper ? 0.0 : page - lower;
                      final width =
                          _pillWidths[lower] * (1 - t) + _pillWidths[upper] * t;
                      final center = (lower + t) * slot + slot / 2;
                      final left = (center - width / 2)
                          .clamp(0.0, constraints.maxWidth - width);
                      final labelIndex =
                          page.round().clamp(0, _tabs.length - 1);
                      final labelOpacity =
                          (1 - (page - labelIndex).abs() * 2).clamp(0.0, 1.0);

                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapDown: (details) {
                          final index = (details.localPosition.dx /
                                  constraints.maxWidth *
                                  _tabs.length)
                              .floor()
                              .clamp(0, _tabs.length - 1);
                          _selectTab(index);
                        },
                        onHorizontalDragStart: (details) =>
                            _scrubTo(details.globalPosition),
                        onHorizontalDragUpdate: (details) =>
                            _scrubTo(details.globalPosition),
                        onHorizontalDragEnd: (_) => _endScrub(),
                        onHorizontalDragCancel: _endScrub,
                        child: Stack(
                          children: [
                            Positioned(
                              left: left,
                              top: 0,
                              bottom: 0,
                              width: width,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: AppColors.primary,
                                  borderRadius: BorderRadius.circular(26),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      _tabs[labelIndex].activeIcon,
                                      size: 22,
                                      color: Colors.white,
                                    ),
                                    SizedBox(width: 8 * labelOpacity),
                                    Opacity(
                                      opacity: labelOpacity,
                                      child: Text(
                                        _tabs[labelIndex].label,
                                        style: _labelStyle,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            Row(
                              children: [
                                for (var i = 0; i < _tabs.length; i++)
                                  Expanded(
                                    child: Center(
                                      child: Opacity(
                                        opacity: labelIndex == i ? 0 : 1,
                                        child: Icon(
                                          _tabs[i].icon,
                                          size: 22,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
