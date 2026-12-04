import 'dart:async';

import 'package:flutter/foundation.dart';

/// Central error sink for fault isolation (Crashlytics-ready later).
void reportAppError(String module, Object error, StackTrace? stack) {
  if (kDebugMode) {
    debugPrint('========================');
    debugPrint('Module: $module');
    debugPrint('Error type: ${error.runtimeType}');
    debugPrint('Time: ${DateTime.now()}');
    debugPrint('Error: $error');
    if (stack != null) {
      debugPrintStack(stackTrace: stack);
    }
    debugPrint('========================');
  }
}

/// Run an async module action without letting failures escape.
Future<T?> runIsolated<T>(
  String module,
  Future<T> Function() action,
) async {
  try {
    return await action();
  } catch (error, stack) {
    reportAppError(module, error, stack);
    return null;
  }
}

/// Fire-and-forget with module isolation — never crashes the caller.
void unawaitedIsolated(String module, Future<void> Function() action) {
  unawaited(() async {
    try {
      await action();
    } catch (error, stack) {
      reportAppError(module, error, stack);
    }
  }());
}
