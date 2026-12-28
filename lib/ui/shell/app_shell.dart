import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/account_scope.dart';
import '../../app/compose_state.dart';
import '../../app/destinations.dart';
import '../../app/layout.dart';
import '../../app/mail_state.dart';
import '../../app/onboarding.dart';
import '../../app/people_state.dart';
import '../../app/settings.dart';
import '../../app/settings_navigation.dart';
import '../../app/shortcuts.dart';
import '../../platform/phone_alerts.dart';
import '../../platform/windows_integration.dart';
import '../../store/database.dart';
import '../../store/mail_queries.dart';
import '../../sync/notification_center.dart';
import '../../sync/pc_alerts.dart';
import '../../sync/schedule_service.dart';
import '../../sync/send_later.dart';
import '../../sync/waiting_sends.dart';
import '../screens/attachments_screen.dart';
import '../screens/chats_screen.dart';
import '../screens/feed_screen.dart';
import '../screens/focus_screen.dart';
import '../screens/noise_screen.dart';
import '../screens/settings_screen.dart';
import '../screens/today_screen.dart';
import '../theme/phone_theme.dart';
import '../theme/tokens.dart';
import '../widgets/app_icon.dart';
import '../widgets/tonal_avatar.dart';
import 'compact_shell.dart';
import 'pc_shell.dart';
import 'top_search_bar.dart';

