import 'package:flutter/material.dart';

import '../../app/time_format.dart';
import '../phone/phone_parts.dart';
import '../theme/phone_theme.dart';
import '../widgets/app_icon.dart';

// The type and small furniture every line on the Précis page shares.
//
// Six sizes and three weights, so that at any text-size setting a label, a
// line and a headline are plainly three different things:
//   40 and 30  airport codes and the greeting
//   16         The Lede, a flight's route when it is drawn large, a code
//   14         a line's title, its time or amount
//   12         a line's second line
//   10.5       a group's label
// Weights: regular, medium, bold.

/// A line's title.
TextStyle rowTitle(BuildContext context, {bool strong = false}) {
  final t = Theme.of(context);
  return t.textTheme.labelLarge!.copyWith(fontSize: 14, height: 1.25, letterSpacing: 0.1, fontWeight: strong ? FontWeight.w700 : FontWeight.w500, color: t.colorScheme.onSurface);
}

/// A line's second line.
TextStyle rowSmall(BuildContext context) {
  final t = Theme.of(context);
  return t.textTheme.bodySmall!.copyWith(fontSize: 12, height: 1.3, letterSpacing: 0.2, fontWeight: FontWeight.w400, color: t.colorScheme.onSurfaceVariant);
}

/// The small label over a group ("TRAVEL"), and over a state ("UPCOMING").
TextStyle sectionLabel(BuildContext context, {Color? color}) {
  final t = Theme.of(context);
  return t.textTheme.labelSmall!.copyWith(fontSize: 10.5, height: 1.2, letterSpacing: 1.1, fontWeight: FontWeight.w700, color: color ?? t.colorScheme.onSurfaceVariant);
}

/// A line's title where the phone draws Gmail's shorter line (16, regular).
TextStyle lineTitle(BuildContext context, {bool strong = false}) {
  if (PhoneLook.of(context) == null) return rowTitle(context, strong: strong);
  return TextStyle(fontSize: 16, height: 1.25, fontWeight: strong ? FontWeight.w700 : FontWeight.w400, color: Theme.of(context).colorScheme.onSurface);
}

/// Its second line (13 on the phone).
TextStyle lineSmall(BuildContext context) {
  if (PhoneLook.of(context) == null) return rowSmall(context);
  return TextStyle(fontSize: 13, height: 1.3, fontWeight: FontWeight.w400, color: Theme.of(context).colorScheme.onSurfaceVariant);
}

/// The time, day or amount at the right end of a line.
TextStyle lineBig(BuildContext context) {
  if (PhoneLook.of(context) == null) return rowTitle(context);
  return TextStyle(fontSize: 16, height: 1.25, fontWeight: FontWeight.w500, color: Theme.of(context).colorScheme.onSurface);
}

/// The space inside a line: on the phone each line is its own box.
EdgeInsets linePad(BuildContext context, {double v = 10}) => PhoneLook.of(context) == null ? EdgeInsets.symmetric(vertical: v) : const EdgeInsets.fromLTRB(12, 11, 16, 11);

/// The color a group's boxes take on the phone (yellow for a delay, red for
/// a cancellation), handed down to the lines under it.
class SegTint extends InheritedWidget {
  const SegTint({super.key, required this.color, required super.child});
  final Color? color;
  static Color? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<SegTint>()?.color;
  @override
  bool updateShouldNotify(SegTint old) => old.color != color;
}

/// The lines of one group, one under the other. On the PC a hairline runs
/// between them; on the phone each is its own box, two apart, with large
/// corners only at the two ends.
class PageLines extends StatelessWidget {
  const PageLines({super.key, required this.lines, this.footer});
  final List<Widget> lines;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final phone = PhoneLook.of(context) != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < lines.length; i++)
          if (phone)
            PhoneSegItem(side: 0, first: i == 0, last: i == lines.length - 1, color: SegTint.of(context), child: lines[i])
          else ...[
            if (i > 0) Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.35)),
            lines[i],
          ],
        ?footer,
      ],
    );
  }
}

/// A small round thing to press at the end of a phone line.
class LineTap extends StatelessWidget {
  const LineTap({super.key, required this.icon, required this.tooltip, required this.onTap});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: InkResponse(
          onTap: onTap,
          radius: 22,
          child: Padding(padding: const EdgeInsets.all(4), child: AppIcon(icon, size: 24, color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ),
      );
}

/// The green of something done or going to plan: a package delivered, a
/// flight on time. Yellow and red are kept for a delay and a cancellation.
const okColor = Color(0xFF5FBF6B);
const warnColor = Color(0xFFFFCA28);
const badColor = Color(0xFFEF5350);

/// Times, amounts and codes line up in columns.
const tabularFigures = [FontFeature.tabularFigures()];

/// The quiet square at the start of a line that says what kind of thing it is.
class RowIcon extends StatelessWidget {
  const RowIcon(this.icon, {super.key, this.color, this.tone = PhoneTone.plain});
  final IconData icon;

  /// On the phone the picture sits in a tinted circle of this color.
  final PhoneTone tone;

  /// Only for trouble (a cancelled booking); otherwise gray.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (PhoneLook.of(context) != null) return PhoneCircleIcon(icon, tone: color != null ? PhoneTone.red : tone);
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(11)),
      child: AppIcon(icon, size: 19, color: color ?? scheme.onSurfaceVariant),
    );
  }
}

const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _fullDays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// A day in a word, as a person would say it from [now]: Today, Tomorrow,
/// the weekday for the coming week ([long] writes it out), else "Nov 20".
String dayWord(DateTime day, DateTime now, {bool long = false}) {
  final diff = DateTime(day.year, day.month, day.day).difference(DateTime(now.year, now.month, now.day)).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Tomorrow';
  if (diff == -1) return 'Yesterday';
  if (diff > 1 && diff < 7) return (long ? _fullDays : _days)[day.weekday - 1];
  return '${_months[day.month - 1]} ${day.day}';
}

/// A clock time as the user reads the clock.
String clockWord(DateTime t) => clockTime(t);
