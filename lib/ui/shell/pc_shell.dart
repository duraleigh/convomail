import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import '../../app/destinations.dart';
import '../../app/layout.dart';
import '../../app/mail_state.dart';
import '../../app/people_state.dart';
import '../../app/search_state.dart';
import '../../app/shortcuts.dart';
import '../../helper/device_join.dart';
import '../../sync/send_later.dart';
import '../screens/scheduled_page.dart';
import '../screens/today_screen.dart' show UpToDate;
import '../theme/phone_theme.dart';
import '../widgets/app_icon.dart';
import 'compact_shell.dart';
import 'pc_compose.dart';
import 'pc_search.dart';
import 'window_bar.dart';

/// Whether the left list is folded to pictures only (the three lines at the
/// top left fold and unfold it).
final sideFoldedProvider = NotifierProvider<SideFolded, bool>(SideFolded.new);

class SideFolded extends Notifier<bool> {
  @override
  bool build() => false;
  void toggle() => state = !state;
}

/// The PC's frame, in the phone's look on the layout of Gmail on the web:
/// one row across the top (the three lines, the name, search, the state of
/// the mail under Windows' three buttons), the pages down the left under
/// "Compose", and the page itself on a panel.
///
/// There is no title bar: the top row is the top of the window and moves it
/// when dragged. With Windows' "Transparency effects" on, the top row and
/// the left list are acrylic and the panel is drawn as Mica.
class PcShell extends ConsumerWidget {
  const PcShell({super.key, required this.content});

