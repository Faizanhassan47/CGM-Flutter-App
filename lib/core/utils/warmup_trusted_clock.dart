import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Warm-up countdown that ignores phone wall-clock tampering.
///
/// Users can set the device clock +2h to skip a wall-clock timer. This class
/// anchors remaining time to [SystemClock.elapsedRealtime] (Android) /
/// [ProcessInfo.systemUptime] (iOS), which do not jump when the user changes
/// the clock. Server `remainingSeconds` re-anchors whenever we get a session.
class WarmupTrustedClock {
  WarmupTrustedClock._();

  static const _channel = MethodChannel('com.aima.circle/trusted_clock');

  static const _endsKey = 'warmup_trusted_ends_at';
  static const _anchorElapsedKey = 'warmup_trusted_anchor_elapsed_ms';
  static const _anchorRemainingKey = 'warmup_trusted_anchor_remaining_sec';
  static const _accountKey = 'warmup_trusted_account';

  static int? _elapsedAtReadMs;
  static final Stopwatch _sinceRead = Stopwatch();
  static bool _primed = false;

  static DateTime? _endsAtUtc;
  static int? _anchorElapsedMs;
  static int? _anchorRemainingSec;
  static String _account = '';

  /// Best-effort monotonic milliseconds since boot (cached + Stopwatch).
  static int? get _nowElapsedMs {
    final base = _elapsedAtReadMs;
    if (base == null) return null;
    return base + _sinceRead.elapsedMilliseconds;
  }