/// The single-window desktop shell: navigation rail on the left, destination
/// content on the right (spec 5.3). Nothing opens a second OS window.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  static bool _autoComposed = false;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  StreamSubscription<void>? _badgeSub;

  @override
  void initState() {
    super.initState();
    final integration = ref.read(windowsIntegrationProvider);
    if (integration != null) {
      unawaited(integration.start());
      ref.read(notificationCenterProvider).start();
      ref.read(pcAlertsProvider).start();
      // Badge: recompute whenever summaries change.
      final db = ref.read(databaseProvider);
      _badgeSub = db.select(db.rowSummaries).watch().listen((_) => _updateBadge());
    }
  }

  Future<void> _updateBadge() async {
    final integration = ref.read(windowsIntegrationProvider);
    if (integration == null) return;
    final settings = ref.read(settingsProvider);
    // With the assistant on, the icon carries the one number that matters:
    // how many emails need you, the same number Focus shows. Without it,
    // unread mail, as before.
    final db = ref.read(databaseProvider);
    if (await db.readingsShown()) {
      final n = (await db.watchFocus().first).length;
      await integration.setUnread(n, showBadge: settings.showBadge, needsYou: true);
    } else {
      final n = await ref.read(notificationCenterProvider).badgeCount();
      await integration.setUnread(n, showBadge: settings.showBadge);
    }
  }

  @override
  void dispose() {
    _badgeSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final destination = ref.watch(destinationProvider);
    final scheme = Theme.of(context).colorScheme;
    // Settings that the Windows layer mirrors.
    ref.listen(settingsProvider, (prev, next) {
      final integration = ref.read(windowsIntegrationProvider);
      if (integration == null) return;
      integration.closeToTray = next.closeToTray;
      if (prev?.showBadge != next.showBadge) unawaited(_updateBadge());
      if (prev != null && prev.launchAtLogin != next.launchAtLogin) unawaited(integration.setLaunchAtLogin(next.launchAtLogin));
    });
    // A message has gone out: say so, briefly.
    ref.listen(lastSentProvider, (prev, next) {
      if (next == null || next.n == prev?.n) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.showSnackBar(SnackBar(
        key: const ValueKey('sent-notice'),
        persist: false,
        duration: const Duration(seconds: 3),
        content: Text('Sent to ${next.to}', maxLines: 1, overflow: TextOverflow.ellipsis),
        behavior: SnackBarBehavior.floating,
      ));
    });
    // An email set for later that could not be sent: say so on this device
    // too (a phone is also told by an alert).
    ref.listen<AsyncValue<List<ScheduledEmail>>>(scheduledEmailsProvider, (prev, next) {
      final before = prev?.value;
      final now = next.value;
      if (before == null || now == null) return;
      final failedBefore = {for (final e in before) if (e.failed) e.id};
      for (final e in now.where((e) => e.failed && !failedBefore.contains(e.id))) {
        ref.read(appNoticesProvider.notifier).add(AppNotice(
              id: 'later-${e.id}',
              title: 'Couldn’t send your email',
              body: '“${e.subject.isEmpty ? '(no subject)' : e.subject}” to ${e.to} was not sent. ${e.error} It is in Scheduled.',
              at: DateTime.now(),
            ));
      }
    });
    // The icon's number follows Focus.
    ref.listen(focusMailProvider, (_, _) => unawaited(_updateBadge()));
    ref.listen(readingsShownProvider, (_, _) => unawaited(_updateBadge()));
    // A clicked toast opens its row.
    ref.listen<OutgoingNotification?>(notificationClickProvider, (prev, next) {
      if (next == null) return;
      if (next.page == 'today') {
        // "Good To Know", a delivery, travel: the Précis page.
        ref.read(destinationProvider.notifier).select(Destination.today);
      } else if (next.page == 'scheduled') {
        // An email set for later that could not be sent.
        goToPlace(ref, PhonePlace.scheduled);
      } else if (next.mid != null && next.mid!.isNotEmpty) {
        // An email that needs you: that email itself.
        unawaited(ref.read(phoneAlertsProvider).open(next.mid!));
      } else {
        unawaited(openRow(ref.read, next.rowKey));
      }
      ref.read(windowsIntegrationProvider)?.showWindow();
      ref.read(notificationClickProvider.notifier).clear();
    });
    // Snooze-ended and reminder notices surface as snackbars (M10 adds toasts).
    ref.listen<List<AppNotice>>(appNoticesProvider, (prev, next) {
      final seen = {for (final n in prev ?? const <AppNotice>[]) n.id};
      for (final n in next.where((n) => !seen.contains(n.id))) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(persist: false, 
          content: Text(n.body.isEmpty ? n.title : '${n.title}: ${n.body}'),
          behavior: SnackBarBehavior.floating,
          width: 440,
          duration: const Duration(seconds: 8),
          action: n.rowKey == null
              ? null
              : SnackBarAction(
                  label: 'Open',
                  onPressed: () => openRow(ref.read, n.rowKey),
                ),
        ));
        ref.read(appNoticesProvider.notifier).remove(n.id);
      }
    });
    if (ref.read(autoComposeProvider) && !AppShell._autoComposed) {
      AppShell._autoComposed = true;
      final request = ref.read(autoComposeRequestProvider);
      WidgetsBinding.instance.addPostFrameCallback((_) => ref.read(composeProvider.notifier).open(request));
    }

    final settings = ref.watch(settingsProvider);
    final accounts = ref.watch(accountsProvider).value;
    if (ref.watch(showOnboardingProvider) && !settings.onboardingDone && accounts != null && accounts.isEmpty) {
      return PhoneLook.of(context)?.pc == true ? const PcBare(child: OnboardingScreen()) : const OnboardingScreen();
    }

    final pcLook = PhoneLook.of(context)?.pc ?? false;
    if (!pcLook && isCompactLayout(context, ref)) return CompactShell(content: _content, searchBar: const TopSearchBar());

    return AppShortcutScope(
      onCompose: () {
        // The PC writes in a small window over whatever page is open.
        // Otherwise: Feed and Noise have the same compose pane; anywhere
        // else goes to Chats.
        final window = (PhoneLook.of(context)?.pc ?? false) && !isCompactLayout(context, ref);
        if (!window && !ref.read(destinationProvider).isList) ref.read(destinationProvider.notifier).select(Destination.chats);
        if (window && ref.read(composeProvider) != null) return;
        ref.read(composeProvider.notifier).open();
      },
      child: PhoneLook.of(context)?.pc == true
          ? PcShell(content: _content)
          : Scaffold(
        backgroundColor: scheme.surface,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Search, when open: across the top of the whole app.
            const TopSearchBar(),
            Expanded(
              child: Row(
                children: [
                  _Rail(destination: destination),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Got here by clicking something on Today: one click back.
                        if (ref.watch(cameFromTodayProvider) && destination != Destination.today)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(4, 6, 0, 0),
                              child: TextButton.icon(
                                key: const ValueKey('back-to-today'),
                                onPressed: () => ref.read(destinationProvider.notifier).select(Destination.today),
                                icon: const AppIcon(Icons.arrow_back_rounded, size: 18),
                                label: const Text('Back to Précis'),
                              ),
                            ),
                          ),
                        Expanded(
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 200),
                            switchInCurve: Curves.easeOut,
                            switchOutCurve: Curves.easeIn,
                            // Chats, Feed and Noise share one layout, so its widths
                            // and state carry across, and switching does not fade
                            // the whole pane.
                            child: KeyedSubtree(key: ValueKey(destination.isList ? Destination.chats : destination), child: _content(destination)),
                          ),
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
    );
  }

  Widget _content(Destination d) => switch (d) {
        Destination.today => const TodayScreen(),
        Destination.focus => const FocusScreen(),
        Destination.chats => const ChatsScreen(),
        Destination.feed => const FeedScreen(),
        Destination.noise => const NoiseScreen(),
        Destination.attachments => const AttachmentsScreen(),
        Destination.settings => const SettingsScreen(),
      };
}