  /// The screen for a destination.
  final Widget Function(Destination d) content;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final look = PhoneLook.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final destination = ref.watch(destinationProvider);
    final page = ref.watch(compactPageProvider);
    final folded = MediaQuery.sizeOf(context).width < pcFoldBelow || ref.watch(sideFoldedProvider);
    final notice = ref.watch(joinNoticeProvider);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: ColoredBox(
        key: const ValueKey('pc-chrome'),
        color: look.chrome,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const PcTopRow(),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PcSide(folded: folded),
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        CustomPaint(
                      key: const ValueKey('pc-panel'),
                      painter: _PanelPainter(fill: look.panel, line: look.line),
                      child: Padding(
                        padding: const EdgeInsets.only(left: 1, top: 1),
                        child: ClipRRect(
                          borderRadius: const BorderRadius.only(topLeft: Radius.circular(12)),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (notice != null)
                                Material(
                                  key: const ValueKey('join-notice'),
                                  color: scheme.tertiaryContainer,
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                                    child: Text(notice, style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: scheme.onTertiaryContainer)),
                                  ),
                                ),
                              // Got here by clicking something on the Précis page: one click back.
                              if (page == CompactPage.main && ref.watch(cameFromTodayProvider) && destination != Destination.today)
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(8, 6, 0, 0),
                                    child: TextButton.icon(
                                      key: const ValueKey('back-to-today'),
                                      onPressed: () => ref.read(destinationProvider.notifier).select(Destination.today),
                                      icon: const AppIcon(Icons.arrow_back_rounded, size: 18),
                                      label: const Text('Back to Précis'),
                                    ),
                                  ),
                                ),
                              Expanded(
                                child: switch (page) {
                                  // Chats, Feed and Noise share one layout, so its
                                  // widths and state carry across.
                                  CompactPage.main => KeyedSubtree(key: ValueKey(destination.isList ? Destination.chats : destination), child: content(destination)),
                                  CompactPage.done => const DonePage(),
                                  CompactPage.scheduled => const ScheduledPage(),
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                        // A new email is written in a small window over the page.
                        if (!isCompactLayout(context, ref)) const Positioned.fill(child: PcComposeWindow()),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A page that has the whole window to itself (the first start, joining
/// with a code): all on the panel, with only Windows' three buttons at the
/// top right. The strip along the top moves the window.
class PcBare extends ConsumerWidget {
  const PcBare({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final look = PhoneLook.of(context)!;
    return ColoredBox(
      key: const ValueKey('pc-bare'),
      color: look.panel,
      child: Stack(
        children: [
          Positioned.fill(child: Padding(padding: const EdgeInsets.only(top: 36), child: child)),
          if (ref.watch(windowChromeProvider)) const Positioned(left: 0, right: 0, top: 0, height: 36, child: DragToMoveArea(child: SizedBox.expand())),
          const Positioned(right: 0, top: 0, child: WindowButtons()),
        ],
      ),
    );
  }
}

/// The panel every page sits on: its top-left corner is round, and a
/// hairline runs along its left and top edges.
class _PanelPainter extends CustomPainter {
  const _PanelPainter({required this.fill, required this.line});
  final Color fill;
  final Color line;

  @override
  void paint(Canvas canvas, Size size) {
    const r = 12.0;
    final shape = Path()
      ..moveTo(0, size.height)
      ..lineTo(0, r)
      ..arcToPoint(const Offset(r, 0), radius: const Radius.circular(r))
      ..lineTo(size.width, 0)
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(shape, Paint()..color = fill);
    final edge = Path()
      ..moveTo(0.5, size.height)
      ..lineTo(0.5, r)
      ..arcToPoint(const Offset(r, 0.5), radius: const Radius.circular(r - 0.5))
      ..lineTo(size.width, 0.5);
    canvas.drawPath(
      edge,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_PanelPainter old) => old.fill != fill || old.line != line;
}

/// The row across the top of the window, which is also what moves it: the
/// three lines, the name, the search bar, and at the far right Windows'
/// three buttons with the state of the mail under them.
class PcTopRow extends ConsumerWidget {
  const PcTopRow({super.key});

  static const double height = 64;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final chrome = ref.watch(windowChromeProvider);
    final narrow = MediaQuery.sizeOf(context).width < pcFoldBelow;
    return SizedBox(
      height: height,
      child: Stack(
        children: [
          // Anywhere that is not a button or the search bar moves the window
          // (and a double click makes it full size).
          if (chrome) const Positioned.fill(child: DragToMoveArea(child: SizedBox.expand())),
          Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(width: 16),
              Center(
                child: IconButton(
                  key: const ValueKey('pc-fold'),
                  tooltip: 'Fold the list',
                  icon: const AppIcon(Icons.menu_rounded),
                  onPressed: () => ref.read(sideFoldedProvider.notifier).toggle(),
                ),
              ),
              IgnorePointer(
                child: SizedBox(
                  width: narrow ? null : 188,
                  child: Padding(
                    padding: EdgeInsets.only(left: 12, right: narrow ? 20 : 0),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.asset('assets/logo.png', width: 30, height: 30, errorBuilder: (_, _, _) => const SizedBox(width: 30, height: 30))),
                        const SizedBox(width: 10),
                        Text('Précis', key: const ValueKey('pc-brand'), style: TextStyle(fontSize: 22, color: scheme.onSurface)),
                      ],
                    ),
                  ),
                ),
              ),
              Flexible(flex: 6, child: Align(alignment: Alignment.centerLeft, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 720), child: const PcSearchBar()))),
              const Spacer(),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const WindowButtons(),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(right: 10, bottom: 4),
                      child: Align(alignment: Alignment.centerRight, child: UpToDate(small: true, short: narrow)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The pages, down the left, under "Compose". The page you are on sits in
/// a pill. Focus carries its count in red, Chats a dot when somebody wrote,
/// Feed and Noise how much is unread. Folded, it shows pictures only.
class PcSide extends ConsumerWidget {
  const PcSide({super.key, required this.folded});
  final bool folded;

  static const _red = Color(0xFFC3362B);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final place = ref.watch(phonePlaceProvider);
    final focus = ref.watch(focusMailProvider).value?.length ?? 0;
    final chats = ref.watch(chatsUnreadProvider);
    final feed = ref.watch(feedMailProvider).where((i) => i.unread).length;
    final noise = ref.watch(noiseMailProvider).where((i) => i.unread).length;
    final scheduled = ref.watch(scheduledEmailsProvider).value?.length ?? 0;

    // Opening Feed counts as having seen what is new in it.
    void markSeen() {
      if (ref.read(destinationProvider) != Destination.feed) return;
      final newest = ref.read(newestFeedsIdProvider).value;
      if (newest != null) unawaited(ref.read(feedsSeenUpToProvider.notifier).markSeen(newest));
    }

    ref.listen(destinationProvider, (_, _) => markSeen());
    ref.listen(newestFeedsIdProvider, (_, _) => markSeen());
    ref.listen(feedsSeenUpToProvider, (_, _) => markSeen());

    Widget item(PhonePlace p, IconData icon, String label, {int count = 0, bool red = false, bool dot = false}) {
      final on = p == place;
      final fg = on ? scheme.onSecondaryContainer : scheme.onSurface;
      Widget? mark;
      if (dot && count > 0) {
        mark = Container(key: const ValueKey('chats-badge'), width: 8, height: 8, decoration: const BoxDecoration(color: _red, shape: BoxShape.circle));
      } else if (red && count > 0) {
        mark = Container(
          key: const ValueKey('focus-badge'),
          constraints: BoxConstraints(minWidth: folded ? 16 : 20),
          height: folded ? 16 : 20,
          padding: EdgeInsets.symmetric(horizontal: folded ? 4 : 6),
          decoration: BoxDecoration(color: _red, borderRadius: BorderRadius.circular(10)),
          alignment: Alignment.center,
          child: Text('$count', textScaler: TextScaler.noScaling, style: TextStyle(fontSize: folded ? 10 : 11, fontWeight: FontWeight.w700, color: Colors.white, height: 1)),
        );
      } else if (count > 0 && !folded) {
        mark = Text('$count', key: ValueKey('side-count-${p.name}'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: fg));
      }
      final pic = AppIcon(icon, size: 24, fill: on ? 1 : 0, color: on ? fg : scheme.onSurface);
      return Tooltip(
        message: folded ? label : '',
        waitDuration: const Duration(milliseconds: 500),
        child: Material(
          color: on ? scheme.secondaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(22),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('side-${p.name}'),
            onTap: () {
              if (ref.read(searchOpenProvider)) ref.read(searchOpenProvider.notifier).close();
              goToPlace(ref, p);
            },
            child: SizedBox(
              height: 44,
              width: folded ? 56 : null,
              child: folded
                  ? Stack(
                      alignment: Alignment.center,
                      children: [
                        pic,
                        if (mark != null) Positioned(right: dot ? 12 : 6, top: dot ? 8 : 4, child: mark),
                      ],
                    )
                  : Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        children: [
                          pic,
                          const SizedBox(width: 18),
                          Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: fg))),
                          ?mark,
                        ],
                      ),
                    ),
            ),
          ),
        ),
      );
    }