  /// Refresh the platform monotonic clock. Call on app start / resume / tick.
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
        debugPrint('[WarmupClock] platform elapsedRealtime unavailable: $e');
      }
    }
    if (!_primed) {
      // Fallback: still track relative time within this process.
      _elapsedAtReadMs ??= 0;
      if (!_sinceRead.isRunning) _sinceRead.start();
      _primed = true;
    }
  }

  /// Restore anchors from prefs (call after login / cold start).
  static Future<void> restore({String? accountId}) async {
    await prime();
    final prefs = await SharedPreferences.getInstance();
    final account = (accountId ?? '').trim().toLowerCase();
    final stored = (prefs.getString(_accountKey) ?? '').trim().toLowerCase();
    if (account.isNotEmpty && stored.isNotEmpty && stored != account) {
      await clear();
      return;
    }
    final endsRaw = prefs.getString(_endsKey);
    final ends = endsRaw == null ? null : DateTime.tryParse(endsRaw)?.toUtc();
    final anchorElapsed = prefs.getInt(_anchorElapsedKey);
    final anchorRem = prefs.getInt(_anchorRemainingKey);
    if (ends == null || anchorElapsed == null || anchorRem == null) return;

    final nowElapsed = _nowElapsedMs;
    // Reboot resets elapsedRealtime — keep last known remaining (do NOT trust
    // wall clock; that is the tamper vector). Clinically safer to slightly
    // extend warm-up after reboot than to allow a skip.
    if (nowElapsed != null && nowElapsed < anchorElapsed) {
      await anchor(
        endsAtUtc: ends,
        remainingSeconds: anchorRem,
        accountId: account.isNotEmpty ? account : stored,
      );
      return;
    }

    _endsAtUtc = ends;
    _anchorElapsedMs = anchorElapsed;
    _anchorRemainingSec = anchorRem;
    _account = stored;
  }

  /// Set / refresh the trusted remaining from server or activation.
  static Future<void> anchor({
    required DateTime endsAtUtc,
    required int remainingSeconds,
    String? accountId,
  }) async {
    await prime();
    final nowElapsed = _nowElapsedMs ?? 0;
    final rem = remainingSeconds < 0 ? 0 : remainingSeconds;
    _endsAtUtc = endsAtUtc.toUtc();
    _anchorElapsedMs = nowElapsed;
    _anchorRemainingSec = rem;
    final account = (accountId ?? _account).trim().toLowerCase();
    _account = account;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_endsKey, _endsAtUtc!.toIso8601String());
    await prefs.setInt(_anchorElapsedKey, nowElapsed);
    await prefs.setInt(_anchorRemainingKey, rem);
    if (account.isNotEmpty) {
      await prefs.setString(_accountKey, account);
    }
  }

  /// Anchor from a session map (`warmupEndsAt` + `remainingSeconds`).
  ///
  /// Set [fromServer] when the payload came from a live API response. Only then
  /// may `remainingSeconds: 0` end warm-up. Offline/local files can contain a
  /// wall-clock zero after the user advanced the phone time — those must not
  /// clear the timer when there is no internet to verify.
  static Future<void> anchorFromSession(
    Map<String, dynamic>? session, {
    String? accountId,
    bool fromServer = false,
  }) async {
    if (session == null) return;
    final status = '${session['status'] ?? ''}'.toLowerCase();
    if (status == 'active' || status == 'ended') {
      await clear();
      return;
    }
    final endsRaw = session['warmupEndsAt'] ?? session['warmup_ends_at'];
    final ends = DateTime.tryParse('$endsRaw')?.toUtc();
    if (ends == null) return;

    final rem = session['remainingSeconds'] ?? session['remaining_seconds'];
    final int remSec;
    if (rem is num) {
      var sec = rem.round() < 0 ? 0 : rem.round();
      // Offline file / wall-clock zero while still warming_up — do not finish.
      if (sec <= 0 && status == 'warming_up' && !fromServer) {
        if (hasAnchor && isStillWarming(endsAtUtcFallback: ends)) {
          return;
        }
        sec = _conservativeRemaining(session, ends);
      }
      remSec = sec;
    } else {
      var wall = ends.difference(DateTime.now().toUtc()).inSeconds;
      if (wall <= 0 && status == 'warming_up') {
        if (hasAnchor && isStillWarming(endsAtUtcFallback: ends)) {
          return;
        }
        wall = _conservativeRemaining(session, ends);
      }
      remSec = wall < 0 ? 0 : wall;
    }
    await anchor(
      endsAtUtc: ends,
      remainingSeconds: remSec,
      accountId: accountId,
    );
  }

  /// Full activated→ends window (or 1s). Used when wall/file says 0 offline.
  static int _conservativeRemaining(
    Map<String, dynamic> session,
    DateTime ends,
  ) {
    final actRaw = session['activatedAt'] ??
        session['activated_at'] ??
        session['startedAt'];
    final act = DateTime.tryParse('$actRaw')?.toUtc();
    if (act != null) {
      final full = ends.difference(act).inSeconds;
      if (full > 0) return full;
    }
    return 1;
  }

  static Future<void> clear() async {
    _endsAtUtc = null;
    _anchorElapsedMs = null;
    _anchorRemainingSec = null;
    _account = '';
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_endsKey);
    await prefs.remove(_anchorElapsedKey);
    await prefs.remove(_anchorRemainingKey);
    await prefs.remove(_accountKey);
  }

  /// Trusted remaining warm-up time. Prefers monotonic anchor; never finishes
  /// from phone wall clock alone (anti-tamper).
  static Duration remaining({DateTime? endsAtUtcFallback}) {
    final nowElapsed = _nowElapsedMs;
    if (_anchorElapsedMs != null &&
        _anchorRemainingSec != null &&
        nowElapsed != null) {
      // Reboot / clock reset already handled in [restore].
      if (nowElapsed >= _anchorElapsedMs!) {
        final consumedSec =
            ((nowElapsed - _anchorElapsedMs!) / 1000).floor();
        final left = _anchorRemainingSec! - consumedSec;
        return Duration(seconds: left > 0 ? left : 0);
      }
    }

    final ends = _endsAtUtc ?? endsAtUtcFallback?.toUtc();
    if (ends == null) return Duration.zero;
    final wallLeft = ends.difference(DateTime.now().toUtc());
    if (wallLeft > Duration.zero) return wallLeft;
    // Wall says done but no monotonic proof — keep warm-up active until the
    // server re-anchors remainingSeconds to 0 (or mono timer reaches 0).
    if (!hasAnchor) return const Duration(seconds: 1);
    return Duration.zero;
  }

  static bool get hasAnchor =>
      _anchorElapsedMs != null && _anchorRemainingSec != null;

  static DateTime? get endsAtUtc => _endsAtUtc;

  /// True while trusted remaining > 0 (clock change cannot force this false).
  static bool isStillWarming({DateTime? endsAtUtcFallback}) =>
      remaining(endsAtUtcFallback: endsAtUtcFallback) > Duration.zero;
}
