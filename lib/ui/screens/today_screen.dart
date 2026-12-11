import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/account_scope.dart';
import '../../app/calendar_link.dart';
import '../../app/calendar_state.dart';
import '../../app/compose_state.dart';
import '../../app/conversation_state.dart';
import '../../app/destinations.dart';
import '../../app/layout.dart';
import '../../app/mail_state.dart';
import '../../app/people_state.dart';
import '../../app/settings_navigation.dart';
import '../../app/time_format.dart';
import '../../app/timely_state.dart';
import '../../app/today_cards.dart';
import '../../helper/helper_sync.dart';
import '../../store/database.dart';
import '../../store/done_queries.dart';
import '../../store/helper_queries.dart';
import '../../store/mail_queries.dart';
import '../../store/planner_queries.dart';
import '../../sync/calendar_sync.dart';
import '../../sync/sync_controller.dart';
import '../../sync/waiting_sends.dart';
import '../phone/phone_parts.dart';
import '../theme/phone_theme.dart';
import '../theme/tokens.dart';
import '../widgets/app_icon.dart';
import '../widgets/item_menu.dart';
import '../widgets/reading_line.dart';
import '../widgets/tonal_avatar.dart';
import 'chats/later_dialogs.dart';
import 'chats/people_list_pane.dart' show relativeTime;
import 'chats/thread_view_panel.dart';
import 'chats/timely_strip.dart';
import 'mail/mail_widgets.dart' show openMail, putOffFocusMail;
import 'page_type.dart';
import 'trip_cards.dart';

/// Today's calendar events, in the calendars the user shows.
final todayEventsProvider = StreamProvider<List<PlannerEvent>>((ref) {
  // The day is asked for, not remembered: with Précis left open overnight
  // the card moves on to the new day by itself.
  final start = ref.watch(todayDateProvider);
  return watchShownEvents(ref, start, DateTime(start.year, start.month, start.day + 1));
});

/// What Schedule shows right now: today's events that are not over. An
/// event with a time leaves the card once its end time has passed; an
/// all-day one stays the whole day. (One with no end time stays too: when
/// it is over is not known.)
List<PlannerEvent> scheduleNow(List<PlannerEvent> events, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  return [
    for (final e in events)
      if (e.startAt != null && (e.allDay ? allDayCovers(e, today) : (e.endAt == null || e.endAt!.isAfter(now)))) e,
  ]..sort((a, b) => a.allDay == b.allDay ? a.startAt!.compareTo(b.startAt!) : (a.allDay ? -1 : 1));
}

final waitingOnProvider = StreamProvider<List<WaitingItem>>((ref) => ref.watch(databaseProvider).watchWaitingOn(accountId: ref.watch(accountScopeProvider)));
final sentNotReadYetProvider = StreamProvider<int>((ref) => ref.watch(databaseProvider).watchSentWithoutWordsCount(accountId: ref.watch(accountScopeProvider)));
final laterRowsProvider = StreamProvider<List<LaterRow>>((ref) => ref.watch(databaseProvider).watchLaterRows());
final openRemindersProvider = StreamProvider<List<Reminder>>((ref) => ref.watch(databaseProvider).watchReminders());
final doneTodayProvider = StreamProvider<List<DoneItem>>((ref) => ref.watch(databaseProvider).watchDoneToday(day: ref.watch(todayDateProvider)));

/// The front page: the day in cards. Needs you (filled once the assistant
/// is connected), who the user is waiting on, the day's calendar, a few
/// things worth a glance, what was put off, and what is done.
/// Whether the Précis page is being moved under a finger. The phone's write
/// button steps out of the way while it is, and comes back when it rests.
final pageMovingProvider = NotifierProvider<PageMoving, bool>(PageMoving.new);

/// Whether "Good to know" shows every line, not only its first ten.
class KnowAll extends Notifier<bool> {
  @override
  bool build() => false;
  void set(bool all) => state = all;
}

final knowAllProvider = NotifierProvider<KnowAll, bool>(KnowAll.new);

class PageMoving extends Notifier<bool> {
  @override
  bool build() => false;
  void set(bool moving) {
    // The page can be let go of after the app itself has closed.
    if (!ref.mounted) return;
    if (state != moving) state = moving;
  }
}

class TodayScreen extends ConsumerStatefulWidget {
  const TodayScreen({super.key});

  @override
  ConsumerState<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends ConsumerState<TodayScreen> {
  late final OpenThreadNotifier _openThread;
  late final PageMoving _moving;
  Timer? _tick;
  Timer? _rest;

  /// How long the page must lie still before the write button comes back.
  static const _restAfter = Duration(milliseconds: 700);

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0) return false;
    if (n is ScrollUpdateNotification && n.dragDetails != null || n is ScrollStartNotification && n.dragDetails != null) {
      _rest?.cancel();
      _moving.set(true);
    } else if (n is ScrollEndNotification) {
      _rest?.cancel();
      _rest = Timer(_restAfter, () => _moving.set(false));
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    _openThread = ref.read(openThreadProvider.notifier);
    _moving = ref.read(pageMovingProvider.notifier);
    // Opening Today brings the calendar up to date.
    unawaited(ref.read(calendarSyncProvider).syncNow().catchError((Object _) {}));
    // Times on the page ("in 2 hours", what has passed) move with the clock.
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _rest?.cancel();
    // An email opened here does not follow the user to Chats.
    final notifier = _openThread;
    final moving = _moving;
    Future.microtask(() {
      notifier.close();
      moving.set(false);
    });
    super.dispose();
  }

  static String _greeting(DateTime now, String? name) {
    final part = now.hour < 12 ? 'Good morning' : (now.hour < 18 ? 'Good afternoon' : 'Good evening');
    final first = (name ?? '').trim().split(RegExp(r'\s+')).first;
    return first.isEmpty ? part : '$part, $first';
  }

