import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cgm_sdk/cgm_sdk.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';

import '../../../state/app_controller.dart';
import '../models/floating_widget_settings.dart';
import '../models/overlay_glucose_data.dart';

/// Message types exchanged between main app and overlay isolate.
abstract final class OverlayMsg {
  static const glucose = 'glucose';
  static const settings = 'settings';
  static const clear = 'clear';
  static const handshake = 'handshake';
  static const ready = 'ready';
  static const close = 'close';
  static const openApp = 'openApp';
  static const mode = 'mode';
  static const position = 'position';
  static const chartRange = 'chartRange';
}

/// Pushes validated glucose state from [AppController] into the overlay engine.
class OverlayDataBridge {
  OverlayDataBridge(this.controller);

  final AppController controller;
  StreamSubscription<dynamic>? _overlaySub;
  VoidCallback? _telemetryListener;
  FloatingWidgetSettings _settings = const FloatingWidgetSettings();
  bool _attached = false;
  bool _overlayReady = false;
  OverlayGlucoseData? _lastSent;

  FloatingWidgetSettings get settings => _settings;

  Future<void> attach() async {
    if (!Platform.isAndroid || _attached) return;
    _attached = true;
    _settings = await FloatingWidgetSettings.load();
    _overlaySub = FlutterOverlayWindow.overlayListener.listen(_onOverlayEvent);
    _telemetryListener = () {
      if (!_settings.enabled) return;
      unawaited(pushGlucose());
    };
    controller.telemetryRevision.addListener(_telemetryListener!);
  }

  Future<void> detach() async {
    _attached = false;
    await _overlaySub?.cancel();
    _overlaySub = null;
    if (_telemetryListener != null) {
      controller.telemetryRevision.removeListener(_telemetryListener!);
      _telemetryListener = null;
    }
    FlutterOverlayWindow.disposeOverlayListener();
  }

  Future<void> updateSettings(FloatingWidgetSettings next) async {
    _settings = next;
    await next.save();
    _overlayReady = next.enabled ? _overlayReady : false;
    await _share({
      'type': OverlayMsg.settings,
      'payload': next.toJson(),
    });
    if (next.enabled) {
      await pushGlucose(force: true);
    }
  }

  Future<void> pushGlucose({bool force = false}) async {
    if (!Platform.isAndroid || !_settings.enabled) return;
    final data = buildGlucoseData(_settings);
    if (!force &&
        _lastSent != null &&
        _lastSent!.displayValue == data.displayValue &&
        _lastSent!.fresh == data.fresh &&
        _lastSent!.connection == data.connection &&
        _lastSent!.trend == data.trend &&
        _lastSent!.range == data.range) {
      // Still refresh age periodically via forced pushes from overlay timer.
      return;
    }
    _lastSent = data;
    await _share({
      'type': OverlayMsg.glucose,
      'payload': data.toJson(),
    });
  }

  Future<void> clearSensitive() async {
    _lastSent = null;
    await _share({'type': OverlayMsg.clear});
  }

  Future<void> requestHandshake() async {
    await _share({'type': OverlayMsg.handshake});
  }

