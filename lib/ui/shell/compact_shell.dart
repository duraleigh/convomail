import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/account_scope.dart';
import '../../app/compose_state.dart';
import '../../app/conversation_state.dart';
import '../../app/destinations.dart';
import '../../app/layout.dart';
import '../../app/mail_state.dart';
import '../../app/people_state.dart';
import '../../app/person_list.dart';
import '../../app/search_state.dart';
import '../../app/settings_navigation.dart';
import '../../app/shortcuts.dart';
import '../../helper/device_join.dart';
import '../../store/database.dart';
import '../../store/people_queries.dart';
import '../../sync/send_later.dart';
import '../phone/phone_parts.dart';
import '../screens/scheduled_page.dart';
import '../screens/today_screen.dart' show DoneTodayList, pageMovingProvider;
import '../theme/phone_theme.dart';
import '../widgets/app_icon.dart';
import '../widgets/tonal_avatar.dart';

/// What the phone layout is showing: one of the app's screens, or the Done
/// page (opened from the side menu).
enum CompactPage { main, done, scheduled }

final compactPageProvider = NotifierProvider<CompactPageNotifier, CompactPage>(CompactPageNotifier.new);

class CompactPageNotifier extends Notifier<CompactPage> {
  @override
  CompactPage build() => CompactPage.main;
  void show(CompactPage p) => state = p;
}

/// On a phone, Settings shows its list first; this is whether one of its
/// pages is open.
final settingsDetailOpenProvider = NotifierProvider<SettingsDetailOpen, bool>(SettingsDetailOpen.new);

class SettingsDetailOpen extends Notifier<bool> {
  @override
  bool build() => false;
  void set(bool open) => state = open;
}

/// The places the side menu lists, in order.
enum PhonePlace { today, focus, chats, feed, sent, scheduled, done, attachments, noise, settings }

/// Where the phone is, as the side menu names it.
final phonePlaceProvider = Provider<PhonePlace>((ref) {
  if (ref.watch(compactPageProvider) == CompactPage.done) return PhonePlace.done;
  if (ref.watch(compactPageProvider) == CompactPage.scheduled) return PhonePlace.scheduled;
  return switch (ref.watch(destinationProvider)) {
    Destination.today => PhonePlace.today,
    Destination.focus => PhonePlace.focus,
    Destination.chats => ref.watch(peopleFilterProvider) == PeopleFilter.sent ? PhonePlace.sent : PhonePlace.chats,
    Destination.feed => PhonePlace.feed,
    Destination.noise => PhonePlace.noise,
    Destination.attachments => PhonePlace.attachments,
    Destination.settings => PhonePlace.settings,
  };
});

/// Goes to a place from the side menu or the bottom bar.
void goToPlace(WidgetRef ref, PhonePlace place) {
  // Any place picked from the menu shows its usual list, not a person's.
  ref.read(personListProvider.notifier).close();
  final page = ref.read(compactPageProvider.notifier);
  final dest = ref.read(destinationProvider.notifier);
  page.show(switch (place) {
    PhonePlace.done => CompactPage.done,
    PhonePlace.scheduled => CompactPage.scheduled,
    _ => CompactPage.main,
  });
  switch (place) {
    case PhonePlace.today:
      dest.select(Destination.today);
    case PhonePlace.focus:
      dest.select(Destination.focus);
    case PhonePlace.chats:
      dest.select(Destination.chats);
      // Chats is the whole list again, not the "Sent" view of it.
      if (ref.read(peopleFilterProvider) == PeopleFilter.sent) ref.read(peopleFilterProvider.notifier).select(PeopleFilter.all);
    case PhonePlace.feed:
      dest.select(Destination.feed);
    case PhonePlace.sent:
      dest.select(Destination.chats);
      ref.read(peopleFilterProvider.notifier).select(PeopleFilter.sent);
    case PhonePlace.done:
    case PhonePlace.scheduled:
      break;
    case PhonePlace.attachments:
      dest.select(Destination.attachments);
    case PhonePlace.noise:
      dest.select(Destination.noise);
    case PhonePlace.settings:
      ref.read(settingsDetailOpenProvider.notifier).set(false);
      dest.select(Destination.settings);
  }
}

/// The phone layout, in the frame of Gmail for Android: a round search bar
/// across the top with the menu at its left and the account at its right, a
/// bottom bar of four pictures (Précis, Focus, Chats, Feed), one "Compose"
/// button, and a side menu that lists every part of the app. Opening an
/// email, a conversation or a settings page fills the screen; Back returns
/// to the list.
class CompactShell extends ConsumerWidget {
  const CompactShell({super.key, required this.content, required this.searchBar});