  static String _date(DateTime d) {
    const days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    const months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
    return '${days[d.weekday - 1]}, ${months[d.month - 1]} ${d.day}';
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final now = DateTime.now();
    final accounts = ref.watch(accountsProvider).value ?? const <Account>[];
    final name = accounts.isEmpty ? null : accounts.first.displayName;
    final openThread = ref.watch(openThreadProvider);
    final phone = isCompactLayout(context, ref);
    final gmail = PhoneLook.of(context) != null;
    final pc = PhoneLook.of(context)?.pc ?? false;
    // The parts turned off in Settings are not on the page at all.
    final off = ref.watch(todayCardsOffProvider).value ?? const <String>{};
    bool on(TodayCard c) => !off.contains(c.id);
    final order = ref.watch(todayCardsOrderProvider).value ?? TodayCard.values;
    // A card with nothing in it is not drawn (only Schedule is). With nothing
    // in the whole left column, the right column is the page.
    final leftHasSomething = (on(TodayCard.needsYou) && (ref.watch(focusMailProvider).value ?? const <MailItem>[]).isNotEmpty) ||
        (on(TodayCard.goodToKnow) && _goodToKnowItems(ref).isNotEmpty) ||
        (on(TodayCard.waitingOn) && (ref.watch(waitingOnProvider).value ?? const <WaitingItem>[]).isNotEmpty);
    // Nothing on the whole page, and nothing on the calendar: it says so,
    // and says what will show here.
    final cards = ref.watch(helperCardsProvider).value ?? const <HelperCard>[];
    final assistant = ref.watch(readingsShownProvider).value ?? false;
    final timely = ref.watch(timelyItemsProvider).value ?? const [];
    final quiet = !leftHasSomething &&
        [for (final c in FyiCard.values) if (!off.contains(c.id)) ...timelyDue(timely, now, card: c)].isEmpty &&
        (!assistant || ((!on(TodayCard.travel) || travelNow(cards, now).isEmpty) && (!on(TodayCard.bookings) || bookingsNow(cards, now).isEmpty))) &&
        (!on(TodayCard.later) ||
            ((ref.watch(laterRowsProvider).value ?? const <LaterRow>[]).isEmpty &&
                (ref.watch(openRemindersProvider).value ?? const <Reminder>[]).isEmpty &&
                (ref.watch(focusLaterProvider).value ?? const <MailItem>[]).isEmpty)) &&
        (!on(TodayCard.done) || (ref.watch(doneTodayProvider).value ?? const <DoneItem>[]).isEmpty) &&
        (!on(TodayCard.schedule) || scheduleNow(ref.watch(todayEventsProvider).value ?? const <PlannerEvent>[], now).isEmpty);

    return LayoutBuilder(
      builder: (context, box) {
        final two = box.maxWidth >= 860 && leftHasSomething;
        // The parts in the user's order (Settings, "The Précis page"). In
        // one column the whole page follows it. In two, the left column
        // keeps its three parts and The Lede stays on top; the order holds
        // within each column.
        Widget part(TodayCard c) => switch (c) {
              TodayCard.lede => const _Sentence(),
              TodayCard.needsYou => const _NeedsYou(),
              TodayCard.goodToKnow => const _GoodToKnow(),
              TodayCard.waitingOn => const _WaitingOn(),
              TodayCard.schedule => const _Schedule(),
              TodayCard.otp => const _Fyi(FyiCard.otp),
              TodayCard.travel => const _Travel(),
              TodayCard.bookings => const _Bookings(),
              TodayCard.deliveries => const _Fyi(FyiCard.deliveries),
              TodayCard.payments => const _Fyi(FyiCard.payments),
              TodayCard.fyi => const _Fyi(FyiCard.fyi),
              TodayCard.later => const _Later(),
              TodayCard.done => const _Done(),
            };
        const leftParts = {TodayCard.needsYou, TodayCard.goodToKnow, TodayCard.waitingOn};
        final shown = [for (final c in order) if (on(c)) c];
        final left = [for (final c in shown) if (leftParts.contains(c)) part(c)];
        final right = [for (final c in shown) if (!leftParts.contains(c) && c != TodayCard.lede) part(c)];
        final ledeFirst = shown.isNotEmpty && shown.first == TodayCard.lede;
        final one = [
          if (!gmail && !ledeFirst) const SizedBox(height: AppSpace.lg),
          for (final c in shown) ...[
            part(c),
            if (c == TodayCard.lede && !gmail) SizedBox(height: ledeFirst ? AppSpace.lg : AppSpace.md),
          ],
        ];
        return Stack(
          children: [
            // Fills its area, so a short page starts at the top.
            Positioned.fill(
              child: NotificationListener<ScrollNotification>(
                onNotification: phone ? _onScroll : null,
                child: SingleChildScrollView(
                key: const PageStorageKey('today-scroll'),
                // On a phone the last card clears the write button.
                padding: pc ? const EdgeInsets.fromLTRB(6, 6, 16, 24) : gmail ? const EdgeInsets.only(bottom: 96) : (phone ? const EdgeInsets.fromLTRB(18, 12, 18, 88) : const EdgeInsets.fromLTRB(24, 14, 16, 24)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (pc)
                      // The PC: the greeting with the date after it on one
                      // line ("Up to date" is in the top row of the window).
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Flexible(child: Text(_greeting(now, name), key: const ValueKey('today-greeting'), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 28, height: 1.2, fontWeight: FontWeight.w400, color: scheme.onSurface))),
                            const SizedBox(width: 14),
                            Text(_date(now), key: const ValueKey('today-date'), maxLines: 1, style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
                            const Spacer(),
                            const _WaitingToSend(small: true),
                          ],
                        ),
                      )
                    else if (gmail) ...[
                      // Gmail's grey line: the date, with "Up to date" at its
                      // right end. Then the greeting on one line of its own.
                      PhoneBand(
                        _date(now),
                        textKey: const ValueKey('today-date'),
                        trailing: const Row(mainAxisSize: MainAxisSize.min, children: [_WaitingToSend(small: true), UpToDate(small: true)]),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(_greeting(now, name), key: const ValueKey('today-greeting'), maxLines: 1, softWrap: false, style: TextStyle(fontSize: 26, height: 1.2, fontWeight: FontWeight.w400, color: scheme.onSurface)),
                        ),
                      ),
                    ] else if (phone) ...[
                      // On a phone: the date with the small pills beside it,
                      // then the greeting on one line of its own, never wrapped.
                      Row(
                        children: [
                          Expanded(
                            child: Text(_date(now), key: const ValueKey('today-date'), maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
                          ),
                          const _WaitingToSend(small: true),
                          const UpToDate(small: true),
                        ],
                      ),
                      const SizedBox(height: 2),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(_greeting(now, name), key: const ValueKey('today-greeting'), maxLines: 1, softWrap: false, style: text.headlineMedium!.copyWith(fontSize: (text.headlineMedium!.fontSize ?? 28) + 2)),
                      ),
                    ] else
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _date(now),
                                  key: const ValueKey('today-date'),
                                  style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
                                ),
                                const SizedBox(height: 2),
                                Text(_greeting(now, name), key: const ValueKey('today-greeting'), style: text.headlineMedium),
                              ],
                            ),
                          ),
                          const _WaitingToSend(),
                          const UpToDate(),
                        ],
                      ),
                    if (two) ...[
                      if (on(TodayCard.lede)) const _Sentence(),
                      if (!gmail) const SizedBox(height: AppSpace.lg),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 4,
                            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: left),
                          ),
                          const SizedBox(width: AppSpace.md),
                          Expanded(
                            flex: 3,
                            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: right),
                          ),
                        ],
                      ),
                    ] else
                      ...one,
                    if (quiet) const _QuietDay(),
                  ],
                ),
              ),
              ),
            ),
            // An email opened from a line slides in over the page from the
            // right, the same way the full thread does in Chats. A click
            // beside it closes it.
            if (openThread != null)
              KeyedSubtree(
                key: const ValueKey('today-email'),
                child: ThreadViewPanel(key: ValueKey(openThread), threadKey: openThread),
              ),
          ],
        );
      },
    );
  }
}