    const gap = SizedBox(height: 2);
    return SizedBox(
      key: const ValueKey('pc-side'),
      width: folded ? 80 : 232,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 14),
        child: Column(
          crossAxisAlignment: folded ? CrossAxisAlignment.center : CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: folded ? Alignment.center : Alignment.centerLeft,
              child: Padding(
                padding: EdgeInsets.only(left: folded ? 0 : 4, bottom: 14),
                child: folded
                    ? FloatingActionButton(
                        key: const ValueKey('pc-compose'),
                        heroTag: 'compose-fab',
                        tooltip: 'Compose (Ctrl+N)',
                        onPressed: () => Actions.maybeInvoke(context, const ComposeIntent()),
                        child: const AppIcon(Icons.edit_rounded, fill: 1),
                      )
                    : FloatingActionButton.extended(
                        key: const ValueKey('pc-compose'),
                        heroTag: 'compose-fab',
                        tooltip: 'Compose (Ctrl+N)',
                        onPressed: () => Actions.maybeInvoke(context, const ComposeIntent()),
                        icon: const AppIcon(Icons.edit_rounded, fill: 1),
                        label: const Text('Compose'),
                      ),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: folded ? CrossAxisAlignment.center : CrossAxisAlignment.stretch,
                  children: [
                    item(PhonePlace.today, Destination.today.icon, 'Précis'),
                    gap,
                    item(PhonePlace.focus, Destination.focus.icon, 'Focus', count: focus, red: true),
                    gap,
                    item(PhonePlace.chats, Destination.chats.icon, 'Chats', count: chats, dot: true),
                    gap,
                    item(PhonePlace.feed, Destination.feed.icon, 'Feed', count: feed),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                      child: SizedBox(width: folded ? 40 : null, child: Divider(height: 1, thickness: 1, color: PhoneLook.of(context)!.line)),
                    ),
                    item(PhonePlace.sent, Icons.send_outlined, 'Sent'),
                    gap,
                    item(PhonePlace.scheduled, Icons.schedule_send_outlined, 'Scheduled', count: scheduled),
                    gap,
                    item(PhonePlace.done, Icons.task_alt_rounded, 'Done'),
                    gap,
                    item(PhonePlace.attachments, Destination.attachments.icon, 'Attachments'),
                    gap,
                    item(PhonePlace.noise, Icons.notifications_off_outlined, 'Noise', count: noise),
                  ],
                ),
              ),
            ),
            item(PhonePlace.settings, Destination.settings.icon, 'Settings'),
          ],
        ),
      ),
    );
  }
}