  /// The screen for a destination (the same screens the PC shows).
  final Widget Function(Destination d) content;

  /// Unused on the phone (its search bar is part of the frame); kept so the
  /// PC's shell can hand over the same things.
  final Widget searchBar;

  static const tabs = [Destination.today, Destination.focus, Destination.chats, Destination.feed];
  static const _tabPlaces = [PhonePlace.today, PhonePlace.focus, PhonePlace.chats, PhonePlace.feed];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final look = PhoneLook.of(context);
    final destination = ref.watch(destinationProvider);
    final page = ref.watch(compactPageProvider);
    final place = ref.watch(phonePlaceProvider);

    // Something is open and filling the screen: the bar and the compose
    // button step aside, and Back belongs to what is open.
    // The screen itself says when it is showing something full screen, so
    // the bar is hidden exactly when a Back arrow is on screen, never otherwise.
    final detail = page == CompactPage.main && (destination == Destination.today ? ref.watch(openThreadProvider) != null : ref.watch(compactDetailProvider));
    // Settings is a page of its own, as Gmail's is: no search bar, no bottom bar.
    final settings = page == CompactPage.main && destination == Destination.settings;
    final full = detail || settings;
    final searching = page == CompactPage.main && destination == Destination.chats && ref.watch(searchBarShownProvider);
    final focusCount = ref.watch(focusMailProvider).value?.length ?? 0;
    final feedNew = ref.watch(feedsHasNewProvider) && destination != Destination.feed;
    final chatsUnread = ref.watch(chatsUnreadProvider) > 0;
    final notice = ref.watch(joinNoticeProvider);
    // On the Précis page the write button steps out of the way while the
    // page is moved.
    final onPrecis = place == PhonePlace.today;
    final moving = onPrecis && ref.watch(pageMovingProvider);
    final picking = ref.watch(multiSelectProvider).isNotEmpty;

    void write() {
      ref.read(compactPageProvider.notifier).show(CompactPage.main);
      ref.read(destinationProvider.notifier).select(Destination.chats);
      ref.read(composeProvider.notifier).open();
    }

    final dark = scheme.brightness == Brightness.dark;
    final showCompose = !full && !searching && !picking && (_tabPlaces.contains(place) || place == PhonePlace.sent);
    final compose = FloatingActionButton.extended(
      key: const ValueKey('compact-compose'),
      heroTag: 'compose-fab',
      tooltip: 'New message',
      onPressed: write,
      icon: const AppIcon(Icons.edit_rounded, fill: 1),
      label: const Text('Compose'),
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      // The page runs under the phone's own bars, which stay see-through.
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
        statusBarBrightness: dark ? Brightness.dark : Brightness.light,
        systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
        systemNavigationBarContrastEnforced: false,
      ),
      child: PopScope(
        // Back always goes somewhere: from any other page to the Précis
        // page; only from there does it leave Précis.
        canPop: !detail && !searching && place == PhonePlace.today,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop || detail) return;
          if (searching) {
            ref.read(searchOpenProvider.notifier).close();
          } else if (settings && ref.read(settingsDetailOpenProvider)) {
            ref.read(settingsDetailOpenProvider.notifier).set(false);
          } else {
            goToPlace(ref, PhonePlace.today);
          }
        },
        child: Scaffold(
          backgroundColor: look?.page ?? scheme.surface,
          drawerEdgeDragWidth: full ? 0 : null,
          drawer: full ? null : const PhoneMenu(),
          body: SafeArea(
            bottom: full,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Attachments brings its own search bar (it searches files).
                if (!full && !picking && !(page == CompactPage.main && destination == Destination.attachments)) searching ? const _SearchingRow() : const PhoneTopRow(),
                if (notice != null)
                  Material(
                    key: const ValueKey('join-notice'),
                    color: scheme.tertiaryContainer,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                      child: Text(notice, style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: scheme.onTertiaryContainer)),
                    ),
                  ),
                Expanded(
                  child: switch (page) {
                    CompactPage.main => KeyedSubtree(key: ValueKey(destination), child: content(destination)),
                    CompactPage.done => const DonePage(),
                    CompactPage.scheduled => const ScheduledPage(),
                  },
                ),
              ],
            ),
          ),
          floatingActionButton: !showCompose
              ? null
              : onPrecis
                  ? IgnorePointer(
                      ignoring: moving,
                      child: AnimatedScale(key: const ValueKey('compact-compose-tuck'), scale: moving ? 0 : 1, duration: const Duration(milliseconds: 180), curve: Curves.easeOut, child: compose),
                    )
                  : compose,
          bottomNavigationBar: full
              ? null
              : _BottomBar(
                  place: place,
                  focusCount: focusCount,
                  feedNew: feedNew,
                  chatsUnread: chatsUnread,
                  onGo: (p) {
                    if (searching) ref.read(searchOpenProvider.notifier).close();
                    goToPlace(ref, p);
                  },
                ),
        ),
      ),
    );
  }
}

