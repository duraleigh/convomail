import 'dart:io';

import 'package:flutter/material.dart';

import '../../phone/phone_parts.dart';
import '../../theme/phone_theme.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/grouped_list.dart';

/// "phone" on a phone, "PC" on a PC, for words that name this device.
String deviceWord() => Platform.isAndroid ? 'phone' : 'PC';

/// The picture at the left of a Settings line. On the phone it sits in a
/// round tinted circle, as in Gmail's settings; on a PC it is drawn as it
/// always was.
class SetIcon extends StatelessWidget {
  const SetIcon(this.icon, {super.key, this.color, this.primary = false, this.tone});
  final IconData icon;

  /// A color asked for by the line itself (red for trouble).
  final Color? color;

  /// On a PC: drawn in the app's main color.
  final bool primary;

  /// On the phone: the circle's color. Without one, a quiet circle.
  final PhoneTone? tone;

  /// The colors Gmail gives the lines of its settings list, by what the
  /// picture is.
  static PhoneTone toneFor(IconData icon) {
    if (icon == Icons.error_outline_rounded || icon == Icons.link_off_rounded || icon == Icons.key_off_outlined || icon == Icons.timer_off_outlined || icon == Icons.logout_rounded) return PhoneTone.red;
    if (icon == Icons.check_circle_outline_rounded || icon == Icons.mark_email_read_outlined || icon == Icons.shield_outlined || icon == Icons.timer_outlined) return PhoneTone.green;
    if (icon == Icons.notifications_active_outlined || icon == Icons.auto_awesome_rounded || icon == Icons.notifications_outlined) return PhoneTone.pink;
    if (icon == Icons.rss_feed_rounded || icon == Icons.rule_rounded || icon == Icons.pause_circle_outline_rounded) return PhoneTone.orange;
    if (icon == Icons.bedtime_outlined || icon == Icons.smartphone_rounded || icon == Icons.computer_rounded || icon == Icons.key_outlined) return PhoneTone.blue;
    if (icon == Icons.volume_up_outlined || icon == Icons.speed_rounded) return PhoneTone.teal;
    if (icon == Icons.vertical_align_top_rounded || icon == Icons.bug_report_outlined) return PhoneTone.yellow;
    return PhoneTone.plain;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (PhoneLook.of(context) != null) {
      return PhoneCircleIcon(icon, tone: color == scheme.error ? PhoneTone.red : (tone ?? toneFor(icon)));
    }
    return AppIcon(icon, color: color ?? (primary ? scheme.primary : null));
  }
}

/// A small label over a group of Settings lines. On the phone: Gmail's
/// small colored label. Words written in capitals are set in ordinary
/// letters there.
class SetLabel extends StatelessWidget {
  const SetLabel(this.text, {super.key, this.pcStyle, this.pcPadding = EdgeInsets.zero});
  final String text;
  final TextStyle? pcStyle;
  final EdgeInsets pcPadding;

  @override
  Widget build(BuildContext context) {
    if (PhoneLook.of(context) != null) {
      final loud = text.length > 1 && text == text.toUpperCase();
      final words = loud ? text[0] + text.substring(1).toLowerCase() : text;
      return Padding(
        padding: EdgeInsets.fromLTRB(8, 2 + pcPadding.top, 8, pcPadding.bottom),
        child: Text(words, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: Theme.of(context).colorScheme.primary)),
      );
    }
    return Padding(padding: pcPadding, child: Text(text, style: pcStyle ?? Theme.of(context).textTheme.labelSmall!.copyWith(letterSpacing: 1)));
  }
}

/// Gmail's large rounded card at the top of a settings page: what is on,
/// or how things stand, with one button or switch at its right.
class SetHero extends StatelessWidget implements DrawsOwnBox {
  const SetHero({super.key, this.icon, required this.title, this.subtitle, this.trailing, this.trouble = false});
  final IconData? icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;

  /// Something is wrong: the card takes the error color.
  final bool trouble;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = trouble ? scheme.errorContainer : scheme.primaryContainer;
    final fg = trouble ? scheme.onErrorContainer : scheme.onPrimaryContainer;
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.fromLTRB(24, 16, 16, 16),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(36)),
      child: Row(
        children: [
          if (icon != null) ...[AppIcon(icon, size: 28, color: fg), const SizedBox(width: 12)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title, style: TextStyle(fontSize: 16, color: fg)),
                if (subtitle != null && subtitle!.isNotEmpty) Text(subtitle!, style: TextStyle(fontSize: 14, height: 1.35, color: fg)),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 12), trailing!],
        ],
      ),
    );
  }
}