/// A page with nothing on it says so, and says what will show.
class _QuietDay extends StatelessWidget {
  const _QuietDay();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    if (PhoneLook.of(context) != null) {
      return const PhoneQuiet(key: ValueKey('today-quiet'), icon: Icons.wb_twilight_rounded, title: 'A quiet day.', message: 'Nothing needs your attention right now. Trips, deliveries and payments show here when there are any.', top: 60);
    }
    return Padding(
      key: const ValueKey('today-quiet'),
      padding: const EdgeInsets.fromLTRB(24, 72, 24, 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: Column(
            children: [
              AppIcon(Icons.wb_twilight_rounded, size: 44, color: scheme.surfaceContainerHighest),
              const SizedBox(height: 10),
              Text('A quiet day.', style: text.titleMedium!.copyWith(fontSize: 19, fontWeight: FontWeight.w500, color: scheme.onSurface)),
              const SizedBox(height: 6),
              Text(
                'Nothing needs your attention right now. Trips, deliveries and payments show here when there are any.',
                textAlign: TextAlign.center,
                style: rowTitle(context).copyWith(fontWeight: FontWeight.w400, height: 1.5, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What "Good to know" lists now: nothing while the assistant is off, and
/// never what FYI already lists.
List<MailItem> _goodToKnowItems(WidgetRef ref) {
  if (!(ref.watch(readingsShownProvider).value ?? false)) return const [];
  final inFyi = {for (final t in timelyDue(ref.watch(timelyItemsProvider).value ?? const [], DateTime.now())) t.messageId};
  return [
    for (final i in ref.watch(goodToKnowProvider).value ?? const <MailItem>[])
      if (!inFyi.contains(i.id)) i,
  ];
}

/// One group on the page: a small label (an icon, its name, how many), then
/// its lines on a quiet card. A group with no lines is not drawn at all,
/// unless it is [alwaysShown].
class _Section extends StatelessWidget {
  const _Section({required this.id, required this.icon, required this.title, required this.children, this.count, this.empty, this.alwaysShown = false, this.alarm, this.labelColor, this.boxed = true});

  /// On the phone: whether each child is one line, to be put in a box of its
  /// own. False when the one child draws its own boxes.
  final bool boxed;
  final String id;
  final IconData icon;
  final String title;
  final int? count;
  final List<Widget> children;

  /// What to say when there are no lines, on a group that is [alwaysShown].
  final String? empty;
  final bool alwaysShown;

  /// The whole card takes this color to draw the eye: yellow for a delay,
  /// red for a cancellation. Nothing else on the page is colored.
  final Color? alarm;

  /// The label's own color (Needs you keeps its pink); gray otherwise.
  final Color? labelColor;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty && !alwaysShown) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final look = PhoneLook.of(context);
    if (look != null) {
      // Gmail's list: a small label, then each line in its own box.
      return Padding(
        key: ValueKey('today-$id'),
        padding: const EdgeInsets.only(bottom: 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PhoneLabel(title, textKey: ValueKey('today-label-$id'), count: count != null && count! > 0 ? '$count' : null, countKey: ValueKey('today-count-$id')),
            SegTint(
              color: alarm == null ? null : Color.alphaBlend(alarm!.withValues(alpha: 0.22), look.row),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: children.isEmpty
                    ? (empty == null ? const SizedBox.shrink() : PageLines(lines: [Padding(padding: const EdgeInsets.all(16), child: Text(empty!, style: lineSmall(context)))]))
                    : (boxed ? PageLines(lines: children) : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children)),
              ),
            ),
          ],
        ),
      );
    }
    final tone = alarm ?? labelColor ?? scheme.onSurfaceVariant;
    final label = sectionLabel(context, color: tone);
    return Padding(
      key: ValueKey('today-$id'),
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 6, 7),
            child: Row(
              children: [
                AppIcon(icon, size: 15, color: tone),
                const SizedBox(width: 7),
                Expanded(child: Text(title.toUpperCase(), key: ValueKey('today-label-$id'), style: label)),
                if (count != null && count! > 0) Text('$count', key: ValueKey('today-count-$id'), style: label.copyWith(letterSpacing: 0)),
              ],
            ),
          ),
          Material(
            key: ValueKey('today-card-$id'),
            color: alarm == null ? scheme.surfaceContainerLowest : Color.alphaBlend(alarm!.withValues(alpha: 0.2), scheme.surfaceContainerLowest),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppShapes.lgIncreased),
              side: alarm == null ? BorderSide.none : BorderSide(color: alarm!, width: 1.5),
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (children.isEmpty && empty != null) Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Text(empty!, style: rowSmall(context))),
                  for (var i = 0; i < children.length; i++) ...[if (i > 0) Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.35)), children[i]],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// "1 message waiting to send": written with no signal, sent by itself when
/// the signal returns. Shown only while something is waiting.
class _WaitingToSend extends ConsumerWidget {
  const _WaitingToSend({this.small = false});

