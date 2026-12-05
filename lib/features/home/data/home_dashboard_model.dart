/// Parsed payload from `GET /api/home/dashboard`.
class HomeDashboard {
  const HomeDashboard({
    required this.sensorSession,
    required this.activeSensor,
    required this.latestReading,
    required this.historyRows,
    required this.wellnessToday,
    required this.wellnessReminders,
    required this.fetchedAt,
    this.errors = const {},
  });

  final Map<String, dynamic>? sensorSession;
  final Map<String, dynamic>? activeSensor;
  final Map<String, dynamic>? latestReading;
  final List<Map<String, dynamic>> historyRows;
  final Map<String, dynamic>? wellnessToday;
  final Map<String, dynamic>? wellnessReminders;
  final DateTime fetchedAt;
  final Map<String, dynamic> errors;

  factory HomeDashboard.fromJson(Map<String, dynamic> root) {
    final data = root['data'] is Map
        ? Map<String, dynamic>.from(root['data'] as Map)
        : root;
    final glucose = data['glucose'] is Map
        ? Map<String, dynamic>.from(data['glucose'] as Map)
        : <String, dynamic>{};
    final wellness = data['wellness'] is Map
        ? Map<String, dynamic>.from(data['wellness'] as Map)
        : <String, dynamic>{};
    final historyRaw = glucose['history'];
    final rows = <Map<String, dynamic>>[];
    if (historyRaw is List) {
      for (final row in historyRaw) {
        if (row is Map) rows.add(Map<String, dynamic>.from(row));
      }
    }
    final latest = glucose['latestReading'];
    final errors = root['errors'] is Map
        ? Map<String, dynamic>.from(root['errors'] as Map)
        : <String, dynamic>{};
    final fetched = DateTime.tryParse('${data['fetchedAt'] ?? ''}')?.toUtc() ??
        DateTime.now().toUtc();

    return HomeDashboard(
      sensorSession: data['sensorSession'] is Map
          ? Map<String, dynamic>.from(data['sensorSession'] as Map)
          : null,
      activeSensor: data['activeSensor'] is Map
          ? Map<String, dynamic>.from(data['activeSensor'] as Map)
          : null,
      latestReading:
          latest is Map ? Map<String, dynamic>.from(latest) : null,
      historyRows: rows,
      wellnessToday: wellness['today'] is Map
          ? Map<String, dynamic>.from(wellness['today'] as Map)
          : null,
      wellnessReminders: wellness['reminders'] is Map
          ? Map<String, dynamic>.from(wellness['reminders'] as Map)
          : null,
      fetchedAt: fetched,
      errors: errors,
    );
  }
}
