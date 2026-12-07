import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../state/app_controller.dart';
import '../../data/home_repository.dart';

/// On first mount / Home tab focus: load dashboard and auto-recover BLE
/// when paired but GATT is down, or GATT is up with a stale last reading.
class HomeSensorSessionSync extends StatefulWidget {
  const HomeSensorSessionSync({
    super.key,
    required this.controller,
    required this.isActive,
    required this.child,
  });

  final AppController controller;
  final bool isActive;
  final Widget child;

  @override
  State<HomeSensorSessionSync> createState() => _HomeSensorSessionSyncState();
}

class _HomeSensorSessionSyncState extends State<HomeSensorSessionSync> {
  DateTime? _lastAutoReconnectAt;
  Timer? _retryTimer;
  bool _recoverInFlight = false;

  @override
  void initState() {
    super.initState();
    widget.controller.telemetryRevision.addListener(_onTelemetry);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadHome(force: false);
      _maybeRecoverLink();
      _syncRetryTimer();
    });
  }

  @override
  void didUpdateWidget(covariant HomeSensorSessionSync oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.telemetryRevision.removeListener(_onTelemetry);
      widget.controller.telemetryRevision.addListener(_onTelemetry);
    }
    if (widget.isActive && !oldWidget.isActive) {
      _loadHome(force: false);
      _maybeRecoverLink();
    }
    _syncRetryTimer();
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    widget.controller.telemetryRevision.removeListener(_onTelemetry);
    super.dispose();
  }

  void _onTelemetry() {
    if (!mounted) return;
    _maybeRecoverLink();
    _syncRetryTimer();
  }

  void _loadHome({required bool force}) {
    if (!widget.isActive || !widget.controller.authenticated) return;
    if (!force && HomeRepository.instance.hasFreshCache) return;
    unawaited(widget.controller.ensureHomeReadingsLoaded(force: force));
  }

  /// GATT down, or GATT up but no live glucose for >10 min.
  bool get _needsRecover {
    final c = widget.controller;
    if (!widget.isActive || !c.authenticated) return false;
    if (!c.hasPairedSensor) return false;
    if (!c.bluetoothAdapterOn) return false;
    if (!c.isSdkBleLinked) return true;
    return c.isLiveGlucoseStale;
  }

  void _syncRetryTimer() {
    if (!_needsRecover) {
      _retryTimer?.cancel();
      _retryTimer = null;
      return;
    }
    if (_retryTimer?.isActive == true) return;
    _retryTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      _maybeRecoverLink();
    });
  }

  void _maybeRecoverLink() {
    if (!_needsRecover) return;
    if (_recoverInFlight) return;

    final now = DateTime.now();
    final last = _lastAutoReconnectAt;
    if (last != null && now.difference(last) < const Duration(seconds: 12)) {
      return;
    }
    _lastAutoReconnectAt = now;
    _recoverInFlight = true;
    final c = widget.controller;
    final staleWhileLinked = c.isLiveGlucoseStale;
    unawaited(() async {
      try {
        if (staleWhileLinked) {
          // GATT still up — only pull a reading. Never reconnect here: that
          // disconnects a healthy link (pull-to-refresh / Home focus flap).
          debugPrint('[HOME] GATT linked but live stale — instant pull only');
          await c.refreshLiveGlucose();
        } else if (!c.isSdkBleLinked) {
          debugPrint('[HOME] GATT down — restore sensor link');
          await c.reconnectSensor();
        }
      } catch (e) {
        debugPrint('[HOME] auto-recover failed: $e');
      } finally {
        _recoverInFlight = false;
        if (mounted) _syncRetryTimer();
      }
    }());
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
