import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../state/app_controller.dart';
import '../../data/home_repository.dart';

/// On first mount (and pull-to-refresh via parent): load Home dashboard once.
/// Tab re-focus with a fresh cache does **not** re-hit the network.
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
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadHome(force: false));
  }

  @override
  void didUpdateWidget(covariant HomeSensorSessionSync oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive) {
      // Return to Home tab: use cache when fresh; otherwise one dashboard call.
      _loadHome(force: false);
    }
  }

  void _loadHome({required bool force}) {
    if (!widget.isActive || !widget.controller.authenticated) return;
    if (!force && HomeRepository.instance.hasFreshCache) return;
    unawaited(widget.controller.ensureHomeReadingsLoaded(force: force));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
