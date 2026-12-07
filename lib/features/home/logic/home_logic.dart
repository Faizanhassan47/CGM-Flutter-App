/// Home feature logic barrel.
///
/// Warm-up / sensor session rules:
/// - Source of truth for "already active" is `sensor_sessions.status`
///   (`active` / `ended`) from the Node API — not a local wear+120m invent.
/// - Countdown helpers live in [AppController] and [SensorSessionStore].
/// - [HomeScreen] must not show the warm-up card when the DB session is active.
///
/// Domain:
/// - [GlucoseUnitConverter]
/// - [GlucoseStatistics]
/// - [SensorStatusResolver]
library;

export '../domain/glucose_statistics.dart';
export '../domain/glucose_unit_converter.dart';
export '../domain/sensor_status_resolver.dart';
export '../data/sensor_session_store.dart';