/// Windows' three buttons (minimize, full size, close), at the right end of
/// the top row where the title bar's used to be.
class WindowButtons extends ConsumerStatefulWidget {
  const WindowButtons({super.key});

  @override
  ConsumerState<WindowButtons> createState() => _WindowButtonsState();
}

class _WindowButtonsState extends ConsumerState<WindowButtons> with WindowListener {
  bool _maximized = false;
  bool _live = false;

  @override
  void initState() {
    super.initState();
    _live = ref.read(windowChromeProvider);
    if (!_live) return;
    windowManager.addListener(this);
    windowManager.isMaximized().then((m) {
      if (mounted) setState(() => _maximized = m);
    });
  }

  @override
  void dispose() {
    if (_live) windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowMaximize() => setState(() => _maximized = true);

  @override
  void onWindowUnmaximize() => setState(() => _maximized = false);

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _CaptionButton(key: const ValueKey('window-minimize'), icon: Icons.remove_rounded, tooltip: 'Minimize', onPressed: () => windowManager.minimize()),
          _CaptionButton(
            key: const ValueKey('window-maximize'),
            icon: _maximized ? Icons.filter_none_rounded : Icons.crop_square_rounded,
            tooltip: _maximized ? 'Restore' : 'Maximize',
            onPressed: () => _maximized ? windowManager.unmaximize() : windowManager.maximize(),
          ),
          _CaptionButton(key: const ValueKey('window-close'), icon: Icons.close_rounded, tooltip: 'Close', onPressed: () => windowManager.close(), danger: true),
        ],
      );
}

class _CaptionButton extends StatefulWidget {
  const _CaptionButton({super.key, required this.icon, required this.tooltip, required this.onPressed, this.danger = false});
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  /// Close turns red under the pointer, as Windows does.
  final bool danger;

  @override
  State<_CaptionButton> createState() => _CaptionButtonState();
}

class _CaptionButtonState extends State<_CaptionButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final background = !_hover ? Colors.transparent : (widget.danger ? const Color(0xFFC42B1C) : scheme.onSurface.withValues(alpha: 0.08));
    final foreground = _hover && widget.danger ? Colors.white : scheme.onSurface;
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 600),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: Container(
            width: 46,
            height: 36,
            color: background,
            alignment: Alignment.center,
            child: AppIcon(widget.icon, size: 16, color: foreground),
          ),
        ),
      ),
    );
  }
}
