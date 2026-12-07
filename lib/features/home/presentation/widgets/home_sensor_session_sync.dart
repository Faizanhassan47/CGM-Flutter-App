import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../state/app_controller.dart';

/// On mount / tab focus: hit `sensor_sessions` so Home countdown matches DB.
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
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _verifyFromDb());
  }

  @override
  void didUpdateWidget(covariant HomeSensorSessionSync oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive) {
      _verifyFromDb();
    }
  }

  void _verifyFromDb() {
    if (!widget.isActive || !widget.controller.authenticated) return;
    unawaited(widget.controller.refreshSensorSessionFromDb());
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