/// The Feed icon, with a plain dot when something new has come into Feed
/// since it was last open (no count). Opening Feed clears it, and mail that
/// arrives while it is open counts as seen. Noise never shows a dot.
class _FeedsRailIcon extends ConsumerWidget {
  const _FeedsRailIcon({required this.icon});
  final IconData icon;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void markSeen() {
      if (ref.read(destinationProvider) != Destination.feed) return;
      final newest = ref.read(newestFeedsIdProvider).value;
      if (newest != null) unawaited(ref.read(feedsSeenUpToProvider.notifier).markSeen(newest));
    }

    ref.listen(destinationProvider, (_, _) => markSeen());
    ref.listen(newestFeedsIdProvider, (_, _) => markSeen());
    ref.listen(feedsSeenUpToProvider, (_, _) => markSeen());
    final scheme = Theme.of(context).colorScheme;
    return Badge(
      key: const ValueKey('feeds-badge'),
      isLabelVisible: ref.watch(feedsHasNewProvider) && ref.watch(destinationProvider) != Destination.feed,
      backgroundColor: scheme.primary,
      smallSize: 8,
      child: AppIcon(icon),
    );
  }
}

/// The Chats icon, with a plain dot while any chat has unread mail from a
/// person (no count: Focus carries the one number).
class _ChatsRailIcon extends ConsumerWidget {
  const _ChatsRailIcon({required this.icon});
  final IconData icon;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ref.watch(chatsUnreadProvider);
    return Tooltip(
      message: n == 0 ? '' : (n == 1 ? '1 chat has unread mail' : '$n chats have unread mail'),
      child: Badge(
        key: const ValueKey('chats-badge'),
        isLabelVisible: n > 0,
        backgroundColor: Theme.of(context).colorScheme.primary,
        smallSize: 8,
        child: AppIcon(icon),
      ),
    );
  }
}

/// The Focus icon, with how many emails need the user: the only number on
/// the rail. It goes down when something is answered or marked done.
class _FocusRailIcon extends ConsumerWidget {
  const _FocusRailIcon({required this.icon});
  final IconData icon;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ref.watch(focusMailProvider).value?.length ?? 0;
    return Badge(
      key: const ValueKey('focus-badge'),
      isLabelVisible: n > 0,
      label: Text('$n'),
      backgroundColor: const Color(0xFFF48FB1),
      textColor: const Color(0xFF3E0A1F),
      child: AppIcon(icon),
    );
  }
}

class _Rail extends ConsumerWidget {
  const _Rail({required this.destination});
  final Destination destination;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final railIndex = Destination.rail.indexOf(destination);

