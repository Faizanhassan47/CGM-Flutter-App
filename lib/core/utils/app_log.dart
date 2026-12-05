import 'package:flutter/foundation.dart';

/// Debug/profile-only logging — no-ops in release to cut CPU/I/O on low-RAM phones.
void appLog(String message) {
  if (kDebugMode) {
    debugPrint(message);
  }
}
