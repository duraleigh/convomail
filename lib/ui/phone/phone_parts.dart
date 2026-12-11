import 'package:flutter/material.dart';

import '../theme/phone_theme.dart';
import '../widgets/app_icon.dart';

/// The pieces the phone's screens are made of, in the shapes of Gmail for
/// Android: a small label, rows in their own boxes two apart with large
/// corners only at the two ends of a group, three-line email rows with a
/// round picture, shorter lines with a tinted round picture, small tags,
/// and the top bar of a page you went into.

/// The corners of one box in a group: large at the two ends of the group,
/// small between.
BorderRadius segRadius({required bool first, required bool last, double big = 16}) =>
    BorderRadius.vertical(top: Radius.circular(first ? big : 4), bottom: Radius.circular(last ? big : 4));

/// One box of a group of rows.
class PhoneSegItem extends StatelessWidget {
  const PhoneSegItem({super.key, required this.child, this.first = false, this.last = false, this.read = false, this.picked = false, this.big = 16, this.side = 8, this.color, this.keepShape = false});

  /// A picked row keeps its place's corners (the PC's open line) instead of
  /// becoming a box of its own.
  final bool keepShape;
  final Widget child;
  final bool first;
  final bool last;

  /// Already read: a shade apart from a row holding something new.
  final bool read;

  /// Picked (multi-select): the whole box takes the pill's color.
  final bool picked;
  final double big;
  final double side;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final look = PhoneLook.of(context);
    final c = color ?? (picked ? scheme.secondaryContainer : (read ? look?.rowRead : look?.row) ?? scheme.surface);
    return Padding(
      padding: EdgeInsets.fromLTRB(side, 0, side, last ? 0 : 2),
      child: Material(
        color: c,
        borderRadius: picked && !keepShape ? BorderRadius.circular(big) : segRadius(first: first, last: last, big: big),
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    );
  }
}

/// A group of rows, each in its own box.
class PhoneSeg extends StatelessWidget {
  const PhoneSeg({super.key, required this.children, this.big = 16, this.side = 8, this.read});
  final List<Widget> children;
  final double big;
  final double side;

  /// Which rows are already read, by position (all unread when left out).
  final List<bool>? read;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < children.length; i++)
            PhoneSegItem(first: i == 0, last: i == children.length - 1, big: big, side: side, read: read != null && read![i], child: children[i]),
        ],
      );
}

/// The grey line under the search bar that names the page ("Focus · 5
/// emails need you"), with something small at its right end.
class PhoneBand extends StatelessWidget {
  const PhoneBand(this.text, {super.key, this.trailing, this.textKey});
  final String text;
  final Widget? trailing;
  final Key? textKey;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
        child: Row(
          children: [
            Expanded(child: Text(text, key: textKey, style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant))),
            if (trailing != null) ...[const SizedBox(width: 8), trailing!],
          ],
        ),
      ),
    );
  }
}

/// The small colored label over a group ("Needs you   3").
class PhoneLabel extends StatelessWidget {
  const PhoneLabel(this.text, {super.key, this.count, this.countKey, this.trailing, this.textKey});
  final Key? textKey;
  final String text;
  final String? count;
  final Key? countKey;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: scheme.primary);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 40),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
        child: Row(
          children: [
            Expanded(child: Text(text, key: textKey, style: style)),
            ?trailing,
            if (count != null) Text(count!, key: countKey, style: style),
          ],
        ),
      ),
    );
  }
}

/// A small tag on a row ("By Fri", "Late", "Focus").
enum PhoneTagKind { plain, due, late }

class PhoneTag extends StatelessWidget {
  const PhoneTag(this.text, {super.key, this.kind = PhoneTagKind.plain});
  final String text;
  final PhoneTagKind kind;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final (bg, fg) = switch (kind) {
      PhoneTagKind.plain => (scheme.secondaryContainer, scheme.onSecondaryContainer),
      PhoneTagKind.due => dark ? (const Color(0xFF5A3A00), const Color(0xFFFFDDB0)) : (const Color(0xFFFFDDB0), const Color(0xFF4A2E00)),
      PhoneTagKind.late => dark ? (const Color(0xFF7A1F1A), const Color(0xFFFFDAD6)) : (const Color(0xFFFFDAD6), const Color(0xFF7A1F1A)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(4)),
      child: Text(text, maxLines: 1, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: fg, height: 1.3)),
    );
  }
}