  /// On a phone: small enough to sit beside the date.
  final bool small;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ref.watch(waitingSendCountProvider).value ?? 0;
    if (n == 0) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Tooltip(
        message: 'On ${n == 1 ? 'its' : 'their'} way out. With no signal, Précis sends ${n == 1 ? 'it' : 'them'} by itself when the signal returns.',
        child: Container(
          key: const ValueKey('today-waiting-to-send'),
          padding: small ? const EdgeInsets.symmetric(horizontal: 7, vertical: 1) : const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(color: scheme.tertiaryContainer, borderRadius: BorderRadius.circular(AppShapes.full)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(Icons.schedule_send_outlined, size: small ? 11 : 14, color: scheme.onTertiaryContainer),
              SizedBox(width: small ? 4 : 6),
              Text('Sending $n', style: (small ? text.labelSmall! : text.labelMedium!).copyWith(color: scheme.onTertiaryContainer)),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Up to date · 8:02 AM": this device is in step with the helper, and when
/// it last checked. Shown only while the device follows a helper. Clicking
/// it checks everything right now: new mail, the helper, the calendar.
class UpToDate extends ConsumerStatefulWidget {
  const UpToDate({super.key, this.small = false, this.short = false});

  /// On a phone: small enough to sit beside the date.
  final bool small;

  /// In a narrow PC window: the time alone, without the words.
  final bool short;

  @override
  ConsumerState<UpToDate> createState() => _UpToDateState();
}

class _UpToDateState extends ConsumerState<UpToDate> {
  bool _busy = false;

  Future<void> _check() async {
    if (_busy) return;
    setState(() => _busy = true);
    final helper = ref.read(helperProvider.notifier);
    final mail = ref.read(syncControllerProvider);
    final calendar = ref.read(calendarSyncProvider);
    try {
      // New mail and the calendar first, then the helper, so what it says
      // about the mail that just came in arrives in the same round.
      await Future.wait<void>([
        mail.checkNow(),
        calendar.syncNow().then<void>((_) {}).catchError((Object _) {}),
        helper.syncNow().catchError((Object _) {}),
      ]);
      await helper.syncNow();
    } catch (_) {
      // What went wrong shows where it always does (the pill turns red).
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final link = ref.watch(helperProvider);
    final at = link.inStepAt;
    if (!link.connected || at == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final behind = link.error != null;
    final small = widget.small;
    if (PhoneLook.of(context) != null) {
      // On Gmail's grey line: a dot, the words, and the round arrow.
      final grey = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);
      return Tooltip(
        message: 'Check for new mail now',
        child: InkWell(
          key: const ValueKey('today-up-to-date'),
          borderRadius: BorderRadius.circular(16),
          onTap: _busy ? null : _check,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_busy)
                  const SizedBox(key: ValueKey('today-checking'), width: 10, height: 10, child: CircularProgressIndicator(strokeWidth: 2))
                else
                  Container(width: 8, height: 8, decoration: BoxDecoration(color: behind ? scheme.error : const Color(0xFF63C174), shape: BoxShape.circle)),
                const SizedBox(width: 6),
                Text(_busy ? 'Checking…' : (widget.short ? _clock(at) : '${behind ? 'Last in step' : 'Up to date'} · ${_clock(at)}'), maxLines: 1, style: grey),
                if (!_busy) ...[const SizedBox(width: 6), AppIcon(Icons.refresh_rounded, size: PhoneLook.of(context)!.pc ? 16 : 20, color: scheme.onSurfaceVariant)],
              ],
            ),
          ),
        ),
      );
    }
    return Tooltip(
      message: 'Check for new mail now',
      child: Material(
        key: const ValueKey('today-up-to-date'),
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(AppShapes.full),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _busy ? null : _check,
          child: Padding(
            padding: small ? const EdgeInsets.symmetric(horizontal: 7, vertical: 2) : const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_busy)
                  SizedBox(key: const ValueKey('today-checking'), width: small ? 8 : 10, height: small ? 8 : 10, child: const CircularProgressIndicator(strokeWidth: 2))
                else
                  Container(width: small ? 6 : 8, height: small ? 6 : 8, decoration: BoxDecoration(color: behind ? scheme.error : const Color(0xFF81C784), shape: BoxShape.circle)),
                SizedBox(width: small ? 5 : 8),
                Text(_busy ? 'Checking…' : '${behind ? 'Last in step' : 'Up to date'} · ${_clock(at)}', style: (small ? text.labelSmall! : text.labelMedium!).copyWith(color: scheme.onSurfaceVariant)),
                if (!_busy) ...[
                  SizedBox(width: small ? 4 : 6),
                  AppIcon(Icons.refresh_rounded, size: small ? 11 : 14, color: scheme.onSurfaceVariant),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _clock(DateTime t) => clockTime(t.toLocal());

/// The one sentence at the top of the page ("The Lede"), written by the
/// assistant from the lines below it: white words beside a thin line, with
/// its label, when it was written, and an x to put it away.
class _Sentence extends ConsumerWidget {
  const _Sentence();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(daySentenceProvider).value;
    if (s == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final now = DateTime.now();
    final sameDay = s.at.year == now.year && s.at.month == now.month && s.at.day == now.day;
    if (PhoneLook.of(context) != null) {
      // In the place Gmail gives its summary card.
      final on = scheme.onPrimaryContainer;
      return Container(
        key: const ValueKey('today-sentence'),
        margin: const EdgeInsets.fromLTRB(8, 0, 8, 6),
        padding: const EdgeInsets.fromLTRB(16, 8, 6, 14),
        decoration: BoxDecoration(color: scheme.primaryContainer, borderRadius: BorderRadius.circular(20)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                AppIcon(Icons.auto_awesome_rounded, size: 18, fill: 1, color: on),
                const SizedBox(width: 8),
                Expanded(child: Text('The Lede', key: const ValueKey('today-sentence-label'), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: on))),
                IconButton(
                  key: const ValueKey('today-sentence-dismiss'),
                  tooltip: 'Dismiss',
                  visualDensity: VisualDensity.compact,
                  icon: AppIcon(Icons.close_rounded, size: 20, color: on),
                  onPressed: () {
                    final db = ref.read(databaseProvider);
                    db.dismissDaySentence(s.at);
                    sayDone(context, 'Dismissed. It comes back when there is something new.', undo: () => db.dismissDaySentence(null));
                  },
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: Text(timesInText(s.text), key: const ValueKey('today-sentence-text'), style: TextStyle(fontSize: 16, height: 1.45, color: on)),
            ),
            const SizedBox(height: 8),
            Text(
              'Written ${sameDay ? _clock(s.at) : 'on ${const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][s.at.month - 1]} ${s.at.day} at ${_clock(s.at)}'}${s.after > 0 ? ', after ${s.after} new email${s.after == 1 ? '' : 's'}' : ''}',
              key: const ValueKey('today-sentence-when'),
              style: TextStyle(fontSize: 12, color: on.withValues(alpha: 0.8)),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Container(
        key: const ValueKey('today-sentence'),
        decoration: BoxDecoration(border: Border(left: BorderSide(color: scheme.primary, width: 3))),
        padding: const EdgeInsets.fromLTRB(13, 1, 0, 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AppIcon(Icons.auto_awesome_rounded, size: 14, color: scheme.primary),
                      const SizedBox(width: 6),
                      Text('THE LEDE', key: const ValueKey('today-sentence-label'), style: sectionLabel(context, color: scheme.primary)),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(timesInText(s.text), key: const ValueKey('today-sentence-text'), style: text.titleMedium!.copyWith(fontSize: 16, height: 1.36, fontWeight: FontWeight.w400, color: scheme.onSurface)),
                  const SizedBox(height: 5),
                  Text(
                    'Written ${sameDay ? _clock(s.at) : 'on ${const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][s.at.month - 1]} ${s.at.day} at ${_clock(s.at)}'}${s.after > 0 ? ', after ${s.after} new email${s.after == 1 ? '' : 's'}' : ''}',
                    key: const ValueKey('today-sentence-when'),
                    style: rowSmall(context),
                  ),
                ],
              ),
            ),
            // Dismiss: it goes away here and on your other devices, until there is something new to say.
            IconButton(
              key: const ValueKey('today-sentence-dismiss'),
              tooltip: 'Dismiss',
              visualDensity: VisualDensity.compact,
              icon: AppIcon(Icons.close_rounded, size: 18, color: scheme.onSurfaceVariant),
              onPressed: () {
                final db = ref.read(databaseProvider);
                final messenger = ScaffoldMessenger.of(context);
                db.dismissDaySentence(s.at);
                messenger.hideCurrentSnackBar();
                messenger.showSnackBar(SnackBar(
                  persist: false,
                  duration: const Duration(seconds: 8),
                  content: const Text('Dismissed. It comes back when there is something new.'),
                  behavior: SnackBarBehavior.floating,
                  action: SnackBarAction(label: 'Undo', onPressed: () => db.dismissDaySentence(null)),
                ));
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// The emails in Focus: what to do in bold; who it is from, by when, and
/// why on the line under it; then Done and Later.
class _NeedsYou extends ConsumerWidget {
  const _NeedsYou();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final small = rowSmall(context);
    final items = ref.watch(focusMailProvider).value ?? const <MailItem>[];
    if (PhoneLook.of(context) != null) {
      void open(MailItem i) {
        ref.read(openMailProvider('focus').notifier).open(i.id);
        openMail(ref, i);
        ref.read(destinationProvider.notifier).select(Destination.focus, fromToday: true);
      }

      return _Section(
        id: 'needs-you',
        icon: Icons.bolt_rounded,
        title: 'Needs you',
        count: items.length,
        children: [
          for (final i in items.take(8))
            Builder(builder: (context) {
              final due = i.reading?.due;
              final late = due != null && due.isBefore(DateTime.now());
              final why = (i.reading?.line ?? '').isNotEmpty && i.reading!.line != i.ask ? i.reading!.line : '';
              return Listener(
                onPointerDown: (e) => lastPressAt = e.position,
                child: PhoneMailRow(
                  tapKey: ValueKey('needs-${i.id}'),
                  onTap: () => open(i),
                  onLongPress: () => showItemMenu(context, lastPressAt, _needsMenu(context, ref, i)),
                  leading: TonalAvatar(identityKey: i.senderKey, name: i.senderName, size: 40),
                  name: i.senderName,
                  unread: i.unread,
                  date: relativeTime(i.at),
                  subject: i.ask,
                  snippet: why,
                  tags: [if (due != null) PhoneTag(late ? 'Late' : 'By ${dueShort(due)}', key: ValueKey('needs-by-${i.id}'), kind: late ? PhoneTagKind.late : PhoneTagKind.due)],
                  end: [
                    LineTap(key: ValueKey('needs-done-${i.id}'), icon: Icons.check_circle_outline_rounded, tooltip: 'Done', onTap: () => ref.read(databaseProvider).setMessagesDone([i.id], true)),
                    LineTap(key: ValueKey('needs-later-${i.id}'), icon: Icons.schedule_rounded, tooltip: 'Later', onTap: () => putOffFocusMail(context, ref, i)),
                  ],
                  // An email written for the user to look over and send.
                  below: (i.reading?.draft ?? '').isEmpty
                      ? null
                      : Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: FilledButton.tonalIcon(
                              key: ValueKey('needs-draft-${i.id}'),
                              style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                              onPressed: () {
                                open(i);
                                ref.read(replyRequestProvider.notifier).open(ComposeRequest.reply(i.id, rowKey: i.rowKey, body: i.reading!.draft));
                              },
                              icon: const AppIcon(Icons.edit_note_rounded, size: 18),
                              label: const Text('Review draft'),
                            ),
                          ),
                        ),
                ),
              );
            }),
          if (items.length > 8)
            PhoneItem(
              tapKey: const ValueKey('needs-more'),
              onTap: () => ref.read(destinationProvider.notifier).select(Destination.focus, fromToday: true),
              title: '${items.length - 8} more in Focus',
              trailing: AppIcon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
            ),
        ],
      );
    }
    return _Section(
      id: 'needs-you',
      icon: Icons.bolt_rounded,
      labelColor: focusColor,
      title: 'Needs you',
      count: items.length,
      children: [
        for (final i in items.take(8))
          InkWell(
            key: ValueKey('needs-${i.id}'),
            onTapDown: (d) => lastPressAt = d.globalPosition,
            onSecondaryTapUp: (d) => showItemMenu(context, d.globalPosition, _needsMenu(context, ref, i)),
            onLongPress: () => showItemMenu(context, lastPressAt, _needsMenu(context, ref, i)),
            onTap: () {
              ref.read(openMailProvider('focus').notifier).open(i.id);
              openMail(ref, i);
              ref.read(destinationProvider.notifier).select(Destination.focus, fromToday: true);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(padding: const EdgeInsets.only(top: 1), child: TonalAvatar(identityKey: i.senderKey, name: i.senderName, size: 34)),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // What to do, in bold.
                        Text(i.ask, maxLines: 2, overflow: TextOverflow.ellipsis, style: rowTitle(context, strong: true)),
                        const SizedBox(height: 2),
                        // Who, by when, and why, sharing a line when they fit.
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(i.senderName, key: ValueKey('needs-who-${i.id}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
                            if (i.reading?.due != null) ...[
                              Text(' · ', style: small),
                              Text(
                                'by ${dueLabel(i.reading!.due!)}',
                                key: ValueKey('needs-by-${i.id}'),
                                style: small.copyWith(color: i.reading!.due!.isBefore(DateTime.now()) ? scheme.error : const Color(0xFFFFB74D), fontWeight: FontWeight.w700),
                              ),
                            ],
                            if ((i.reading?.line ?? '').isNotEmpty && i.reading!.line != i.ask) ...[
                              Text(' · ', style: small),
                              Text(i.reading!.line, key: ValueKey('needs-why-${i.id}'), maxLines: 2, overflow: TextOverflow.ellipsis, style: small),
                            ],
                          ],
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Wrap(
                            spacing: 4,
                            runSpacing: 2,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              // An email written for the user to look over and
                              // send: it opens under the email, ready to change.
                              if ((i.reading?.draft ?? '').isNotEmpty)
                                FilledButton.tonalIcon(
                                  key: ValueKey('needs-draft-${i.id}'),
                                  style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                                  onPressed: () {
                                    ref.read(openMailProvider('focus').notifier).open(i.id);
                                    openMail(ref, i);
                                    ref.read(destinationProvider.notifier).select(Destination.focus, fromToday: true);
                                    ref.read(replyRequestProvider.notifier).open(ComposeRequest.reply(i.id, rowKey: i.rowKey, body: i.reading!.draft));
                                  },
                                  icon: const AppIcon(Icons.edit_note_rounded, size: 16),
                                  label: const Text('Review draft'),
                                ),
                              TextButton.icon(
                                key: ValueKey('needs-done-${i.id}'),
                                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                                onPressed: () => ref.read(databaseProvider).setMessagesDone([i.id], true),
                                icon: const AppIcon(Icons.check_rounded, size: 16),
                                label: const Text('Done'),
                              ),
                              TextButton.icon(
                                key: ValueKey('needs-later-${i.id}'),
                                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                                onPressed: () => putOffFocusMail(context, ref, i),
                                icon: const AppIcon(Icons.snooze_rounded, size: 16),
                                label: const Text('Later'),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (items.length > 8)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const ValueKey('needs-more'),
              onPressed: () => ref.read(destinationProvider.notifier).select(Destination.focus, fromToday: true),
              child: Text('${items.length - 8} more in Focus'),
            ),
          ),
      ],
    );
  }
}

class _WaitingOn extends ConsumerWidget {
  const _WaitingOn();

  static String _ago(DateTime sent, DateTime now) {
    final days = DateTime(now.year, now.month, now.day).difference(DateTime(sent.year, sent.month, sent.day)).inDays;
    return days <= 1 ? 'yesterday' : '$days days ago';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(waitingOnProvider).value ?? const <WaitingItem>[];
    // Sent emails whose words are not here yet cannot be judged. Said under
    // the lines when there are any; an empty card is not drawn.
    final unread = ref.watch(sentNotReadYetProvider).value ?? 0;
    final reading = 'Still reading $unread of the emails you sent, to see who has not answered.';
    final now = DateTime.now();
    final gmail = PhoneLook.of(context) != null;
    return _Section(
      id: 'waiting-on',
      icon: Icons.hourglass_top_rounded,
      title: 'Waiting on',
      count: items.length,
      children: [
        for (final w in items)
          if (gmail)
            Listener(
              onPointerDown: (e) => lastPressAt = e.position,
              child: PhoneMailRow(
                tapKey: ValueKey('waiting-${w.message.id}'),
                onLongPress: () => showItemMenu(context, lastPressAt, _waitingMenu(context, ref, w)),
                onTap: () {
                  ref.read(expandedMessagesProvider.notifier).expand(w.message.id);
                  final thread = w.message.threadKey;
                  if (thread == null || thread.isEmpty) {
                    openRow(ref.read, w.rowKey, fromToday: true);
                  } else {
                    ref.read(openThreadProvider.notifier).open(thread);
                  }
                },
                leading: TonalAvatar(identityKey: w.rowKey.substring(2), name: w.name, size: 40),
                name: w.name,
                nameSpan: TextSpan(children: [TextSpan(text: w.name, style: const TextStyle(fontWeight: FontWeight.w700)), const TextSpan(text: ' has not answered')]),
                snippet: '${w.asked.isNotEmpty ? 'You asked for: ${w.asked}' : (w.message.subject.isEmpty ? '(no subject)' : w.message.subject)} · you wrote ${_ago(w.sentAt, now)}',
                snippetLines: 2,
                below: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    children: [
                      FilledButton.tonalIcon(
                        key: ValueKey('waiting-follow-up-${w.message.id}'),
                        style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                        onPressed: () async {
                          await openRow(ref.read, w.rowKey);
                          ref.read(replyRequestProvider.notifier).open(ComposeRequest.reply(w.message.id, rowKey: w.rowKey));
                        },
                        icon: const AppIcon(Icons.reply_rounded, size: 18),
                        label: const Text('Follow up'),
                      ),
                      const Spacer(),
                      LineTap(key: ValueKey('waiting-done-${w.message.id}'), icon: Icons.check_circle_outline_rounded, tooltip: 'Done', onTap: () => ref.read(databaseProvider).setMessagesDone([w.message.id], true)),
                    ],
                  ),
                ),
              ),
            )
          else
          InkWell(
            key: ValueKey('waiting-${w.message.id}'),
            onTapDown: (d) => lastPressAt = d.globalPosition,
            onSecondaryTapUp: (d) => showItemMenu(context, d.globalPosition, _waitingMenu(context, ref, w)),
            onLongPress: () => showItemMenu(context, lastPressAt, _waitingMenu(context, ref, w)),
            onTap: () {
              ref.read(expandedMessagesProvider.notifier).expand(w.message.id);
              final thread = w.message.threadKey;
              if (thread == null || thread.isEmpty) {
                openRow(ref.read, w.rowKey, fromToday: true);
              } else {
                ref.read(openThreadProvider.notifier).open(thread);
              }
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Row(
                children: [
                  TonalAvatar(identityKey: w.rowKey.substring(2), name: w.name, size: 34),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: w.name,
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              ),
                              const TextSpan(text: ' has not answered'),
                            ],
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: rowTitle(context),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${w.asked.isNotEmpty ? 'You asked for: ${w.asked}' : (w.message.subject.isEmpty ? '(no subject)' : w.message.subject)} · you wrote ${_ago(w.sentAt, now)}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: rowSmall(context),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    key: ValueKey('waiting-follow-up-${w.message.id}'),
                    onPressed: () async {
                      await openRow(ref.read, w.rowKey);
                      ref.read(replyRequestProvider.notifier).open(ComposeRequest.reply(w.message.id, rowKey: w.rowKey));
                    },
                    child: const Text('Follow up'),
                  ),
                  IconButton(
                    key: ValueKey('waiting-done-${w.message.id}'),
                    tooltip: 'Done',
                    visualDensity: VisualDensity.compact,
                    icon: const AppIcon(Icons.check_rounded, size: 20),
                    onPressed: () => ref.read(databaseProvider).setMessagesDone([w.message.id], true),
                  ),
                ],
              ),
            ),
          ),
        if (items.isNotEmpty && unread > 0)
          Padding(
            key: const ValueKey('waiting-reading'),
            padding: gmail ? const EdgeInsets.all(16) : const EdgeInsets.symmetric(vertical: 8),
            child: Text(reading, style: lineSmall(context)),
          ),
      ],
    );
  }
}

class _Schedule extends ConsumerWidget {
  const _Schedule();

  static String _time(DateTime t) => clockTime(t);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final connected = (ref.watch(googleCalendarsProvider).value ?? const []).isNotEmpty;
    // The clock is watched, so an event leaves the card when it ends, with
    // nothing else on the page having to change.
    ref.watch(focusClockProvider);
    final now = DateTime.now();
    final all = ref.watch(todayEventsProvider).value ?? const <PlannerEvent>[];
    final events = scheduleNow(all, now);
    // Whether something was on today and is over now.
    final over = events.isEmpty && all.any((e) => e.startAt != null && !e.allDay);
    // Schedule always shows, also with nothing on it: then it is one quiet
    // line, not a card.
    final gmail = PhoneLook.of(context) != null;
    if (connected && events.isEmpty && gmail) {
      return KeyedSubtree(key: const ValueKey('today-schedule'), child: PhoneBand(over ? 'Nothing more on your calendar today.' : 'Nothing on your calendar today.', textKey: const ValueKey('today-schedule-empty')));
    }
    if (connected && events.isEmpty) {
      return Padding(
        key: const ValueKey('today-schedule'),
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
        child: Row(
          children: [
            AppIcon(Icons.calendar_today_rounded, size: 15, color: scheme.onSurfaceVariant),
            const SizedBox(width: 9),
            Expanded(child: Text(over ? 'Nothing more on your calendar today.' : 'Nothing on your calendar today.', key: const ValueKey('today-schedule-empty'), style: rowSmall(context))),
          ],
        ),
      );
    }
    return _Section(
      id: 'schedule',
      icon: Icons.calendar_today_rounded,
      title: 'Schedule',
      count: events.length,
      alwaysShown: true,
      children: [
        if (!connected)
          Padding(
            padding: gmail ? const EdgeInsets.fromLTRB(16, 8, 8, 8) : const EdgeInsets.fromLTRB(2, 2, 0, 6),
            child: Row(
              children: [
                Expanded(
                  child: Text('Connect your Google Calendar to see your day here. It is only read, never changed.', style: lineSmall(context)),
                ),
                TextButton(
                  key: const ValueKey('today-connect-calendar'),
                  onPressed: () {
                    ref.read(settingsSectionProvider.notifier).select(SettingsSection.calendar);
                    ref.read(destinationProvider.notifier).select(Destination.settings);
                  },
                  child: const Text('Open Settings'),
                ),
              ],
            ),
          ),
        for (final e in events)
          ItemMenu(
            key: ValueKey('today-event-${e.id}'),
            choices: () => [
              MenuChoice('dismiss', kDismiss, Icons.close_rounded, () {
                final db = ref.read(databaseProvider);
                db.setEventDismissed(e.id, true);
                sayDone(context, 'Taken off Schedule. Your calendar is not changed.', undo: () => db.setEventDismissed(e.id, false));
              }),
            ],
            child: gmail
                ? PhoneItem(
                    tapKey: ValueKey('today-event-open-${e.id}'),
                    onTap: calendarEventLink(e.uid, e.calendarId) == null ? null : () => openCalendarEvent(ref, e),
                    leading: e.color == null
                        ? const PhoneCircleIcon(Icons.event_rounded, tone: PhoneTone.blue)
                        : Container(
                            width: 36,
                            height: 36,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(color: Color(e.color!).withValues(alpha: 0.28), shape: BoxShape.circle),
                            child: AppIcon(Icons.event_rounded, size: 20, color: scheme.brightness == Brightness.dark ? Color.alphaBlend(Colors.white.withValues(alpha: 0.55), Color(e.color!)) : Color.alphaBlend(Colors.black.withValues(alpha: 0.35), Color(e.color!))),
                          ),
                    title: e.title,
                    titleLines: 2,
                    subtitle: (e.location ?? '').isEmpty ? null : e.location,
                    trailing: Text(e.allDay ? 'All day' : _time(e.startAt!), style: lineBig(context).copyWith(fontFeatures: tabularFigures)),
                  )
                : InkWell(
              key: ValueKey('today-event-open-${e.id}'),
              borderRadius: BorderRadius.circular(AppShapes.xs),
              onTap: calendarEventLink(e.uid, e.calendarId) == null ? null : () => openCalendarEvent(ref, e),
              child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: [
                  Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(color: e.color != null ? Color(e.color!) : scheme.primary, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(e.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: rowTitle(context)),
                        if ((e.location ?? '').isNotEmpty) Text(e.location!, maxLines: 1, overflow: TextOverflow.ellipsis, style: rowSmall(context)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  // The time on the right, where the eye looks for it.
                  Text(
                    e.allDay ? 'All day' : _time(e.startAt!),
                    style: rowTitle(context).copyWith(fontFeatures: tabularFigures),
                  ),
                ],
              ),
            ),
            ),
          ),
      ],
    );
  }
}

/// The menu of a line under Needs you.
List<MenuChoice> _needsMenu(BuildContext context, WidgetRef ref, MailItem i) {
  final db = ref.read(databaseProvider);
  return [
    MenuChoice('dismiss', kDismiss, Icons.close_rounded, () => _dismiss(context, db, i.id, 'Needs you')),
    MenuChoice('later', kLater, Icons.snooze_rounded, () => putOffFocusMail(context, ref, i)),
    MenuChoice('reject', kReject, Icons.block_rounded, () {
      db.setFocusFix(i.id, false);
      sayDone(context, 'Taken off Needs you. The assistant is told that mail like this does not need you.', undo: () => db.setFocusFix(i.id, null));
    }),
  ];
}

/// The menu of a line under Good to know.
List<MenuChoice> _knowMenu(BuildContext context, WidgetRef ref, MailItem i) {
  final db = ref.read(databaseProvider);
  return [
    MenuChoice('dismiss', kDismiss, Icons.close_rounded, () => _dismiss(context, db, i.id, 'Good to know')),
    MenuChoice('later', kLater, Icons.snooze_rounded, () => putOffFocusMail(context, ref, i, place: 'Good to know')),
    // An email from a person always belongs here; there is nothing to teach.
    if (!i.person) MenuChoice('reject', kReject, Icons.block_rounded, () {
      db.setWorthKnowing(i.id, false);
      sayDone(context, 'Taken off Good to know. The assistant is shown it, to learn what kind of thing does not belong here.', undo: () => db.setWorthKnowing(i.id, true));
    }),
  ];
}

/// The menu of a line under Waiting on.
List<MenuChoice> _waitingMenu(BuildContext context, WidgetRef ref, WaitingItem w) {
  final db = ref.read(databaseProvider);
  return [
    MenuChoice('dismiss', kDismiss, Icons.close_rounded, () => _dismiss(context, db, w.message.id, 'Waiting on')),
    MenuChoice('reject', kReject, Icons.block_rounded, () {
      db.setWaitingOn(w.message.id, false);
      sayDone(context, 'Taken off Waiting on. The assistant is told you are not waiting on mail like this.', undo: () => db.setWaitingOn(w.message.id, true));
    }),
  ];
}

/// The menu of an email under Later.
List<MenuChoice> _laterMailMenu(BuildContext context, WidgetRef ref, MailItem i) {
  final db = ref.read(databaseProvider);
  final know = !i.needsYou && i.goodToKnow;
  return [
    MenuChoice('back', 'Bring back now', Icons.undo_rounded, () => db.setLaterUntil(i.id, null)),
    MenuChoice('later', kLater, Icons.snooze_rounded, () => putOffFocusMail(context, ref, i, place: know ? 'Good to know' : 'Focus')),
    MenuChoice('dismiss', kDismiss, Icons.close_rounded, () => _dismiss(context, db, i.id, 'Later')),
  ];
}

/// Dismiss: off the card, not marked done (the check mark on the item does
/// that), and nothing is taught.
void _dismiss(BuildContext context, AppDatabase db, int messageId, String card) {
  db.setDismissed(messageId, true);
  sayDone(context, 'Taken off $card. It is not marked done.', undo: () => db.setDismissed(messageId, false));
}

/// "Good to know": what came that matters though nothing is asked. An
/// answer you were waiting for, a delivery that arrived, a notice about
/// your own accounts.
class _GoodToKnow extends ConsumerWidget {
  const _GoodToKnow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = _goodToKnowItems(ref);
    final gmail = PhoneLook.of(context) != null;
    return _Section(
      id: 'good-to-know',
      icon: Icons.lightbulb_outline_rounded,
      title: 'Good to know',
      count: items.length,
      children: [
        for (final i in ref.watch(knowAllProvider) ? items : items.take(10))
          if (gmail)
            Listener(
              onPointerDown: (e) => lastPressAt = e.position,
              child: PhoneItem(
                tapKey: ValueKey('know-${i.id}'),
                onLongPress: () => showItemMenu(context, lastPressAt, _knowMenu(context, ref, i)),
                onTap: () {
                  openMail(ref, i);
                  if (i.person) {
                    unawaited(openRow(ref.read, i.rowKey, fromToday: true));
                  } else {
                    ref.read(openMailProvider('feed').notifier).open(i.id);
                    ref.read(destinationProvider.notifier).select(Destination.feed, fromToday: true);
                  }
                },
                leading: const PhoneCircleIcon(Icons.lightbulb_outline_rounded, tone: PhoneTone.yellow),
                title: i.line,
                titleSpan: WidgetSpan(alignment: PlaceholderAlignment.baseline, baseline: TextBaseline.alphabetic, child: Text(i.line, key: ValueKey('know-line-${i.id}'), textScaler: TextScaler.noScaling, maxLines: 3, overflow: TextOverflow.ellipsis, style: lineTitle(context))),
                titleLines: 3,
                subtitle: [i.senderName, if ((i.reading?.thing ?? '').isNotEmpty) i.reading!.thing, relativeTime(i.at)].join(' · '),
                trailing: LineTap(key: ValueKey('know-done-${i.id}'), icon: Icons.check_rounded, tooltip: 'Done', onTap: () => ref.read(databaseProvider).setMessagesDone([i.id], true)),
              ),
            )
          else
          InkWell(
            key: ValueKey('know-${i.id}'),
            onTapDown: (d) => lastPressAt = d.globalPosition,
            onSecondaryTapUp: (d) => showItemMenu(context, d.globalPosition, _knowMenu(context, ref, i)),
            onLongPress: () => showItemMenu(context, lastPressAt, _knowMenu(context, ref, i)),
            onTap: () {
              openMail(ref, i);
              if (i.person) {
                unawaited(openRow(ref.read, i.rowKey, fromToday: true));
              } else {
                ref.read(openMailProvider('feed').notifier).open(i.id);
                ref.read(destinationProvider.notifier).select(Destination.feed, fromToday: true);
              }
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(i.line, key: ValueKey('know-line-${i.id}'), maxLines: 3, overflow: TextOverflow.ellipsis, style: rowTitle(context)),
                        const SizedBox(height: 2),
                        Text(
                          [i.senderName, if ((i.reading?.thing ?? '').isNotEmpty) i.reading!.thing, relativeTime(i.at)].join(' · '),
                          key: ValueKey('know-from-${i.id}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: rowSmall(context),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: ValueKey('know-done-${i.id}'),
                    tooltip: 'Done',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => ref.read(databaseProvider).setMessagesDone([i.id], true),
                    icon: const AppIcon(Icons.check_rounded, size: 20),
                  ),
                ],
              ),
            ),
          ),
        if (items.length > 10)
          InkWell(
            key: const ValueKey('know-more'),
            onTap: () => ref.read(knowAllProvider.notifier).set(!ref.read(knowAllProvider)),
            child: Padding(padding: gmail ? const EdgeInsets.all(16) : const EdgeInsets.symmetric(vertical: 8), child: Text(ref.watch(knowAllProvider) ? 'Show fewer' : 'Show ${items.length - 10} more', style: lineSmall(context))),
          ),
      ],
    );
  }
}

/// Travel: flights and trains only, one line for each leg. With the
/// assistant on, the legs it read out of the mail; with it off, what the
/// fixed rules find. The whole card turns yellow for a delay and red for a
/// cancellation.
class _Travel extends ConsumerWidget {
  const _Travel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!(ref.watch(readingsShownProvider).value ?? false)) return const _Fyi(FyiCard.travel);
    ref.watch(tripClockProvider);
    final legs = travelNow(ref.watch(helperCardsProvider).value ?? const [], DateTime.now());
    final alarm = legs.any((l) => l.cancelled) ? const Color(0xFFEF5350) : (legs.any((l) => l.delayed) ? const Color(0xFFFFCA28) : null);
    return _Section(
      id: 'travel',
      icon: Icons.flight_takeoff_rounded,
      title: 'Travel',
      count: legs.length,
      alarm: alarm,
      boxed: false,
      children: [if (legs.isNotEmpty) TravelLegs(legs: legs)],
    );
  }
}