/// The row across the top of every main page: the menu, the round search
/// bar, the account. [field] takes the search bar's place when a page has a
/// search of its own (Attachments).
class PhoneTopRow extends ConsumerWidget {
  const PhoneTopRow({super.key, this.field});
  final Widget? field;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final look = PhoneLook.of(context);
    return SizedBox(
      height: 72,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(5, 0, 16, 0),
        child: Row(
          children: [
            IconButton(key: const ValueKey('compact-menu'), tooltip: 'Menu', icon: const AppIcon(Icons.menu_rounded), onPressed: () => Scaffold.of(context).openDrawer()),
            const SizedBox(width: 2),
            Expanded(
              child: Material(
                color: look?.search ?? scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(28),
                clipBehavior: Clip.antiAlias,
                child: SizedBox(
                  height: 56,
                  child: field ??
                      InkWell(
                        key: const ValueKey('compact-search'),
                        onTap: () {
                          // Search lives with the people and their mail.
                          ref.read(compactPageProvider.notifier).show(CompactPage.main);
                          ref.read(destinationProvider.notifier).select(Destination.chats);
                          ref.read(searchOpenProvider.notifier).open();
                        },
                        child: Center(child: Text('Search in mail', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, color: scheme.onSurfaceVariant))),
                      ),
                ),
              ),
            ),
            const SizedBox(width: 14),
            const _AccountButton(),
          ],
        ),
      ),
    );
  }
}

/// The search bar while it is being typed in: back at the left, the words,
/// and an X to clear them.
class _SearchingRow extends ConsumerStatefulWidget {
  const _SearchingRow();

  @override
  ConsumerState<_SearchingRow> createState() => _SearchingRowState();
}