/// A count in a small filled pill ("2").
class PhoneCount extends StatelessWidget {
  const PhoneCount(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(10)),
      child: Text(text, textScaler: TextScaler.noScaling, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: scheme.onPrimary, height: 1)),
    );
  }
}

/// An email as Gmail draws one: a round picture, then up to three lines
/// (who, what about, first words), with the time at the right of the first
/// line and small things at the right of the others. Bold while unread,
/// with a small dot beside the time.
class PhoneMailRow extends StatelessWidget {
  const PhoneMailRow({
    super.key,
    required this.leading,
    required this.name,
    this.nameSpan,
    this.subject,
    this.subjectSpan,
    this.snippet,
    this.snippetSpan,
    this.date,
    this.unread = false,
    this.afterName = const [],
    this.subjectEnd = const [],
    this.tags = const [],
    this.end = const [],
    this.below,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTapUp,
    this.tapKey,
    this.snippetLines = 1,
    this.faded = false,
  });

  /// The round picture (40 across).
  final Widget leading;
  final String name;
  final InlineSpan? nameSpan;
  final String? subject;
  final InlineSpan? subjectSpan;
  final String? snippet;
  final InlineSpan? snippetSpan;
  final String? date;
  final bool unread;

  /// Small marks right after the name.
  final List<Widget> afterName;

  /// At the right end of the second line.
  final List<Widget> subjectEnd;

  /// Tags, then [end], at the right end of the third line.
  final List<Widget> tags;
  final List<Widget> end;

  /// Something under the three lines (a code to copy, buttons).
  final Widget? below;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final GestureTapUpCallback? onSecondaryTapUp;
  final Key? tapKey;
  final int snippetLines;
  final bool faded;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bold = unread ? FontWeight.w700 : FontWeight.w400;
    final on = faded ? scheme.onSurfaceVariant : scheme.onSurface;
    final third = snippet != null || snippetSpan != null || tags.isNotEmpty || end.isNotEmpty;
    return InkWell(
      key: tapKey,
      onTap: onTap,
      onLongPress: onLongPress,
      // With a mouse, a right-click opens what a press and hold opens.
      onSecondaryTapUp: onSecondaryTapUp ?? (onLongPress == null ? null : (_) => onLongPress!()),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 88),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(padding: const EdgeInsets.only(top: 1), child: leading),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Flexible(child: Text.rich(nameSpan ?? TextSpan(text: name), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, fontWeight: bold, color: on))),
                              for (final w in afterName) ...[const SizedBox(width: 6), w],
                            ],
                          ),
                        ),
                        if (date != null) ...[
                          const SizedBox(width: 8),
                          Text(date!, maxLines: 1, style: TextStyle(fontSize: 12, fontWeight: bold, color: unread ? on : scheme.onSurfaceVariant)),
                        ],
                        if (unread) ...[
                          const SizedBox(width: 6),
                          Container(width: 8, height: 8, decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle)),
                        ],
                      ],
                    ),
                    if (subject != null || subjectSpan != null) ...[
                      const SizedBox(height: 1),
                      Row(
                        children: [
                          Expanded(child: Text.rich(subjectSpan ?? TextSpan(text: subject), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: bold, color: on))),
                          for (final w in subjectEnd) ...[const SizedBox(width: 8), w],
                        ],
                      ),
                    ],
                    if (third) ...[
                      const SizedBox(height: 1),
                      Row(
                        children: [
                          Expanded(
                            child: Text.rich(
                              snippetSpan ?? TextSpan(text: snippet ?? ''),
                              maxLines: snippetLines,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
                            ),
                          ),
                          for (final w in tags) ...[const SizedBox(width: 8), w],
                          for (final w in end) ...[const SizedBox(width: 8), w],
                        ],
                      ),
                    ],
                    ?below,
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The colors a round tinted picture can take.
enum PhoneTone { plain, green, orange, pink, yellow, blue, red, teal }

/// A round tinted picture at the left of a shorter line.
class PhoneCircleIcon extends StatelessWidget {
  const PhoneCircleIcon(this.icon, {super.key, this.tone = PhoneTone.plain, this.size = 36});
  final IconData icon;
  final PhoneTone tone;
  final double size;

