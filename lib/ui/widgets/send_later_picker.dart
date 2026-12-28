import 'package:flutter/material.dart';

import '../../app/time_format.dart';
import '../../sync/send_later.dart';
import 'app_icon.dart';

/// Asks when an email should go: tomorrow morning, tomorrow afternoon,
/// Monday morning, or a day and time picked. With [before] (the time it was
/// set for, still ahead), that time is offered first. Null when nothing was
/// picked.
Future<DateTime?> pickSendLaterTime(BuildContext context, {DateTime? before, String title = 'Send later'}) async {
  final now = DateTime.now();
  final scheme = Theme.of(context).colorScheme;
  Widget line(String label, String when) => Row(
        children: [
          Expanded(child: Text(label)),
          const SizedBox(width: 24),
          Text(when, style: TextStyle(color: scheme.onSurfaceVariant)),
        ],
      );
  final picked = await showDialog<Object>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text(title),
      children: [
        if (before != null && before.isAfter(now))
          SimpleDialogOption(key: const ValueKey('later-same'), onPressed: () => Navigator.pop(ctx, before), child: line('Same time as before', laterWhen(before))),
        for (final c in sendLaterChoices(now))
          SimpleDialogOption(key: ValueKey('later-${c.label}'), onPressed: () => Navigator.pop(ctx, c.at), child: line(c.label, laterWhen(c.at))),
        const Divider(),
        SimpleDialogOption(
          key: const ValueKey('later-pick'),
          onPressed: () => Navigator.pop(ctx, 'pick'),
          child: const Row(children: [AppIcon(Icons.calendar_month_rounded, size: 20), SizedBox(width: 12), Text('Pick date and time')]),
        ),
      ],
    ),
  );
  if (picked is DateTime) return picked;
  if (picked != 'pick' || !context.mounted) return null;
  final today = DateTime(now.year, now.month, now.day);
  final day = await showDatePicker(
    context: context,
    initialDate: today.add(const Duration(days: 1)),
    firstDate: today,
    lastDate: today.add(const Duration(days: 366)),
    helpText: 'Send on',
  );
  if (day == null || !context.mounted) return null;
  final time = await showTimePicker(
    context: context,
    initialTime: const TimeOfDay(hour: 8, minute: 0),
    helpText: 'Send at',
    builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: use24Hour), child: child!),
  );
  if (time == null) return null;
  return DateTime(day.year, day.month, day.day, time.hour, time.minute);
}