  OverlayGlucoseData buildGlucoseData(FloatingWidgetSettings settings) {
    final warming = controller.isSensorWarming;
    final unit = controller.preferredGlucoseUnit;
    final isMmol = unit.toLowerCase().contains('mmol');
    final unitLabel = isMmol ? 'mmol/L' : 'mg/dL';

    final connected =
        controller.connection == CgmConnectionState.connected;
    final reconnecting =
        controller.connection == CgmConnectionState.reconnecting;
    final OverlayConnectionStatus conn;
    if (connected) {
      conn = OverlayConnectionStatus.connected;
    } else if (reconnecting) {
      conn = OverlayConnectionStatus.reconnecting;
    } else {
      conn = OverlayConnectionStatus.disconnected;
    }

    // During 2h warmup: never expose readings to the floating widget.
    if (warming) {
      return OverlayGlucoseData(
        valueMgDl: null,
        unit: unitLabel,
        displayValue: null,
        trend: OverlayGlucoseTrend.unavailable,
        measuredAtIso: null,
        connection: conn,
        warmingUp: true,
        fresh: false,
        range: OverlayGlucoseRange.none,
        targetLow: controller.targetLow,
        targetHigh: controller.targetHigh,
        urgentLow: controller.urgentLowThreshold,
        urgentHigh: controller.urgentHighThreshold,
        history: const [],
        chartMinutes: settings.chartMinutes,
      );
    }

    final sample = controller.homeDisplayedLatest ?? controller.latest;
    final mg = sample == null ? null : AppController.displayMgDl(sample);
    String? display;
    if (mg != null) {
      display = isMmol ? (mg / 18.0182).toStringAsFixed(1) : mg.round().toString();
    }

    final measuredAt = sample?.measuredAt.toLocal();
    final fresh = sample != null &&
        connected &&
        mg != null &&
        measuredAt != null &&
        DateTime.now().difference(measuredAt).abs() <=
            const Duration(minutes: 10) &&
        sample.source.toLowerCase() != 'backfill' &&
        sample.source.toLowerCase() != 'replay';

    // Always ship last 1h so the overlay can switch 10m / 30m / 1h locally.
    const historyWindowMinutes = 60;
    final chartMinutes = settings.chartMinutes;
    final cutoff =
        DateTime.now().subtract(const Duration(minutes: historyWindowMinutes));
    final history = <OverlayHistoryPoint>[];
    for (final row in controller.history) {
      final v = AppController.displayMgDl(row);
      if (v == null) continue;
      final at = row.measuredAt.toLocal();
      if (at.isBefore(cutoff)) continue;
      final src = row.source.toLowerCase();
      if (src == 'replay') continue;
      history.add(
        OverlayHistoryPoint(atIso: at.toIso8601String(), mgDl: v),
      );
    }
    if (history.length > 120) {
      history.removeRange(0, history.length - 120);
    }

    final range = OverlayGlucoseRangeX.classify(
      mgDl: mg,
      targetLow: controller.targetLow,
      targetHigh: controller.targetHigh,
      urgentLow: controller.urgentLowThreshold,
      urgentHigh: controller.urgentHighThreshold,
    );

    return OverlayGlucoseData(
      valueMgDl: mg,
      unit: unitLabel,
      displayValue: display,
      trend: computeOverlayTrend(history),
      measuredAtIso: measuredAt?.toIso8601String(),
      connection: conn,
      warmingUp: false,
      fresh: fresh,
      range: range,
      targetLow: controller.targetLow,
      targetHigh: controller.targetHigh,
      urgentLow: controller.urgentLowThreshold,
      urgentHigh: controller.urgentHighThreshold,
      history: history,
      chartMinutes: chartMinutes,
    );
  }

  void _onOverlayEvent(dynamic event) {
    try {
      final map = _asMap(event);
      if (map == null) return;
      final type = map['type']?.toString();
      switch (type) {
        case OverlayMsg.ready:
          _overlayReady = true;
          unawaited(_share({
            'type': OverlayMsg.settings,
            'payload': _settings.toJson(),
          }));
          unawaited(pushGlucose(force: true));
          break;
        case OverlayMsg.close:
          // Expanded header X — main engine must close the service
          // (overlay isolate cannot call closeOverlay).
          unawaited(controller.floatingWidget.disable());
          break;
        case OverlayMsg.openApp:
          // Main activity is brought forward by the platform when the app
          // is already running; no-op bridge side.
          break;
        case OverlayMsg.position:
          final x = (map['x'] as num?)?.toDouble();
          final y = (map['y'] as num?)?.toDouble();
          if (x != null && y != null && _settings.rememberPosition) {
            unawaited(() async {
              _settings = _settings.copyWith(posX: x, posY: y);
              await _settings.save();
            }());
          }
          break;
        case OverlayMsg.chartRange:
          final minutes = (map['minutes'] as num?)?.toInt();
          if (minutes == 10 || minutes == 30 || minutes == 60) {
            unawaited(updateSettings(
              _settings.copyWith(chartMinutes: minutes),
            ));
          }
          break;
        case OverlayMsg.handshake:
          unawaited(pushGlucose(force: true));
          break;
      }
    } catch (e) {
      debugPrint('[FloatingWidget] overlay event error: $e');
    }
  }

  Future<void> _share(Map<String, dynamic> message) async {
    if (!Platform.isAndroid) return;
    try {
      await FlutterOverlayWindow.shareData(jsonEncode(message));
    } catch (e) {
      debugPrint('[FloatingWidget] share failed: $e');
    }
  }

  Map<String, dynamic>? _asMap(dynamic event) {
    if (event is Map<String, dynamic>) return event;
    if (event is Map) return Map<String, dynamic>.from(event);
    if (event is String) {
      try {
        final decoded = jsonDecode(event);
        if (decoded is Map<String, dynamic>) return decoded;
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return null;
  }

  bool get overlayReady => _overlayReady;
}