  static (Color, Color) colors(PhoneTone tone, ColorScheme scheme) {
    final dark = scheme.brightness == Brightness.dark;
    return switch (tone) {
      PhoneTone.plain => (dark ? scheme.surfaceContainerHigh : scheme.surfaceContainerHighest, scheme.primary),
      PhoneTone.green => dark ? (const Color(0xFF1F5A34), const Color(0xFFB5F2C4)) : (const Color(0xFFC4EFCF), const Color(0xFF0F5223)),
      PhoneTone.orange => dark ? (const Color(0xFF6A3D00), const Color(0xFFFFDDB0)) : (const Color(0xFFFFDDB8), const Color(0xFF6A3D00)),
      PhoneTone.pink => dark ? (const Color(0xFF6B1F4A), const Color(0xFFFFD8EA)) : (const Color(0xFFFFD8EA), const Color(0xFF7A1F55)),
      PhoneTone.yellow => dark ? (const Color(0xFF5C4A00), const Color(0xFFFFE58A)) : (const Color(0xFFFFE9A0), const Color(0xFF574500)),
      PhoneTone.blue => dark ? (const Color(0xFF0B4A8F), const Color(0xFFD9E6FF)) : (const Color(0xFFCFE0FF), const Color(0xFF0A3F86)),
      PhoneTone.red => dark ? (const Color(0xFF6E2A22), const Color(0xFFFFDAD6)) : (const Color(0xFFFFDAD6), const Color(0xFF7A1F1A)),
      PhoneTone.teal => dark ? (const Color(0xFF0F5158), const Color(0xFFB8F0F5)) : (const Color(0xFFBFEFF3), const Color(0xFF0B4A50)),
    };
  }

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = colors(tone, Theme.of(context).colorScheme);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: AppIcon(icon, size: size * 20 / 36, color: fg),
    );
  }
}

/// A shorter line: something round at the left, one or two lines of words,
/// and something at the right.
class PhoneItem extends StatelessWidget {
  const PhoneItem({super.key, this.leading, required this.title, this.titleSpan, this.subtitle, this.subtitleLines = 1, this.titleLines = 1, this.trailing, this.below, this.onTap, this.onLongPress, this.tapKey, this.titleStyle});
  final Widget? leading;
  final String title;
  final InlineSpan? titleSpan;
  final String? subtitle;
  final int subtitleLines;
  final int titleLines;
  final Widget? trailing;
  final Widget? below;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Key? tapKey;
  final TextStyle? titleStyle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      key: tapKey,
      onTap: onTap,
      onLongPress: onLongPress,
      // With a mouse, a right-click opens what a press and hold opens.
      onSecondaryTap: onLongPress,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: subtitle == null ? 62 : 72),
        child: Padding(
          padding: EdgeInsets.fromLTRB(leading == null ? 16 : 12, 11, 16, 11),
          child: Row(
            children: [
              if (leading != null) ...[leading!, const SizedBox(width: 14)],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text.rich(titleSpan ?? TextSpan(text: title), maxLines: titleLines, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, color: scheme.onSurface).merge(titleStyle)),
                    if (subtitle != null) ...[
                      const SizedBox(height: 1),
                      Text(subtitle!, maxLines: subtitleLines, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
                    ],
                    ?below,
                  ],
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 12), trailing!],
            ],
          ),
        ),
      ),
    );
  }
}

/// What a page says when it has nothing: one picture, a title, a line.
class PhoneQuiet extends StatelessWidget {
  const PhoneQuiet({super.key, required this.icon, required this.title, this.message, this.action, this.top = 90});
  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;
  final double top;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      child: Padding(
        padding: EdgeInsets.fromLTRB(40, top, 40, 24),
        child: Column(
          children: [
            AppIcon(icon, size: 44, color: scheme.primary),
            const SizedBox(height: 10),
            Text(title, textAlign: TextAlign.center, style: TextStyle(fontSize: 22, color: scheme.onSurface)),
            if (message != null) ...[
              const SizedBox(height: 10),
              Text(message!, textAlign: TextAlign.center, style: TextStyle(fontSize: 14, height: 1.45, color: scheme.onSurfaceVariant)),
            ],
            if (action != null) ...[const SizedBox(height: 20), action!],
          ],
        ),
      ),
    );
  }
}

/// The top bar of a page you went into: back, a title or a person, then
/// pictures to press.
class PhoneAppBar extends StatelessWidget {
  const PhoneAppBar({super.key, this.onBack, this.backKey, this.backIcon = Icons.arrow_back_rounded, this.backTooltip = 'Back', this.title, this.titleWidget, this.actions = const [], this.tonalBack = false, this.color, this.foreground});
  final VoidCallback? onBack;
  final Key? backKey;
  final IconData backIcon;
  final String backTooltip;
  final String? title;
  final Widget? titleWidget;
  final List<Widget> actions;

