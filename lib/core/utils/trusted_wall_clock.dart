import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Wall time that ignores user phone-clock jumps (same mono source as warm-up).
///
/// Sensor timestamps are mapped through phone `DateTime.now()` via SDK skew.
/// If the user sets the clock +2h, every reading would be stored +2h ahead.
/// This clock freezes the timeline across jumps so local DB + upload queue keep
/// real elapsed time. When online, [reanchorFromServerUtc] corrects absolute UTC.
class TrustedWallClock {
  TrustedWallClock._();

  static const _channel = MethodChannel('com.aima.circle/trusted_clock');
  static const _wallKey = 'trusted_wall_anchor_utc_ms';
  static const _monoKey = 'trusted_wall_anchor_mono_ms';

  /// Ignore jumps smaller than this (NTP / DST noise).
  static const jumpThreshold = Duration(minutes: 2);

  static int? _monoAtAnchor;
  static DateTime? _wallAtAnchor;
  static int? _elapsedAtReadMs;
  static final Stopwatch _sinceRead = Stopwatch();
  static bool _primed = false;

  static int? get _nowMonoMs {
    final base = _elapsedAtReadMs;
    if (base == null) return null;
    return base + _sinceRead.elapsedMilliseconds;
  }

  static Future<void> prime() async {
    try {
      final raw = await _channel.invokeMethod<dynamic>('elapsedRealtimeMs');
      final ms = raw is int ? raw : int.tryParse('$raw');
      if (ms != null && ms >= 0) {
        _elapsedAtReadMs = ms;
        _sinceRead
          ..reset()
          ..start();
        _primed = true;
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[TrustedWall] elapsedRealtime unavailable: $e');
      }
    }
    if (!_primed) {
      _elapsedAtReadMs ??= 0;
      if (!_sinceRead.isRunning) _sinceRead.start();
      _primed = true;
    }

    final mono = _nowMonoMs ?? 0;
    final wall = DateTime.now().toUtc();

    if (_wallAtAnchor == null || _monoAtAnchor == null) {
      await _restoreOrInit(mono: mono, wall: wall);
      return;
    }

    // Reboot: mono went backwards — re-anchor carefully.
    if (mono < _monoAtAnchor!) {
      await _setAnchor(wall: wall, mono: mono, reason: 'reboot');
      return;
    }

    final expected = _wallAtAnchor!.add(
      Duration(milliseconds: mono - _monoAtAnchor!),
    );
    final jump = wall.difference(expected);
    if (jump.abs() >= jumpThreshold) {
      // Phone clock changed — keep previous timeline (do not follow new wall).
      if (kDebugMode) {
        debugPrint(
          '[TrustedWall] clock jump ${jump.inMinutes}m ignored — '
          'keeping trusted timeline',
        );
      }
      return;
    }

    // Healthy: gently track wall to limit long-term drift.
    await _setAnchor(wall: wall, mono: mono, reason: 'track');
  }

  static Future<void> _restoreOrInit({
    required int mono,
    required DateTime wall,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final savedWall = prefs.getInt(_wallKey);
    final savedMono = prefs.getInt(_monoKey);
    if (savedWall != null && savedMono != null) {
      _wallAtAnchor = DateTime.fromMillisecondsSinceEpoch(
        savedWall,
        isUtc: true,
      );
      _monoAtAnchor = savedMono;
      if (mono < savedMono) {
        // Reboot after persist — absolute UTC unknown offline; use wall once.
        await _setAnchor(wall: wall, mono: mono, reason: 'reboot-restore');
        return;
      }
      // Detect jump since last process using saved anchors.
      final expected = _wallAtAnchor!.add(
        Duration(milliseconds: mono - savedMono),
      );
      final jump = wall.difference(expected);
      if (jump.abs() >= jumpThreshold) {
        if (kDebugMode) {
          debugPrint(
            '[TrustedWall] jump ${jump.inMinutes}m on cold start — '
            'keeping saved timeline',
          );
        }
        return;
      }
      await _setAnchor(wall: wall, mono: mono, reason: 'restore-track');
      return;
    }
    await _setAnchor(wall: wall, mono: mono, reason: 'init');
  }

  static Future<void> _setAnchor({
    required DateTime wall,
    required int mono,
    required String reason,
  }) async {
    _wallAtAnchor = wall.toUtc();
    _monoAtAnchor = mono;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_wallKey, _wallAtAnchor!.millisecondsSinceEpoch);
    await prefs.setInt(_monoKey, mono);
    if (kDebugMode && reason != 'track') {
      debugPrint('[TrustedWall] anchor ($reason) wall=$_wallAtAnchor');
    }
  }

  /// Re-sync absolute UTC when the backend is reachable (e.g. Date header / session).
  static Future<void> reanchorFromServerUtc(DateTime serverUtc) async {
    await prime();
    final mono = _nowMonoMs ?? 0;
    await _setAnchor(
      wall: serverUtc.toUtc(),
      mono: mono,
      reason: 'server',
    );
  }

  /// Trusted "now" — continuous across phone clock changes.
  static DateTime nowUtc() {
    final mono = _nowMonoMs;
    if (_wallAtAnchor == null || _monoAtAnchor == null || mono == null) {
      return DateTime.now().toUtc();
    }
    if (mono < _monoAtAnchor!) {
      return DateTime.now().toUtc();
    }
    return _wallAtAnchor!.add(
      Duration(milliseconds: mono - _monoAtAnchor!),
    );
  }

  static DateTime nowLocal() => nowUtc().toLocal();

  /// Offset to apply to a stamp that was produced with phone wall clock.
  /// `corrected = phoneStamp + correction`.
  static Duration phoneClockCorrection() {
    return nowUtc().difference(DateTime.now().toUtc());
  }

  /// Correct a DateTime that was derived from the (possibly faked) phone clock.
  static DateTime correct(DateTime phoneDerived) {
    return phoneDerived.toUtc().add(phoneClockCorrection()).toLocal();
  }

  static DateTime correctUtc(DateTime phoneDerived) {
    return phoneDerived.toUtc().add(phoneClockCorrection());
  }
}