    return NavigationRail(
      selectedIndex: railIndex < 0 ? null : railIndex,
      onDestinationSelected: (i) => ref.read(destinationProvider.notifier).select(Destination.rail[i]),
      leading: Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 14),
        child: FloatingActionButton(
          heroTag: 'compose-fab',
          tooltip: 'New message (Ctrl+N)',
          onPressed: () => Actions.maybeInvoke(context, const ComposeIntent()),
          child: const AppIcon(Icons.edit_outlined),
        ),
      ),
      destinations: [
        for (final d in Destination.rail)
          NavigationRailDestination(
            icon: d == Destination.feed ? _FeedsRailIcon(icon: d.icon) : (d == Destination.focus ? _FocusRailIcon(icon: d.icon) : (d == Destination.chats ? _ChatsRailIcon(icon: d.icon) : AppIcon(d.icon))),
            selectedIcon: d == Destination.feed
                ? _FeedsRailIcon(icon: d.selectedIcon)
                : (d == Destination.focus ? _FocusRailIcon(icon: d.selectedIcon) : (d == Destination.chats ? _ChatsRailIcon(icon: d.selectedIcon) : AppIcon(d.selectedIcon))),
            label: Text(d.label),
          ),
      ],
      trailing: Expanded(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.only(bottom: AppSpace.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _SettingsRailItem(selected: destination == Destination.settings),
                const SizedBox(height: AppSpace.md),
                const _AccountSwitcher(),
              ],
            ),
          ),
        ),
      ),
      backgroundColor: scheme.surfaceContainer,
    );
  }
}

/// Settings lives at the bottom of the rail, drawn with the same pill
/// indicator as the NavigationRail destinations above it.
///
/// See also [_FeedsRailIcon], the one rail icon with a badge.
class _SettingsRailItem extends ConsumerWidget {
  const _SettingsRailItem({required this.selected});
  final bool selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      selected: selected,
      label: 'Settings',
      child: InkWell(
        borderRadius: BorderRadius.circular(AppShapes.md),
        onTap: () => ref.read(destinationProvider.notifier).select(Destination.settings),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 56,
                height: 32,
                decoration: BoxDecoration(
                  color: selected ? scheme.secondaryContainer : Colors.transparent,
                  borderRadius: BorderRadius.circular(AppShapes.full),
                ),
                alignment: Alignment.center,
                child: AppIcon(
                  selected ? Destination.settings.selectedIcon : Destination.settings.icon,
                  size: 24,
                  color: selected ? scheme.onSecondaryContainer : scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Settings',
                style: text.labelMedium!.copyWith(
                  color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}


/// Rail avatar: opens the account switcher (spec 4.14) with the unified
/// view, each account, and Add account. The avatar shows the scoped
/// account's color when one is selected.
class _AccountSwitcher extends ConsumerWidget {
  const _AccountSwitcher();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final accounts = ref.watch(accountsProvider).value ?? const <Account>[];
    final scope = ref.watch(accountScopeProvider);
    final current = accounts.where((a) => a.id == scope).firstOrNull;
    return PopupMenuButton<int>(
      key: const ValueKey('account-switcher'),
      tooltip: current == null ? 'All accounts' : current.email,
      offset: const Offset(72, -8),
      onSelected: (v) {
        if (v == -1) {
          ref.read(accountScopeProvider.notifier).select(null);
        } else if (v == -2) {
          ref.read(settingsSectionProvider.notifier).select(SettingsSection.accounts);
          ref.read(settingsAddAccountRequestProvider.notifier).set(true);
          ref.read(destinationProvider.notifier).select(Destination.settings);
        } else {
          ref.read(accountScopeProvider.notifier).select(v);
        }
        ref.read(selectedRowProvider.notifier).select(null);
      },
      itemBuilder: (_) => [
        CheckedPopupMenuItem(value: -1, checked: scope == null, child: const Text('All accounts')),
        for (final a in accounts)
          CheckedPopupMenuItem(
            value: a.id,
            checked: scope == a.id,
            child: Row(
              children: [
                Container(width: 10, height: 10, decoration: BoxDecoration(color: accountColor(a.id, scheme), shape: BoxShape.circle)),
                const SizedBox(width: 10),
                Expanded(child: Text(a.email, overflow: TextOverflow.ellipsis)),
                if (!a.enabled) Text(' · paused', style: Theme.of(context).textTheme.labelSmall),
              ],
            ),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem(value: -2, child: ListTile(leading: AppIcon(Icons.add_rounded), title: Text('Add account…'), dense: true, contentPadding: EdgeInsets.zero)),
      ],
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          TonalAvatar(identityKey: current?.email ?? 'me', name: current == null ? 'You' : accountShortLabel(current), size: 36),
          if (current != null)
            Positioned(right: -2, bottom: -2, child: Container(width: 12, height: 12, decoration: BoxDecoration(color: accountColor(current.id, scheme), shape: BoxShape.circle, border: Border.all(color: scheme.surfaceContainer, width: 2)))),
        ],
      ),
    );
  }
}
