import 'dart:io';

import 'package:flutter/material.dart';

import '../../../core/app_theme.dart';
import '../../../state/app_controller.dart';
import '../../../widgets/page_top_bar.dart';
import '../models/floating_widget_settings.dart';
import '../services/floating_widget_service.dart';

class FloatingWidgetSettingsScreen extends StatefulWidget {
  const FloatingWidgetSettingsScreen({
    super.key,
    required this.controller,
    required this.service,
  });

  final AppController controller;
  final FloatingWidgetService service;

  @override
  State<FloatingWidgetSettingsScreen> createState() =>
      _FloatingWidgetSettingsScreenState();
}

class _FloatingWidgetSettingsScreenState
    extends State<FloatingWidgetSettingsScreen>
    with WidgetsBindingObserver {
  FloatingWidgetSettings _settings = const FloatingWidgetSettings();
  bool _loading = true;
  bool _busy = false;
  String? _error;
  bool _permissionGranted = false;
  /// User turned the widget on; finish enabling after they return from Settings.
  bool _pendingEnable = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _recheckPermission();
    }
  }

  Future<void> _load() async {
    final settings = await FloatingWidgetSettings.load();
    final permitted = Platform.isAndroid
        ? await widget.service.isPermissionGranted()
        : false;
    if (!mounted) return;
    setState(() {
      _settings = settings;
      _permissionGranted = permitted;
      _loading = false;
    });
  }

  Future<void> _recheckPermission() async {
    if (!Platform.isAndroid) return;
    final permitted = await widget.service.isPermissionGranted();
    if (!mounted) return;
    setState(() => _permissionGranted = permitted);
    if (permitted && _pendingEnable) {
      _pendingEnable = false;
      await _save(_settings.copyWith(enabled: true));
      return;
    }
    if (_settings.enabled && permitted) {
      try {
        await widget.service.syncIfEnabled();
      } catch (_) {}
    }
  }

  Future<void> _save(FloatingWidgetSettings next) async {
    setState(() {
      _settings = next;
      _error = null;
      _busy = true;
    });
    try {
      if (next.enabled) {
        final ok = await widget.service.enable(settings: next);
        if (!mounted) return;
        final permitted = await widget.service.isPermissionGranted();
        setState(() {
          _permissionGranted = permitted;
          if (!ok || !permitted) {
            _pendingEnable = true;
            _settings = next.copyWith(enabled: false);
            _error =
                'Turn on “Display over other apps” for Circle, then return here — the widget will enable automatically.';
          } else {
            _pendingEnable = false;
            _settings = next.copyWith(enabled: true);
            _error = null;
          }
        });
        if (!ok || !permitted) {
          await widget.service.bridge.updateSettings(_settings);
        }
      } else {
        _pendingEnable = false;
        await widget.service.disable();
        if (mounted) setState(() => _settings = next);
      }
    } catch (e) {
      final msg = e.toString();
      setState(() {
        if (msg.contains('overlay_permission_required')) {
          _pendingEnable = true;
          _error =
              'Turn on “Display over other apps” for Circle, then return here — the widget will enable automatically.';
          _settings = _settings.copyWith(enabled: false);
        } else {
          _error = 'Could not update floating widget.';
        }
      });
      await widget.service.bridge.updateSettings(_settings);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _requestPermission() async {
    setState(() {
      _busy = true;
      _error = null;
      _pendingEnable = true;
    });
    // Opens Android’s “Display over other apps” screen for this app.
    final ok = await widget.service.requestPermission();
    if (!mounted) return;
    setState(() {
      _permissionGranted = ok;
      _busy = false;
      if (!ok) {
        _error =
            'Enable “Display over other apps” for Circle, then return to this screen.';
      }
    });
    if (ok && _pendingEnable) {
      _pendingEnable = false;
      await _save(_settings.copyWith(enabled: true));
    }
  }

  Future<void> _preview() async {
    await _save(_settings.copyWith(enabled: true));
  }

  @override
  Widget build(BuildContext context) {
    if (!Platform.isAndroid) {
      return Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            child: Column(
              children: [
                PageTopBar(
                  title: 'Floating Glucose Widget',
                  subtitle: 'Android only',
                  leading: PageTopAction(
                    icon: Icons.chevron_left,
                    onPressed: () => Navigator.pop(context),
                  ),
                ),
                const SizedBox(height: 24),
                const Text(
                  'System-wide floating overlays are not supported on iOS. '
                  'This setting is available on Android devices.',
                  style: TextStyle(
                    color: AppTheme.textMuted,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator(color: AppColors.primary))
            : ListView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                children: [
                  PageTopBar(
                    title: 'Floating Glucose Widget',
                    subtitle: 'Monitor glucose over other apps',
                    leading: PageTopAction(
                      icon: Icons.chevron_left,
                      onPressed: () => Navigator.pop(context),
                    ),
                  ),
                  const SizedBox(height: 16),
                  _infoCard(),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      style: const TextStyle(
                        color: AppColors.danger,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  _switchRow(
                    'Enable floating widget',
                    _settings.enabled,
                    _busy
                        ? null
                        : (v) async {
                            // Turning on without permission auto-opens
                            // Android overlay settings for this app.
                            await _save(_settings.copyWith(enabled: v));
                          },
                  ),
                  const SizedBox(height: 8),
                  _permissionRow(),
                  const SizedBox(height: 18),
                  _sectionTitle('Display'),
                  _switchRow(
                    'Show trend arrow',
                    _settings.showTrendArrow,
                    (v) => _save(_settings.copyWith(showTrendArrow: v)),
                  ),
                  _switchRow(
                    'Show mini glucose chart',
                    _settings.showMiniChart,
                    (v) => _save(_settings.copyWith(showMiniChart: v)),
                  ),
                  _switchRow(
                    'Show last update time',
                    _settings.showLastUpdateTime,
                    (v) => _save(_settings.copyWith(showLastUpdateTime: v)),
                  ),
                  _switchRow(
                    'Show sensor connection status',
                    _settings.showConnectionStatus,
                    (v) => _save(_settings.copyWith(showConnectionStatus: v)),
                  ),
                  const SizedBox(height: 12),
                  _dropdownRow<FloatingWidgetDefaultMode>(
                    'Default display mode',
                    _settings.defaultMode,
                    FloatingWidgetDefaultMode.values,
                    (v) => _save(_settings.copyWith(defaultMode: v)),
                    labelOf: (v) =>
                        v == FloatingWidgetDefaultMode.compact
                            ? 'Compact'
                            : 'Expanded',
                  ),
                  _dropdownRow<FloatingWidgetSize>(
                    'Widget size',
                    _settings.size,
                    FloatingWidgetSize.values,
                    (v) => _save(_settings.copyWith(size: v)),
                    labelOf: (v) => switch (v) {
                      FloatingWidgetSize.small => 'Small',
                      FloatingWidgetSize.medium => 'Medium',
                      FloatingWidgetSize.large => 'Large',
                    },
                  ),
                  _dropdownRow<FloatingWidgetAppearance>(
                    'Widget appearance',
                    _settings.appearance,
                    FloatingWidgetAppearance.values,
                    (v) => _save(_settings.copyWith(appearance: v)),
                    labelOf: (v) => switch (v) {
                      FloatingWidgetAppearance.system => 'System default',
                      FloatingWidgetAppearance.light => 'Light',
                      FloatingWidgetAppearance.dark => 'Dark',
                    },
                  ),
                  _dropdownRow<int>(
                    'Chart duration',
                    _settings.chartMinutes == 10 ||
                            _settings.chartMinutes == 30 ||
                            _settings.chartMinutes == 60
                        ? _settings.chartMinutes
                        : 60,
                    const [10, 30, 60],
                    (v) => _save(_settings.copyWith(chartMinutes: v)),
                    labelOf: (v) => switch (v) {
                      10 => 'Last 10 min',
                      30 => 'Last 30 min',
                      _ => 'Last 1 hour',
                    },
                  ),
                  const SizedBox(height: 12),
                  _sectionTitle('Behavior'),
                  _switchRow(
                    'Snap to screen edge',
                    _settings.snapToEdge,
                    (v) => _save(_settings.copyWith(snapToEdge: v)),
                  ),
                  _switchRow(
                    'Remember widget position',
                    _settings.rememberPosition,
                    (v) => _save(_settings.copyWith(rememberPosition: v)),
                  ),
                  const SizedBox(height: 16),
                  OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () => _save(
                              _settings.copyWith(clearPosition: true),
                            ),
                    child: const Text('Reset widget position'),
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: _busy ? null : _preview,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primary,
                    ),
                    child: const Text('Preview floating widget'),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _infoCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.primarySoft,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.primaryBorder),
      ),
      child: const Text(
        'When enabled, Circle shows your latest glucose reading over other apps '
        '(like a Messenger chat bubble). '
        'New accounts turn this on by default and ask for “Display over other apps” '
        'permission when you open the app. '
        'To close it: drag the bubble down — an X appears at the bottom center; '
        'drop the bubble on the X to hide it.',
        style: TextStyle(
          fontSize: 13,
          height: 1.4,
          color: AppColors.textBody,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _permissionRow() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppPalette.hexFFEFEBF6),
      ),
      child: Row(
        children: [
          Icon(
            _permissionGranted
                ? Icons.check_circle_rounded
                : Icons.warning_amber_rounded,
            color: _permissionGranted ? AppColors.success : AppColors.warning,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _permissionGranted
                  ? 'Overlay permission granted'
                  : 'Overlay permission required',
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: AppTheme.darkPurple,
              ),
            ),
          ),
          if (!_permissionGranted)
            TextButton(
              onPressed: _busy ? null : _requestPermission,
              child: const Text('Grant'),
            ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, top: 4),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w800,
          color: AppTheme.darkPurple,
        ),
      ),
    );
  }

  Widget _switchRow(String label, bool value, ValueChanged<bool>? onChanged) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppTheme.darkPurple,
              ),
            ),
          ),
          Switch(
            value: value,
            onChanged: onChanged,
            activeThumbColor: AppColors.surface,
            activeTrackColor: AppTheme.primaryPurple,
            inactiveThumbColor: AppColors.surface,
            inactiveTrackColor: AppPalette.hexFFCCC8DC,
          ),
        ],
      ),
    );
  }

  Widget _dropdownRow<T>(
    String label,
    T value,
    List<T> values,
    ValueChanged<T> onChanged, {
    required String Function(T) labelOf,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppTheme.darkPurple,
              ),
            ),
          ),
          DropdownButton<T>(
            value: value,
            underline: const SizedBox.shrink(),
            items: [
              for (final v in values)
                DropdownMenuItem(value: v, child: Text(labelOf(v))),
            ],
            onChanged: _busy
                ? null
                : (v) {
                    if (v != null) onChanged(v);
                  },
          ),
        ],
      ),
    );
  }
}
