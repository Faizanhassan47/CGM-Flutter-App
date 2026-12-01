import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';

import '../models/floating_widget_settings.dart';
import '../models/overlay_glucose_data.dart';
import '../services/overlay_data_bridge.dart';
import 'compact_glucose_widget.dart';
import 'expanded_glucose_widget.dart';

/// Root UI for the overlay Flutter engine.
class FloatingGlucoseWidget extends StatefulWidget {
  const FloatingGlucoseWidget({super.key});

  @override
  State<FloatingGlucoseWidget> createState() => _FloatingGlucoseWidgetState();
}

class _FloatingGlucoseWidgetState extends State<FloatingGlucoseWidget> {
  OverlayGlucoseData _data = OverlayGlucoseData.empty();
  FloatingWidgetSettings _settings = const FloatingWidgetSettings();
  bool _expanded = false;
  StreamSubscription<dynamic>? _sub;
  Timer? _ageTimer;

  @override
  void initState() {
    super.initState();
    _expanded =
        _settings.defaultMode == FloatingWidgetDefaultMode.expanded;
    _sub = FlutterOverlayWindow.overlayListener.listen(_onMessage);
    _ageTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_send({'type': OverlayMsg.ready}));
      unawaited(_applyWindowSize());
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _ageTimer?.cancel();
    super.dispose();
  }

  void _onMessage(dynamic event) {
    final map = _asMap(event);
    if (map == null) return;
    final type = map['type']?.toString();
    switch (type) {
      case OverlayMsg.glucose:
        final payload = map['payload'];
        if (payload is Map) {
          setState(() {
            _data = OverlayGlucoseData.fromJson(
              Map<String, dynamic>.from(payload),
            );
          });
        }
        break;
      case OverlayMsg.settings:
        final payload = map['payload'];
        if (payload is Map) {
          final next = FloatingWidgetSettings.fromJson(
            Map<String, dynamic>.from(payload),
          );
          setState(() {
            _settings = next;
            if (!_expanded &&
                next.defaultMode == FloatingWidgetDefaultMode.expanded) {
              // Keep current interaction mode; only seed on first load.
            }
          });
          unawaited(_applyWindowSize());
        }
        break;
      case OverlayMsg.clear:
        setState(() => _data = OverlayGlucoseData.empty());
        break;
      case OverlayMsg.handshake:
        unawaited(_send({'type': OverlayMsg.ready}));
        break;
    }
  }

  Future<void> _applyWindowSize() async {
    final w = _expanded
        ? _settings.expandedWidth()
        : _settings.compactLogicalSize();
    final h = _expanded
        ? _settings.expandedHeight(withChart: _settings.showMiniChart)
        : _settings.compactLogicalSize();
    try {
      // Disable drag while expanded so header X / collapse taps are reliable.
      await FlutterOverlayWindow.resizeOverlay(w, h, !_expanded);
    } catch (_) {}
  }

  Future<void> _expand() async {
    setState(() => _expanded = true);
    await _applyWindowSize();
    await _send({
      'type': OverlayMsg.mode,
      'payload': {'expanded': true},
    });
  }

  Future<void> _collapse() async {
    setState(() => _expanded = false);
    await _applyWindowSize();
    await _send({
      'type': OverlayMsg.mode,
      'payload': {'expanded': false},
    });
  }

  Future<void> _openApp() async {
    await _send({'type': OverlayMsg.openApp});
    try {
      // Bringing the host app forward is handled by tapping the overlay
      // notification / launcher; collapse after request.
      await _collapse();
    } catch (_) {}
  }

  Future<void> _send(Map<String, dynamic> message) async {
    try {
      await FlutterOverlayWindow.shareData(jsonEncode(message));
    } catch (_) {}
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

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: _expanded
          ? ExpandedGlucoseWidget(
              data: _data,
              settings: _settings,
              onCollapse: () => unawaited(_collapse()),
              onOpenApp: () => unawaited(_openApp()),
              onChartRangeChanged: (minutes) => unawaited(
                _send({
                  'type': OverlayMsg.chartRange,
                  'minutes': minutes,
                }),
              ),
            )
          : CompactGlucoseWidget(
              data: _data,
              settings: _settings,
              onTap: () => unawaited(_expand()),
            ),
    );
  }
}
