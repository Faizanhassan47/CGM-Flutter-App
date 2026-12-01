import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/floating_widget_settings.dart';
import 'overlay_data_bridge.dart';

/// Manages Android overlay permission, show/hide and resize lifecycle.
class FloatingWidgetService {
  FloatingWidgetService(this.bridge);

  final OverlayDataBridge bridge;
  bool _starting = false;
  bool _confirmedActive = false;
  int _missedActiveChecks = 0;
  Timer? _dismissWatch;

  static const _permissionChannel = MethodChannel('circle/overlay_permission');
  /// One-time unstick after the dismiss-watcher false-hide bug.
  static const _recoverDefaultOnKey =
      'circle_floating_recover_default_on_v1';

  bool get isAndroid => Platform.isAndroid;

  Future<bool> isPermissionGranted() async {
    if (!isAndroid) return false;
    try {
      final native =
          await _permissionChannel.invokeMethod<bool>('canDrawOverlays');
      if (native == true) return true;
    } catch (_) {}
    try {
      return await FlutterOverlayWindow.isPermissionGranted();
    } catch (_) {
      return false;
    }
  }

  /// Opens Android “Display over other apps” for this package.
  Future<bool> requestPermission() async {
    if (!isAndroid) return false;
    if (await isPermissionGranted()) return true;

    try {
      await _permissionChannel.invokeMethod<bool>('openOverlaySettings');
    } catch (e) {
      debugPrint('[FloatingWidget] native openOverlaySettings failed: $e');
      try {
        await FlutterOverlayWindow.requestPermission();
      } catch (e2) {
        debugPrint('[FloatingWidget] plugin requestPermission failed: $e2');
        return false;
      }
    }

    return await isPermissionGranted();
  }

  Future<bool> isActive() async {
    if (!isAndroid) return false;
    try {
      return await FlutterOverlayWindow.isActive();
    } catch (_) {
      return false;
    }
  }