/// Bookings: a hotel stay, a rental car, a car with a driver, a restaurant
/// table, an appointment, a ticket. With the assistant off, what the fixed
/// rules find.
class _Bookings extends ConsumerWidget {
  const _Bookings();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!(ref.watch(readingsShownProvider).value ?? false)) return const _Fyi(FyiCard.bookings);
    ref.watch(tripClockProvider);
    final items = bookingsNow(ref.watch(helperCardsProvider).value ?? const [], DateTime.now());
    return _Section(
      id: 'bookings',
      icon: Icons.event_available_rounded,
      title: 'Bookings',
      count: items.length,
      boxed: false,
      children: [if (items.isNotEmpty) BookingLines(items: items)],
    );
  }
}

/// One of the cards the fixed rules fill: OTP, Travel, Bookings, Deliveries,
/// Payments, FYI. Like every card but Schedule, it is not drawn when it has
/// nothing in it.
class _Fyi extends ConsumerWidget {
  const _Fyi(this.card);
  final FyiCard card;

  static IconData _look(FyiCard c) => switch (c) {
        FyiCard.otp => Icons.password_rounded,
        FyiCard.travel => Icons.flight_takeoff_rounded,
        FyiCard.bookings => Icons.event_available_rounded,
        FyiCard.deliveries => Icons.local_shipping_outlined,
        FyiCard.payments => Icons.receipt_long_outlined,
        FyiCard.fyi => Icons.info_outline_rounded,
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final due = timelyDue(ref.watch(timelyItemsProvider).value ?? const [], DateTime.now(), card: card);
    return _Section(
      id: card.id,
      icon: _look(card),
      title: card.title,
      count: due.length,
      boxed: false,
      children: [if (due.isNotEmpty) TimelyStrip(embedded: true, card: card)],
    );
  }
}

