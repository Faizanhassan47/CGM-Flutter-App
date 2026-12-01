import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

enum FloatingWidgetSize { small, medium, large }

enum FloatingWidgetAppearance { system, light, dark }

enum FloatingWidgetDefaultMode { compact, expanded }

class FloatingWidgetSettings {
  const FloatingWidgetSettings({
    /// On for first install / new accounts; user can hide via drag-to-close.
    this.enabled = true,
    this.defaultMode = FloatingWidgetDefaultMode.compact,
    this.showTrendArrow = true,
    this.showMiniChart = true,
    this.showLastUpdateTime = true,
    this.showConnectionStatus = true,
    this.snapToEdge = true,
    this.rememberPosition = true,
    this.size = FloatingWidgetSize.medium,
    this.appearance = FloatingWidgetAppearance.system,
    this.chartMinutes = 60,
    this.posX,
    this.posY,
  });

  final bool enabled;
  final FloatingWidgetDefaultMode defaultMode;
  final bool showTrendArrow;
  final bool showMiniChart;
  final bool showLastUpdateTime;
  final bool showConnectionStatus;
  final bool snapToEdge;
  final bool rememberPosition;
  final FloatingWidgetSize size;
  final FloatingWidgetAppearance appearance;
  final int chartMinutes;
  final double? posX;
  final double? posY;

  static const _prefsKey = 'circle_floating_widget_settings_v1';
  static const permissionPromptedKey =
      'circle_floating_overlay_permission_prompted_v1';

  FloatingWidgetSettings copyWith({
    bool? enabled,
    FloatingWidgetDefaultMode? defaultMode,
    bool? showTrendArrow,
    bool? showMiniChart,
    bool? showLastUpdateTime,
    bool? showConnectionStatus,
    bool? snapToEdge,
    bool? rememberPosition,
    FloatingWidgetSize? size,
    FloatingWidgetAppearance? appearance,
    int? chartMinutes,
    double? posX,
    double? posY,
    bool clearPosition = false,
  }) {
    return FloatingWidgetSettings(
      enabled: enabled ?? this.enabled,
      defaultMode: defaultMode ?? this.defaultMode,
      showTrendArrow: showTrendArrow ?? this.showTrendArrow,
      showMiniChart: showMiniChart ?? this.showMiniChart,
      showLastUpdateTime: showLastUpdateTime ?? this.showLastUpdateTime,
      showConnectionStatus: showConnectionStatus ?? this.showConnectionStatus,
      snapToEdge: snapToEdge ?? this.snapToEdge,
      rememberPosition: rememberPosition ?? this.rememberPosition,
      size: size ?? this.size,
      appearance: appearance ?? this.appearance,
      chartMinutes: chartMinutes ?? this.chartMinutes,
      posX: clearPosition ? null : (posX ?? this.posX),
      posY: clearPosition ? null : (posY ?? this.posY),
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'defaultMode': defaultMode.name,
        'showTrendArrow': showTrendArrow,
        'showMiniChart': showMiniChart,
        'showLastUpdateTime': showLastUpdateTime,
        'showConnectionStatus': showConnectionStatus,
        'snapToEdge': snapToEdge,
        'rememberPosition': rememberPosition,
        'size': size.name,
        'appearance': appearance.name,
        'chartMinutes': chartMinutes,
        'posX': posX,
        'posY': posY,
      };

  factory FloatingWidgetSettings.fromJson(Map<String, dynamic> json) {
    return FloatingWidgetSettings(
      enabled: json['enabled'] == true,
      defaultMode: _enumByName(
            FloatingWidgetDefaultMode.values,
            json['defaultMode']?.toString(),
          ) ??
          FloatingWidgetDefaultMode.compact,
      showTrendArrow: json['showTrendArrow'] != false,
      showMiniChart: json['showMiniChart'] != false,
      showLastUpdateTime: json['showLastUpdateTime'] != false,
      showConnectionStatus: json['showConnectionStatus'] != false,
      snapToEdge: json['snapToEdge'] != false,
      rememberPosition: json['rememberPosition'] != false,
      size: _enumByName(FloatingWidgetSize.values, json['size']?.toString()) ??
          FloatingWidgetSize.medium,
      appearance: _enumByName(
            FloatingWidgetAppearance.values,
            json['appearance']?.toString(),
          ) ??
          FloatingWidgetAppearance.system,
      chartMinutes: (json['chartMinutes'] as num?)?.toInt() ?? 60,
      posX: (json['posX'] as num?)?.toDouble(),
      posY: (json['posY'] as num?)?.toDouble(),
    );
  }

  static T? _enumByName<T extends Enum>(List<T> values, String? name) {
    if (name == null) return null;
    for (final v in values) {
      if (v.name == name) return v;
    }
    return null;
  }

  static Future<FloatingWidgetSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw == null || raw.isEmpty) return const FloatingWidgetSettings();
    try {
      final map = jsonDecode(raw);
      if (map is Map<String, dynamic>) {
        return FloatingWidgetSettings.fromJson(map);
      }
      if (map is Map) {
        return FloatingWidgetSettings.fromJson(
          Map<String, dynamic>.from(map),
        );
      }
    } catch (_) {}
    return const FloatingWidgetSettings();
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(toJson()));
  }

  int compactLogicalSize() {
    switch (size) {
      case FloatingWidgetSize.small:
        return 84;
      case FloatingWidgetSize.medium:
        return 96;
      case FloatingWidgetSize.large:
        return 112;
    }
  }

  int expandedWidth() {
    switch (size) {
      case FloatingWidgetSize.small:
        return 220;
      case FloatingWidgetSize.medium:
        return 240;
      case FloatingWidgetSize.large:
        return 260;
    }
  }

  int expandedHeight({required bool withChart}) {
    final base = withChart ? 460 : 280;
    switch (size) {
      case FloatingWidgetSize.small:
        return base - 16;
      case FloatingWidgetSize.medium:
        return base;
      case FloatingWidgetSize.large:
        return base + 28;
    }
  }
}
