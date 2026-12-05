import 'package:flutter/material.dart';
import '../../../services/api_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_loading.dart';
import '../../../core/widgets/page_top_bar.dart';
import '../../../services/notification_service.dart';

class MealRemindersScreen extends StatefulWidget {
  const MealRemindersScreen({super.key, required this.api, this.embedded = false});
  final ApiService api;
  final bool embedded;

  @override
  State<MealRemindersScreen> createState() => _MealRemindersScreenState();
}

class _MealRemindersScreenState extends State<MealRemindersScreen> {
  static const coral = Color(0xFFFF3B3B);
  static const ink = Color(0xFF10203A);
  List<dynamic> schedules = [];
  bool loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final response = await widget.api.getWellnessReminders();
      if (!mounted) return;
      setState(() {
        schedules = (response['schedules'] as List?) ?? [];
        loading = false;
      });
      // Reschedule on-device meal reminders after load.
      await _reschedule();
    } catch (error) {
      if (!mounted) return;
      setState(() => loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not load meal reminders: $error')),
      );
    }
  }

  Future<void> _reschedule() async {
    try {
      final response = await widget.api.getWellnessReminders();
      final settings =
          (response['settings'] as Map?)?.cast<String, dynamic>() ?? {};
      final scheds = (response['schedules'] as List?) ?? schedules;
      await NotificationService.instance.scheduleWellness(
        settings: settings,
        schedules: scheds,
      );
    } catch (_) {}
  }

  Future<void> _add() async {
    final name = TextEditingController();
    final time = TextEditingController(text: '15:00');
    final result = await showModalBottomSheet<Map<String, String>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          12,
          20,
          MediaQuery.viewInsetsOf(sheetContext).bottom + 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.black12,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'Add custom meal',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: ink,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Choose a name and time for your reminder.',
              style: TextStyle(color: Colors.black54),
            ),
            const SizedBox(height: 18),
            TextField(
              controller: name,
              decoration: const InputDecoration(
                labelText: 'Meal name',
                prefixIcon: Icon(Icons.restaurant_outlined),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: time,
              decoration: const InputDecoration(
                labelText: 'Time (HH:mm)',
                prefixIcon: Icon(Icons.schedule_outlined),
              ),
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () {
                  if (name.text.trim().isNotEmpty)
                    Navigator.pop(sheetContext, {
                      'name': name.text.trim(),
                      'time': time.text.trim(),
                    });
                },
                child: const Text('Add reminder'),
              ),
            ),
          ],
        ),
      ),
    );
    // Dispose after the sheet finishes closing — disposing immediately on
    // Cancel crashes the TextFields still in the exit animation.
    Future<void>.delayed(const Duration(milliseconds: 300), () {
      name.dispose();
      time.dispose();
    });
    if (result == null) return;
    try {
      final row = await widget.api.createMealReminderSchedule({
        'mealType': 'Custom',
        'customName': result['name'],
        'reminderTime': result['time'],
        'daysOfWeek': '0,1,2,3,4,5,6',
        'enabled': true,
      });
      if (mounted) setState(() => schedules.add(row));
      await _reschedule();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not add reminder: $error')),
      );
    }
  }

  String _displayTime(dynamic value) {
    final raw = '$value';
    final parts = raw.split(':');
    if (parts.length < 2) return raw;
    final hour = int.tryParse(parts[0]) ?? 0;
    final minute = parts[1].padLeft(2, '0');
    return '${hour == 0 ? 12 : (hour > 12 ? hour - 12 : hour)}:$minute ${hour >= 12 ? 'PM' : 'AM'}';
  }

  @override
  Widget build(BuildContext context) {
    if (loading) {
      const body = AppLoadingBody(message: 'Loading...');
      return widget.embedded ? body : const Scaffold(body: body);
    }
    final content = RefreshIndicator(
        color: AppColors.primary,
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          children: [
            _hero(),
            const SizedBox(height: 26),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Your schedule',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: ink,
                  ),
                ),
                Text(
                  '${schedules.length} reminders',
                  style: const TextStyle(color: Colors.black54),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (schedules.isEmpty)
              _empty()
            else
              ...schedules.map(_scheduleCard),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: _add,
              icon: const Icon(Icons.add),
              label: const Text('Add custom meal'),
              style: OutlinedButton.styleFrom(
                foregroundColor: coral,
                side: const BorderSide(color: coral),
                padding: const EdgeInsets.symmetric(vertical: 15),
              ),
            ),
            const SizedBox(height: 14),
            const Card(
              child: ListTile(
                leading: Icon(Icons.info_outline, color: coral),
                title: Text(
                  'Small, consistent routines help',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  'Reminders are wellness prompts. Adjust them to your personal routine.',
                ),
              ),
            ),
          ],
        ),
      );
    if (widget.embedded) return content;
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: PageTopBar(
                title: 'Meals',
                subtitle: 'Reminder times for the day',
                leading: PageTopAction(icon: Icons.chevron_left, onPressed: () => Navigator.pop(context)),
              ),
            ),
            Expanded(child: content),
          ],
        ),
      ),
    );
  }

  Widget _hero() => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: const Color(0xFFFFF1F1),
      borderRadius: BorderRadius.circular(22),
    ),
    child: const Row(
      children: [
        CircleAvatar(
          backgroundColor: Colors.white,
          foregroundColor: coral,
          child: Icon(Icons.restaurant_menu),
        ),
        SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Plan your meals',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: ink,
                ),
              ),
              SizedBox(height: 5),
              Text(
                'Stay on track with gentle reminders throughout your day.',
                style: TextStyle(color: Colors.black54, height: 1.3),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _scheduleCard(dynamic schedule) {
    final type = '${schedule['customName'] ?? schedule['mealType'] ?? 'Meal'}';
    return Card(
      child: ListTile(
        onTap: () => _editTime(schedule),
        leading: CircleAvatar(
          backgroundColor: const Color(0xFFFFF1F1),
          foregroundColor: coral,
          child: Icon(
            type.toLowerCase().contains('snack')
                ? Icons.apple
                : Icons.restaurant,
          ),
        ),
        title: Text(
          type,
          style: const TextStyle(fontWeight: FontWeight.w700, color: ink),
        ),
        subtitle: Text(
          '${_displayTime(schedule['reminderTime'])}  ·  Every day',
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Delete reminder',
              icon: const Icon(Icons.delete_outline, size: 20),
              color: Colors.redAccent,
              onPressed: () => _deleteSchedule(schedule),
            ),
            const Icon(Icons.edit_outlined, size: 18, color: Colors.black38),
            const SizedBox(width: 8),
            Icon(
              schedule['enabled'] != false
                  ? Icons.check_circle
                  : Icons.pause_circle_outline,
              color: schedule['enabled'] != false
                  ? Colors.green
                  : Colors.black26,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteSchedule(dynamic schedule) async {
    final name = '${schedule['customName'] ?? schedule['mealType'] ?? 'Meal'}';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete reminder?'),
        content: Text('Remove the $name reminder from your schedule?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final id = (schedule['id'] as num?)?.toInt();
    if (id == null) return;
    try {
      await widget.api.deleteMealReminderSchedule(id);
      if (!mounted) return;
      setState(() => schedules.remove(schedule));
      await _reschedule();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Reminder deleted')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not delete reminder: $error')),
      );
    }
  }

  Future<void> _editTime(dynamic schedule) async {
    final raw = '${schedule['reminderTime'] ?? '08:00'}';
    final parts = raw.split(':');
    final initial = TimeOfDay(
      hour: int.tryParse(parts.first) ?? 8,
      minute: int.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0,
    );
    final picked = await showTimePicker(
      context: context,
      initialTime: initial,
      helpText:
          'Set ${schedule['customName'] ?? schedule['mealType']} reminder time',
    );
    if (picked == null) return;
    final time =
        '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
    final id = (schedule['id'] as num?)?.toInt();
    if (id == null) return;
    try {
      final updated = await widget.api.updateMealReminderSchedule(id, {
        'reminderTime': time,
      });
      if (!mounted) return;
      setState(() {
        final index = schedules.indexOf(schedule);
        if (index >= 0) schedules[index] = updated;
      });
      await _reschedule();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${schedule['customName'] ?? schedule['mealType']} time updated',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update reminder: $error')),
      );
    }
  }

  Widget _empty() => const Card(
    child: Padding(
      padding: EdgeInsets.all(24),
      child: Column(
        children: [
          Icon(Icons.event_available_outlined, size: 42, color: coral),
          SizedBox(height: 10),
          Text(
            'No meal reminders yet',
            style: TextStyle(fontWeight: FontWeight.w700, color: ink),
          ),
          SizedBox(height: 4),
          Text(
            'Add your first reminder to build a routine.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.black54),
          ),
        ],
      ),
    ),
  );
}