class _Later extends ConsumerWidget {
  const _Later();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = ref.watch(laterRowsProvider).value ?? const <LaterRow>[];
    final reminders = ref.watch(openRemindersProvider).value ?? const <Reminder>[];
    final mail = ref.watch(focusLaterProvider).value ?? const <MailItem>[];
    if (PhoneLook.of(context) != null) {
      final db = ref.read(databaseProvider);
      return _Section(
        id: 'later',
        icon: Icons.snooze_rounded,
        title: 'Later',
        count: rows.length + reminders.length + mail.length,
        children: [
          for (final i in mail)
            Listener(
              onPointerDown: (e) => lastPressAt = e.position,
              child: PhoneItem(
                tapKey: ValueKey('later-mail-${i.id}'),
                onLongPress: () => showItemMenu(context, lastPressAt, _laterMailMenu(context, ref, i)),
                onTap: () {
                  ref.read(openMailProvider('focus').notifier).open(i.id);
                  openMail(ref, i);
                  ref.read(destinationProvider.notifier).select(Destination.focus, fromToday: true);
                },
                leading: const PhoneCircleIcon(Icons.schedule_rounded),
                title: i.ask,
                titleLines: 2,
                subtitle: '${i.senderName} · back ${describeSnooze(i.laterUntil!)}',
                trailing: LineTap(key: ValueKey('later-mail-back-${i.id}'), icon: Icons.undo_rounded, tooltip: 'Bring back now', onTap: () => db.setLaterUntil(i.id, null)),
              ),
            ),
          for (final r in rows)
            Listener(
              onPointerDown: (e) => lastPressAt = e.position,
              child: PhoneItem(
                tapKey: ValueKey('later-row-${r.rowKey}'),
                onLongPress: () => showItemMenu(context, lastPressAt, [MenuChoice('back', 'Bring back now', Icons.undo_rounded, () => db.snoozeRow(r.rowKey, null))]),
                onTap: () => openRow(ref.read, r.rowKey, fromToday: true),
                leading: const PhoneCircleIcon(Icons.schedule_rounded),
                title: r.name,
                subtitle: 'Back ${describeSnooze(r.until)}',
                trailing: LineTap(key: ValueKey('later-back-${r.rowKey}'), icon: Icons.undo_rounded, tooltip: 'Bring back now', onTap: () => db.snoozeRow(r.rowKey, null)),
              ),
            ),
          for (final r in reminders)
            PhoneItem(
              tapKey: ValueKey('later-reminder-${r.id}'),
              onTap: r.rowKey == null ? null : () => openRow(ref.read, r.rowKey, fromToday: true),
              leading: const PhoneCircleIcon(Icons.notifications_none_rounded),
              title: r.title,
              titleLines: 2,
              subtitle: 'Reminder ${describeSnooze(r.dueAt)}',
              trailing: LineTap(key: ValueKey('later-reminder-done-${r.id}'), icon: Icons.check_rounded, tooltip: 'Done', onTap: () => db.setReminderDone(r.id, true)),
            ),
        ],
      );
    }
    return _Section(
      id: 'later',
      icon: Icons.snooze_rounded,
      title: 'Later',
      count: rows.length + reminders.length + mail.length,
      children: [
        for (final i in mail)
          InkWell(
            key: ValueKey('later-mail-${i.id}'),
            onTapDown: (d) => lastPressAt = d.globalPosition,
            onSecondaryTapUp: (d) => showItemMenu(context, d.globalPosition, _laterMailMenu(context, ref, i)),
            onLongPress: () => showItemMenu(context, lastPressAt, _laterMailMenu(context, ref, i)),
            onTap: () {
              ref.read(openMailProvider('focus').notifier).open(i.id);
              openMail(ref, i);
              ref.read(destinationProvider.notifier).select(Destination.focus, fromToday: true);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(i.ask, maxLines: 2, overflow: TextOverflow.ellipsis, style: rowTitle(context)),
                        Text('${i.senderName} · back ${describeSnooze(i.laterUntil!)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: rowSmall(context)),
                      ],
                    ),
                  ),
                  TextButton(key: ValueKey('later-mail-back-${i.id}'), onPressed: () => ref.read(databaseProvider).setLaterUntil(i.id, null), child: const Text('Bring back now')),
                ],
              ),
            ),
          ),
        for (final r in rows)
          InkWell(
            key: ValueKey('later-row-${r.rowKey}'),
            onTapDown: (d) => lastPressAt = d.globalPosition,
            onSecondaryTapUp: (d) => showItemMenu(context, d.globalPosition, [MenuChoice('back', 'Bring back now', Icons.undo_rounded, () => ref.read(databaseProvider).snoozeRow(r.rowKey, null))]),
            onLongPress: () => showItemMenu(context, lastPressAt, [MenuChoice('back', 'Bring back now', Icons.undo_rounded, () => ref.read(databaseProvider).snoozeRow(r.rowKey, null))]),
            onTap: () => openRow(ref.read, r.rowKey, fromToday: true),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(r.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: rowTitle(context)),
                        Text('Back ${describeSnooze(r.until)}', style: rowSmall(context)),
                      ],
                    ),
                  ),
                  TextButton(key: ValueKey('later-back-${r.rowKey}'), onPressed: () => ref.read(databaseProvider).snoozeRow(r.rowKey, null), child: const Text('Bring back now')),
                ],
              ),
            ),
          ),
        for (final r in reminders)
          InkWell(
            key: ValueKey('later-reminder-${r.id}'),
            onTap: r.rowKey == null ? null : () => openRow(ref.read, r.rowKey, fromToday: true),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(r.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: rowTitle(context)),
                        Text('Reminder ${describeSnooze(r.dueAt)}', style: rowSmall(context)),
                      ],
                    ),
                  ),
                  IconButton(
                    key: ValueKey('later-reminder-done-${r.id}'),
                    tooltip: 'Done',
                    visualDensity: VisualDensity.compact,
                    icon: const AppIcon(Icons.check_rounded, size: 20),
                    onPressed: () => ref.read(databaseProvider).setReminderDone(r.id, true),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// What was marked done today, as its own card (the phone shows it on a
/// page of its own, under More).
class DoneTodayList extends StatelessWidget {
  const DoneTodayList({super.key});

  @override
  Widget build(BuildContext context) => const _Done(ownPage: true);
}

class _Done extends ConsumerWidget {
  const _Done({this.ownPage = false});

  /// On the phone's Done page the card is the whole page, so it is drawn
  /// (and says so) with nothing in it. On Today an empty one is not drawn.
  final bool ownPage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final items = ref.watch(doneTodayProvider).value ?? const <DoneItem>[];
    return _Section(
      id: 'done',
      icon: Icons.check_circle_outline_rounded,
      title: 'Done',
      count: items.length,
      alwaysShown: ownPage,
      empty: 'Nothing marked done yet today.',
      children: [
        for (final d in items)
          if (PhoneLook.of(context) != null)
            PhoneItem(
              tapKey: ValueKey('done-${d.threadKey ?? d.title}'),
              onTap: (d.threadKey ?? '').isEmpty ? null : () => ref.read(openThreadProvider.notifier).open(d.threadKey!),
              leading: const PhoneCircleIcon(Icons.check_rounded, tone: PhoneTone.green),
              title: d.title,
              titleStyle: TextStyle(color: scheme.onSurfaceVariant, decoration: TextDecoration.lineThrough),
              subtitle: d.who.isEmpty ? null : d.who,
            )
          else
          InkWell(
            key: ValueKey('done-${d.threadKey ?? d.title}'),
            onTap: (d.threadKey ?? '').isEmpty ? null : () => ref.read(openThreadProvider.notifier).open(d.threadKey!),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Row(
                children: [
                  AppIcon(Icons.check_rounded, size: 16, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      d.who.isEmpty ? d.title : '${d.title} · ${d.who}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: rowTitle(context).copyWith(fontWeight: FontWeight.w400, color: scheme.onSurfaceVariant, decoration: TextDecoration.lineThrough),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
