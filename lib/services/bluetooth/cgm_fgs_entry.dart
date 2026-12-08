import 'package:cgm_sdk/cgm_sdk.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import '../glucose/background_glucose_uploader.dart';

/// App-owned FGS entry point (must be top-level + [vm:entry-point]).
///
/// Keeps the process alive for BLE. MySQL upload is triggered when the main
/// isolate queues a new sensor reading (via [onReceiveData]), not on a timer.
@pragma('vm:entry-point')
void cgmAppFgsEntryPoint() {
  FlutterForegroundTask.setTaskHandler(_AppCgmTaskHandler());
}

const _collectingKey = 'cgm_collecting';
const _packageNameKey = 'cgm_package_name';
const _flushSignal = 'cgm_flush_uploads';

class _AppCgmTaskHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    BreadcrumbLog.packageName =
        await FlutterForegroundTask.getData<String>(key: _packageNameKey) ?? '';
    BreadcrumbLog.write('[keepalive] onStart starter=${starter.name}');

    // System restart after process death — bring the main isolate back so BLE
    // collection can resume. Developer starts (user opened the app) skip this.
    if (starter == TaskStarter.system) {
      final collecting = await FlutterForegroundTask.getData<bool>(
        key: _collectingKey,
      );
      if (collecting == true &&
          !await FlutterForegroundTask.isAppOnForeground) {
        BreadcrumbLog.write('[keepalive] → launchApp() for BLE resume');
        FlutterForegroundTask.launchApp();
      }
    }

    // Leftovers from before process death / service restart.
    await BackgroundGlucoseUploader.flushOnce();
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    // Unused — ForegroundTaskEventAction.nothing(). Sync is on-reading.
  }

  @override
  void onReceiveData(Object data) {
    // Main isolate queued a new sensor sample → push pending rows now.
    if (data != _flushSignal) return;
    BackgroundGlucoseUploader.flushOnce();
  }

  @override
  Future<void> onDestroy(DateTime timestamp) async {}
}