class _SearchingRowState extends ConsumerState<_SearchingRow> {
  late final TextEditingController _controller = TextEditingController(text: ref.read(peopleSearchProvider));

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ref.read(peopleSearchProvider).isEmpty) ref.read(searchFocusProvider).requestFocus();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final look = PhoneLook.of(context);
    ref.listen(peopleSearchProvider, (_, next) {
      if (_controller.text != next) _controller.text = next;
    });
    return SizedBox(
      height: 72,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(5, 0, 16, 0),
        child: Row(
          children: [
            IconButton(
              key: const ValueKey('top-search-close'),
              tooltip: 'Close search',
              icon: const AppIcon(Icons.arrow_back_rounded),
              onPressed: () {
                ref.read(searchFocusProvider).unfocus();
                ref.read(searchOpenProvider.notifier).close();
              },
            ),
            const SizedBox(width: 2),
            Expanded(
              child: Material(
                key: const ValueKey('top-search'),
                color: look?.search ?? scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(28),
                clipBehavior: Clip.antiAlias,
                child: SizedBox(
                  height: 56,
                  child: Row(
                    children: [
                      const SizedBox(width: 20),
                      Expanded(
                        child: TextField(
                          controller: _controller,
                          focusNode: ref.watch(searchFocusProvider),
                          textInputAction: TextInputAction.search,
                          style: TextStyle(fontSize: 16, color: scheme.onSurface),
                          decoration: InputDecoration(
                            isCollapsed: true,
                            filled: false,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            hintText: 'Search in mail',
                            hintStyle: TextStyle(fontSize: 16, color: scheme.onSurfaceVariant),
                          ),
                          onChanged: (v) => ref.read(peopleSearchProvider.notifier).set(v),
                        ),
                      ),
                      IconButton(
                        key: const ValueKey('top-search-clear'),
                        tooltip: 'Clear',
                        icon: const AppIcon(Icons.close_rounded),
                        onPressed: () {
                          _controller.clear();
                          ref.read(peopleSearchProvider.notifier).set('');
                          ref.read(searchFocusProvider).requestFocus();
                        },
                      ),
                      const SizedBox(width: 4),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The account at the right of the search bar. With more than one account
/// it opens the choice of which account's mail to show.
class _AccountButton extends ConsumerWidget {
  const _AccountButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final accounts = ref.watch(accountsProvider).value ?? const <Account>[];
    final scope = ref.watch(accountScopeProvider);
    final current = accounts.where((a) => a.id == scope).firstOrNull ?? accounts.firstOrNull;
    return Tooltip(
      message: scope == null ? 'All accounts' : current?.email ?? 'Account',
      child: InkResponse(
        key: const ValueKey('account-switcher'),
        radius: 24,
        onTap: () => showDialog<void>(
          context: context,
          builder: (context) => Consumer(
            builder: (context, ref, _) {
              final scope = ref.watch(accountScopeProvider);
              void pick(int? id) {
                ref.read(accountScopeProvider.notifier).select(id);
                ref.read(selectedRowProvider.notifier).select(null);
                Navigator.of(context).pop();
              }

              return SimpleDialog(
                title: const Text('Accounts'),
                contentPadding: const EdgeInsets.fromLTRB(0, 12, 0, 12),
                children: [
                  if (accounts.length > 1)
                    ListTile(
                      key: const ValueKey('account-all'),
                      leading: const PhoneCircleIcon(Icons.all_inbox_rounded),
                      title: const Text('All accounts'),
                      trailing: scope == null ? AppIcon(Icons.check_rounded, color: scheme.primary) : null,
                      onTap: () => pick(null),
                    ),
                  for (final a in accounts)
                    ListTile(
                      key: ValueKey('account-${a.id}'),
                      leading: TonalAvatar(identityKey: a.email, name: accountShortLabel(a), size: 36),
                      title: Text(a.email, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: a.enabled ? null : const Text('Paused'),
                      trailing: scope == a.id || (accounts.length == 1) ? AppIcon(Icons.check_rounded, color: scheme.primary) : null,
                      onTap: accounts.length == 1 ? null : () => pick(a.id),
                    ),
                  ListTile(
                    key: const ValueKey('account-manage'),
                    leading: const PhoneCircleIcon(Icons.settings_outlined),
                    title: const Text('Manage accounts'),
                    onTap: () {
                      Navigator.of(context).pop();
                      ref.read(settingsSectionProvider.notifier).select(SettingsSection.accounts);
                      goToPlace(ref, PhonePlace.settings);
                      ref.read(settingsDetailOpenProvider.notifier).set(true);
                    },
                  ),
                ],
              );
            },
          ),
        ),
        child: TonalAvatar(identityKey: current?.email ?? 'me', name: current == null ? 'You' : accountShortLabel(current), size: 34),
      ),
    );
  }
}

/// The bottom bar: four pictures and no words. The page you are on sits in
/// a pill; on a page from the side menu none does.
class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.place, required this.focusCount, required this.feedNew, required this.chatsUnread, required this.onGo});
  final PhonePlace place;
  final int focusCount;
  final bool feedNew;
  final bool chatsUnread;
  final void Function(PhonePlace) onGo;

  static const _red = Color(0xFFC3362B);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final look = PhoneLook.of(context);
    Widget tab(PhonePlace p, Destination d) {
      final on = p == place;
      Widget icon = AppIcon(on ? d.selectedIcon : d.icon, size: 24, fill: on ? 1 : 0, color: on ? scheme.onSecondaryContainer : scheme.onSurfaceVariant);
      icon = switch (p) {
        // A plain dot while any chat has unread mail from a person.
        PhonePlace.chats => Badge(key: const ValueKey('chats-badge'), isLabelVisible: chatsUnread, backgroundColor: _red, smallSize: 8, child: icon),
        // Focus carries the one number: how many emails need the user.
        PhonePlace.focus => Badge(key: const ValueKey('focus-badge'), isLabelVisible: focusCount > 0, label: Text('$focusCount', textScaler: TextScaler.noScaling), backgroundColor: _red, textColor: Colors.white, child: icon),
        PhonePlace.feed => Badge(key: const ValueKey('feeds-badge'), isLabelVisible: feedNew, backgroundColor: scheme.primary, smallSize: 8, child: icon),
        _ => icon,
      };
      return Expanded(
        child: Semantics(
          label: d.label,
          selected: on,
          button: true,
          child: InkResponse(
            key: ValueKey('bar-${d.name}'),
            onTap: () => onGo(p),
            radius: 40,
            child: SizedBox(
              height: 64,
              child: Center(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: 64,
                  height: 32,
                  decoration: BoxDecoration(color: on ? scheme.secondaryContainer : Colors.transparent, borderRadius: BorderRadius.circular(16)),
                  alignment: Alignment.center,
                  child: icon,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Material(
      key: const ValueKey('compact-bar'),
      color: look?.bar ?? scheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Row(
            children: [
              tab(PhonePlace.today, Destination.today),
              tab(PhonePlace.focus, Destination.focus),
              tab(PhonePlace.chats, Destination.chats),
              tab(PhonePlace.feed, Destination.feed),
            ],
          ),
        ),
      ),
    );
  }
}

/// The side menu, opened with the three lines at the top left: every part
/// of the app in one list. The page you are on sits in a pill; counts are
/// at the right.
class PhoneMenu extends ConsumerWidget {
  const PhoneMenu({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final look = PhoneLook.of(context);
    final place = ref.watch(phonePlaceProvider);
    final focus = ref.watch(focusMailProvider).value?.length ?? 0;
    final chats = ref.watch(chatsUnreadProvider);
    final feed = ref.watch(feedMailProvider).where((i) => i.unread).length;
    final noise = ref.watch(noiseMailProvider).where((i) => i.unread).length;
    final scheduled = ref.watch(scheduledEmailsProvider).value?.length ?? 0;

    Widget row(PhonePlace p, IconData icon, String label, [int count = 0]) {
      final on = p == place;
      final fg = on ? scheme.onSecondaryContainer : scheme.onSurface;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Material(
          color: on ? scheme.secondaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(24),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('menu-${p.name}'),
            onTap: () {
              Navigator.of(context).pop();
              if (ref.read(searchOpenProvider)) ref.read(searchOpenProvider.notifier).close();
              goToPlace(ref, p);
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  children: [
                    AppIcon(icon, size: 24, fill: on ? 1 : 0, color: on ? fg : scheme.onSurfaceVariant),
                    const SizedBox(width: 24),
                    Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: fg))),
                    if (count > 0) Text('$count', key: ValueKey('menu-count-${p.name}'), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: fg)),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final line = Divider(height: 13, thickness: 1, color: scheme.outlineVariant);
    return Drawer(
      key: const ValueKey('phone-menu'),
      width: 320,
      backgroundColor: look?.bar ?? scheme.surfaceContainer,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.horizontal(right: Radius.circular(16))),
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 14, 24, 16),
              child: Row(
                children: [
                  ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.asset('assets/logo.png', width: 32, height: 32, errorBuilder: (_, _, _) => const SizedBox(width: 32, height: 32))),
                  const SizedBox(width: 12),
                  Text('Précis', style: TextStyle(fontSize: 22, color: scheme.onSurface)),
                ],
              ),
            ),
            line,
            row(PhonePlace.today, Destination.today.icon, 'Précis'),
            row(PhonePlace.focus, Destination.focus.icon, 'Focus', focus),
            row(PhonePlace.chats, Destination.chats.icon, 'Chats', chats),
            row(PhonePlace.feed, Destination.feed.icon, 'Feed', feed),
            Padding(padding: const EdgeInsets.fromLTRB(24, 12, 24, 6), child: Text('More', style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant))),
            row(PhonePlace.sent, Icons.send_outlined, 'Sent'),
            row(PhonePlace.scheduled, Icons.schedule_send_outlined, 'Scheduled', scheduled),
            row(PhonePlace.done, Icons.task_alt_rounded, 'Done'),
            row(PhonePlace.attachments, Destination.attachments.icon, 'Attachments'),
            row(PhonePlace.noise, Destination.noise.icon, 'Noise', noise),
            line,
            row(PhonePlace.settings, Destination.settings.icon, 'Settings'),
          ],
        ),
      ),
    );
  }
}

class DonePage extends StatelessWidget {
  const DonePage({super.key});

  @override
  Widget build(BuildContext context) => ListView(
        key: const ValueKey('done-page'),
        padding: const EdgeInsets.only(bottom: 24),
        children: const [
          PhoneBand('Done · What you marked done today.'),
          DoneTodayList(),
        ],
      );
}

/// The settings pages a phone shows. The rest are about a PC (its
/// keyboard, being the default mail app) or need a mouse.
bool settingsSectionOnPhone(SettingsSection s) => s != SettingsSection.keyboard && s != SettingsSection.defaultApp;