  /// First open after login: show by default and request overlay permission
  /// (same timing idea as notification permission).
  Future<void> bootstrapOnAppOpen() async {
    if (!isAndroid) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      var settings = await FloatingWidgetSettings.load();

      // Recover accounts stuck with enabled=false from the early dismiss watcher.
      if (!(prefs.getBool(_recoverDefaultOnKey) ?? false)) {
        await prefs.setBool(_recoverDefaultOnKey, true);
        if (!settings.enabled) {
          settings = settings.copyWith(enabled: true);
          await settings.save();
          debugPrint('[FloatingWidget] recovered default-on after false hide');
        }
      }

      await bridge.updateSettings(settings);
      if (!settings.enabled) {
        debugPrint('[FloatingWidget] bootstrap skip — user disabled');
        _stopDismissWatch();
        return;
      }

      var permitted = await isPermissionGranted();
      if (!permitted) {
        debugPrint('[FloatingWidget] requesting overlay permission');
        await prefs.setBool(
          FloatingWidgetSettings.permissionPromptedKey,
          true,
        );
        await requestPermission();
        permitted = await isPermissionGranted();
        if (!permitted) {
          debugPrint('[FloatingWidget] permission not granted yet');
          return;
        }
      }

      final shown = await enable(
        settings: settings,
        requestPermissionIfNeeded: false,
      );
      debugPrint('[FloatingWidget] bootstrap show=$shown');
    } catch (e, st) {
      debugPrint('[FloatingWidget] bootstrap failed: $e\n$st');
    }
  }

  /// Enables the overlay. If permission is missing, opens system settings.
  Future<bool> enable({
    required FloatingWidgetSettings settings,
    bool requestPermissionIfNeeded = true,
  }) async {
    if (!isAndroid) return false;
    if (_starting) return false;
    _starting = true;
    try {
      var permitted = await isPermissionGranted();
      if (!permitted && requestPermissionIfNeeded) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(
          FloatingWidgetSettings.permissionPromptedKey,
          true,
        );
        permitted = await requestPermission();
      }
      if (!permitted) {
        await bridge.updateSettings(settings.copyWith(enabled: true));
        return false;
      }
      await bridge.updateSettings(settings.copyWith(enabled: true));
      // Always recreate so Messenger-style drag-to-X dismissConfig is applied.
      await _show(settings, forceRestart: true);
      _missedActiveChecks = 0;
      unawaited(_armDismissWatchAfterActive());
      await bridge.requestHandshake();
      await bridge.pushGlucose(force: true);
      return true;
    } finally {
      _starting = false;
    }
  }

  Future<void> disable() async {
    if (!isAndroid) return;
    _stopDismissWatch();
    _confirmedActive = false;
    _missedActiveChecks = 0;
    try {
      if (await isActive()) {
        await FlutterOverlayWindow.closeOverlay();
      }
    } catch (e) {
      debugPrint('[FloatingWidget] close failed: $e');
    }
    final next = bridge.settings.copyWith(enabled: false);
    await bridge.updateSettings(next);
    await bridge.clearSensitive();
  }

  /// Close overlay on logout without teaching the next account to stay off.
  Future<void> teardownForLogout() async {
    if (!isAndroid) return;
    _stopDismissWatch();
    _confirmedActive = false;
    _missedActiveChecks = 0;
    try {
      if (await isActive()) {
        await FlutterOverlayWindow.closeOverlay();
      }
    } catch (e) {
      debugPrint('[FloatingWidget] logout close failed: $e');
    }
    await bridge.clearSensitive();
    await bridge.updateSettings(const FloatingWidgetSettings());
  }

  /// Persist hide when the bubble was closed (expanded X or confirmed drag-dismiss).
  Future<void> markHiddenFromOverlay() async {
    if (!isAndroid) return;
    _stopDismissWatch();
    _confirmedActive = false;
    _missedActiveChecks = 0;
    final next = bridge.settings.copyWith(enabled: false);
    await bridge.updateSettings(next);
    await bridge.clearSensitive();
    debugPrint('[FloatingWidget] hidden from overlay');
  }

  Future<void> syncIfEnabled() async {
    if (!isAndroid) return;
    final settings = await FloatingWidgetSettings.load();
    await bridge.updateSettings(settings);
    if (!settings.enabled) {
      _stopDismissWatch();
      return;
    }

    final permitted = await isPermissionGranted();
    if (!permitted) {
      // Keep enabled; finish after user returns from system settings.
      return;
    }

    if (!await isActive()) {
      await _show(settings, forceRestart: false);
    }
    _missedActiveChecks = 0;
    unawaited(_armDismissWatchAfterActive());
    await bridge.pushGlucose(force: true);
  }

  Future<void> resizeForMode(
    FloatingWidgetSettings settings, {
    required bool expanded,
  }) async {
    if (!isAndroid) return;
    final w = expanded
        ? settings.expandedWidth()
        : settings.compactLogicalSize();
    final h = expanded
        ? settings.expandedHeight(withChart: settings.showMiniChart)
        : settings.compactLogicalSize();
    try {
      await FlutterOverlayWindow.resizeOverlay(w, h, true);
    } catch (e) {
      debugPrint('[FloatingWidget] resize failed: $e');
    }
  }

  Future<void> _armDismissWatchAfterActive() async {
    // Wait until the service reports active (startup can take a moment).
    for (var i = 0; i < 10; i++) {
      if (!bridge.settings.enabled) return;
      if (await isActive()) {
        _confirmedActive = true;
        _missedActiveChecks = 0;
        _startDismissWatch();
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    debugPrint('[FloatingWidget] overlay never reported active');
  }

  void _startDismissWatch() {
    _dismissWatch?.cancel();
    // Only persist hide after several consecutive misses — isActive() can
    // flap briefly while the overlay is still on screen.
    _dismissWatch = Timer.periodic(const Duration(seconds: 3), (_) async {
      if (!bridge.settings.enabled || !_confirmedActive) return;
      try {
        if (await isActive()) {
          _missedActiveChecks = 0;
          return;
        }
        _missedActiveChecks++;
        if (_missedActiveChecks >= 3) {
          debugPrint('[FloatingWidget] drag-dismiss detected');
          await markHiddenFromOverlay();
        }
      } catch (_) {}
    });
  }

  void _stopDismissWatch() {
    _dismissWatch?.cancel();
    _dismissWatch = null;
  }

  Future<void> _show(
    FloatingWidgetSettings settings, {
    bool forceRestart = false,
  }) async {
    final expanded =
        settings.defaultMode == FloatingWidgetDefaultMode.expanded;
    final w = expanded
        ? settings.expandedWidth()
        : settings.compactLogicalSize();
    final h = expanded
        ? settings.expandedHeight(withChart: settings.showMiniChart)
        : settings.compactLogicalSize();

    OverlayPosition? start;
    if (settings.rememberPosition &&
        settings.posX != null &&
        settings.posY != null) {
      start = OverlayPosition(settings.posX!, settings.posY!);
    }

    if (forceRestart || await isActive()) {
      try {
        await FlutterOverlayWindow.closeOverlay();
      } catch (_) {}
      // Let the Android service fully tear down before re-show.
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }

    debugPrint('[FloatingWidget] showOverlay ${w}x$h (messenger dismiss)');
    // Same pattern as Facebook Messenger chat heads:
    // drag the bubble → X appears bottom-center → drop on X to close.
    await FlutterOverlayWindow.showOverlay(
      height: h,
      width: w,
      alignment: OverlayAlignment.centerRight,
      enableDrag: true,
      flag: OverlayFlag.defaultFlag,
      visibility: NotificationVisibility.visibilityPublic,
      positionGravity: PositionGravity.auto,
      startPosition: start,
      dismissConfig: const OverlayDismissConfig(
        size: 72,
        bottomMargin: 56,
        shape: OverlayDismissShape.circle,
        backgroundColor: Color(0xCC333333),
        iconColor: Color(0xFFFFFFFF),
        iconSize: 28,
        iconStrokeWidth: 4,
        borderWidth: 2,
        borderColor: Color(0x33FFFFFF),
        activeBackgroundColor: Color(0xFFE53935),
        activeIconColor: Color(0xFFFFFFFF),
        activeBorderColor: Color(0xFFFFFFFF),
        activeScale: 1.3,
        hapticFeedback: true,
      ),
      overlayTitle: 'Circle glucose widget',
      overlayContent: 'Live CGM reading overlay is active',
    );
  }
}
