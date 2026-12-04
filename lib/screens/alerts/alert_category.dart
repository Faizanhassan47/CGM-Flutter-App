enum AlertCategory { critical, warning }

AlertCategory classifyAlert(Map<dynamic, dynamic> alert) {
  // Meal / water reminders always belong under Warning.
  if (_isWellnessReminder(alert)) return AlertCategory.warning;
  if (_isGlucoseMonitorAlert(alert) || _hasCriticalSeverity(alert)) {
    return AlertCategory.critical;
  }
  return AlertCategory.warning;
}

bool _isWellnessReminder(Map<dynamic, dynamic> alert) {
  final id = '${alert['id'] ?? alert['Id'] ?? ''}'.toLowerCase();
  if (id.startsWith('meal:') ||
      id.startsWith('water:') ||
      id.startsWith('wellness:') ||
      id.contains('wellness_meal') ||
      id.contains('wellness_water')) {
    return true;
  }

  final type = [
    alert['alertType'],
    alert['AlertType'],
    alert['type'],
    alert['Type'],
    alert['source'],
    alert['payload'],
  ].whereType<Object>().join(' ').toLowerCase();

  if (type.contains('wellness') ||
      type.contains('meal') ||
      type.contains('water') ||
      type.contains('hydration')) {
    return true;
  }

  final text = _searchableText(alert);
  return text.contains('meal reminder') ||
      text.contains('hydration reminder') ||
      text.contains('time to drink water') ||
      text.contains('have you eaten') ||
      text.contains('wellness:') ||
      (text.contains('water') && text.contains('reminder')) ||
      (text.contains('meal') &&
          (text.contains('reminder') ||
              text.contains('time for') ||
              text.contains('eaten')));
}

bool _isGlucoseMonitorAlert(Map<dynamic, dynamic> alert) {
  if (_isWellnessReminder(alert)) return false;
  final text = _searchableText(alert);
  return text.contains('glucose') ||
      text.contains('cgm') ||
      text.contains('hypogly') ||
      text.contains('hypergly') ||
      text.contains('urgentlow') ||
      text.contains('urgenthigh') ||
      text.contains('urgent low') ||
      text.contains('urgent high');
}

bool _hasCriticalSeverity(Map<dynamic, dynamic> alert) {
  if (_isWellnessReminder(alert)) return false;
  final flag = alert['isCritical'] ?? alert['IsCritical'];
  final severity = (alert['severity'] ?? alert['Severity'] ?? '')
      .toString()
      .toLowerCase();
  return flag == true || flag == 1 || flag == '1' || severity == 'critical';
}

String _searchableText(Map<dynamic, dynamic> alert) {
  return [
    alert['id'],
    alert['Id'],
    alert['title'],
    alert['Title'],
    alert['message'],
    alert['Message'],
    alert['alertType'],
    alert['AlertType'],
    alert['type'],
    alert['Type'],
    alert['payload'],
    alert['source'],
  ].whereType<Object>().join(' ').toLowerCase();
}