  /// Settings pages: the back arrow sits in a round tinted button.
  final bool tonalBack;
  final Color? color;
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = foreground ?? scheme.onSurface;
    final back = IconButton(
      key: backKey,
      tooltip: backTooltip,
      icon: AppIcon(backIcon, color: fg),
      style: tonalBack ? IconButton.styleFrom(backgroundColor: scheme.brightness == Brightness.dark ? scheme.surfaceContainerHigh : scheme.surfaceContainerHighest, fixedSize: const Size(40, 40), minimumSize: const Size(40, 40)) : null,
      onPressed: onBack,
    );
    return Material(
      color: color ?? Colors.transparent,
      child: SizedBox(
        height: 64,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 8, 0),
          child: IconTheme.merge(
            data: IconThemeData(color: fg),
            child: Row(
              children: [
                if (onBack != null) tonalBack ? Padding(padding: const EdgeInsets.fromLTRB(8, 0, 4, 0), child: back) : back,
                if (onBack == null) const SizedBox(width: 12),
                Expanded(
                  child: titleWidget ??
                      (title == null
                          ? const SizedBox.shrink()
                          : Padding(
                              padding: const EdgeInsets.only(left: 4),
                              child: Text(title!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 22, color: fg)),
                            )),
                ),
                ...actions,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Gmail's small colored square that says what kind of file an attachment is.
class FileKindBox extends StatelessWidget {
  const FileKindBox(this.mime, {super.key, this.name = '', this.size = 36});
  final String mime;
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final n = name.toLowerCase();
    final (String word, Color color) = switch (mime) {
      _ when mime == 'application/pdf' || n.endsWith('.pdf') => ('PDF', const Color(0xFFC3362B)),
      _ when mime.startsWith('image/') => ('IMG', const Color(0xFF2F7DD1)),
      _ when mime.contains('spreadsheet') || mime.contains('excel') || mime == 'text/csv' || n.endsWith('.xlsx') || n.endsWith('.csv') => ('XLS', const Color(0xFF1E8E4A)),
      _ when mime.contains('word') || mime.contains('document') || n.endsWith('.docx') || n.endsWith('.doc') => ('DOC', const Color(0xFF2E6BD6)),
      _ when mime.contains('presentation') || mime.contains('powerpoint') => ('PPT', const Color(0xFFD9622B)),
      _ when mime.contains('zip') || mime.contains('compressed') => ('ZIP', const Color(0xFF6B7280)),
      _ when mime.startsWith('audio/') => ('AUD', const Color(0xFF8E44AD)),
      _ when mime.startsWith('video/') => ('VID', const Color(0xFFC3362B)),
      _ when mime == 'text/calendar' => ('CAL', const Color(0xFF2F7DD1)),
      _ => ('FILE', const Color(0xFF6B7280)),
    };
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(8)),
      child: Text(word, textScaler: TextScaler.noScaling, style: TextStyle(fontSize: size * 0.28, fontWeight: FontWeight.w700, color: Colors.white, letterSpacing: 0.2)),
    );
  }
}

/// One choice in a menu, with its picture at the left, as Gmail draws them.
class MenuLine extends StatelessWidget {
  const MenuLine(this.icon, this.text, {super.key});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppIcon(icon, size: 22, color: Theme.of(context).colorScheme.onSurfaceVariant),
          const SizedBox(width: 16),
          Flexible(child: Text(text)),
        ],
      );
}

/// The page under a [PhoneAppBar]: the bar, then the rest, with the phone's
/// own back button doing what the arrow does.
class PhonePage extends StatelessWidget {
  const PhonePage({super.key, required this.bar, required this.child, this.bottom, this.color});
  final Widget bar;
  final Widget child;
  final Widget? bottom;
  final Color? color;

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: color ?? PhoneLook.of(context)?.page ?? Theme.of(context).colorScheme.surface,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [bar, Expanded(child: child), ?bottom],
        ),
      );
}

/// On a phone, what the back arrow of the page that is open does. The frame
/// that opened the page hands it down; the page draws the arrow in its own
/// top bar.
class PhoneBack extends InheritedWidget {
  const PhoneBack({super.key, required this.onBack, required super.child});
  final VoidCallback? onBack;

  static VoidCallback? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<PhoneBack>()?.onBack;

  @override
  bool updateShouldNotify(PhoneBack old) => old.onBack != onBack;
}

/// The key every back arrow on the phone carries.
const phoneBackKey = ValueKey('compact-back');
