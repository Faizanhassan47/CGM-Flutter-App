import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';
import '../../data/home_repository.dart';
import '../../../wellness/presentation/meal_reminders_screen.dart';
import '../../../wellness/presentation/water_reminders_screen.dart';
import '../../../wellness/presentation/wellness_screen.dart';
class ReminderHomeCards extends StatefulWidget {
  const ReminderHomeCards({required this.api});
  final dynamic api;
  @override
  State<ReminderHomeCards> createState() => ReminderHomeCardsState();
}

class ReminderHomeCardsState extends State<ReminderHomeCards> {
  Map<String, dynamic>? summary;
  String mealNext = '';
  String waterNext = '';
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      // Share Home dashboard in-flight / cache — avoid getWellnessToday + reminders.
      Map<String, dynamic>? value;
      Map<String, dynamic>? reminders;
      final repo = HomeRepository.instance;
      final cached = repo.cached;
      if (cached?.wellnessToday != null && cached?.wellnessReminders != null) {
        value = cached!.wellnessToday;
        reminders = cached.wellnessReminders;
      } else {
        try {
          final dash = await repo.loadDashboard(api: widget.api);
          value = dash.wellnessToday;
          reminders = dash.wellnessReminders;
        } catch (_) {
          value = await widget.api.getWellnessToday();
          reminders = await widget.api.getWellnessReminders();
        }
      }
      if (!mounted) return;
      setState(() {
        summary = value;
        mealNext = _nextMeal(reminders?['schedules']);
        waterNext = _nextWater(reminders?['settings']);
      });
    } catch (_) {}
  }

  String _nextMeal(dynamic raw) {
    final now = TimeOfDay.now();
    final minutesNow = now.hour * 60 + now.minute;
    var best = 24 * 60 + 1;
    String label = '';
    for (final item in (raw as List?) ?? const []) {
      final map = item is Map ? item : null;
      if (map == null) continue;
      final parts = '${map['reminderTime'] ?? ''}'.split(':');
      if (parts.length < 2) continue;
      final mins =
          (int.tryParse(parts[0]) ?? 0) * 60 + (int.tryParse(parts[1]) ?? 0);
      final delta = mins >= minutesNow
          ? mins - minutesNow
          : mins + 24 * 60 - minutesNow;
      if (delta < best) {
        best = delta;
        label =
            '${map['customName'] ?? map['mealType'] ?? 'Meal'} · ${parts[0].padLeft(2, '0')}:${parts[1].padLeft(2, '0')}';
      }
    }
    return label;
  }

  String _nextWater(dynamic raw) {
    if (raw is! Map) return '';
    if (raw['waterEnabled'] == false) return '';
    final interval =
        int.tryParse('${raw['waterIntervalMinutes'] ?? 120}') ?? 120;
    if (raw['quietHoursEnabled'] != false &&
        _inQuiet(
          '${raw['quietStart'] ?? '22:00'}',
          '${raw['quietEnd'] ?? '07:00'}',
        )) {
      return 'Quiet until ${raw['quietEnd'] ?? '07:00'}';
    }
    if (interval <= 0) return '';
    return 'Every $interval min';
  }

  bool _inQuiet(String start, String end) {
    int minutes(String value) {
      final parts = value.split(':');
      if (parts.length < 2) return 0;
      return (int.tryParse(parts[0]) ?? 0) * 60 + (int.tryParse(parts[1]) ?? 0);
    }

    final now = DateTime.now().hour * 60 + DateTime.now().minute;
    final from = minutes(start);
    final to = minutes(end);
    if (from == to) return false;
    if (from < to) return now >= from && now < to;
    return now >= from || now < to;
  }

  @override
  Widget build(BuildContext context) {
    final meals = (summary?['meals'] as List?)?.length ?? 0;
    final water = (summary?['waterMl'] as num?)?.toInt() ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Today',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 10),
        _glanceRow(
          context,
          Icons.restaurant_outlined,
          AppColors.primary,
          'Meals',
          '$meals logged',
          mealNext,
          MealRemindersScreen(api: widget.api),
        ),
        const SizedBox(height: 8),
        _glanceRow(
          context,
          Icons.water_drop_outlined,
          AppColors.primary,
          'Water',
          '$water mL',
          waterNext,
          WaterRemindersScreen(api: widget.api),
        ),
      ],
    );
  }

  Widget _glanceRow(
    BuildContext context,
    IconData icon,
    Color color,
    String title,
    String value,
    String next,
    Widget page,
  ) {
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () =>
            Navigator.push(context, MaterialPageRoute(builder: (_) => page)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: color.withValues(alpha: 0.12),
                child: Icon(icon, color: color, size: 18),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    if (next.isNotEmpty)
                      Text(
                        next,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
              Text(
                value,
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Icon(Icons.chevron_right, color: AppColors.textSecondary),
            ],
          ),
        ),
      ),
    );
  }

  Widget _card(
    BuildContext context,
    IconData icon,
    Color color,
    String title,
    String value,
    String action,
    Widget page,
  ) => Card(
    child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () =>
          Navigator.push(context, MaterialPageRoute(builder: (_) => page)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 20,
              backgroundColor: color.withValues(alpha: 0.12),
              foregroundColor: color,
              child: Icon(icon, size: 21),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              value,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              action,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class WellnessHomeCard extends StatefulWidget {
  const WellnessHomeCard({required this.api});
  final dynamic api;
  @override
  State<WellnessHomeCard> createState() => WellnessHomeCardState();
}

class WellnessHomeCardState extends State<WellnessHomeCard> {
  Map<String, dynamic>? summary;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      Map<String, dynamic>? value = HomeRepository.instance.cached?.wellnessToday;
      if (value == null) {
        try {
          value = (await HomeRepository.instance.loadDashboard(api: widget.api))
              .wellnessToday;
        } catch (_) {
          value = await widget.api.getWellnessToday();
        }
      }
      if (mounted) setState(() => summary = value);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final meals = (summary?['meals'] as List?)?.length ?? 0;
    final water = (summary?['waterMl'] as num?)?.toInt() ?? 0;
    return Card(
      child: ListTile(
        leading: const Icon(Icons.health_and_safety_outlined),
        title: const Text('Daily Wellness'),
        subtitle: Text('$meals meals logged  Ã¢â‚¬Â¢  $water mL water'),
        trailing: TextButton(
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => WellnessScreen(api: widget.api)),
          ),
          child: const Text('Open'),
        ),
      ),
    );
  }
}