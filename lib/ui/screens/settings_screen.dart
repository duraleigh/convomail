import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/conversation_state.dart';
import '../../app/layout.dart';
import '../../app/settings.dart';
import '../../app/settings_navigation.dart';
import '../../app/shortcuts.dart';
import '../../app/time_format.dart';
import '../../app/today_cards.dart';
import '../../store/database.dart';
import '../../store/helper_queries.dart';
import '../phone/phone_parts.dart';
import '../shell/compact_shell.dart';
import '../shell/split_pane.dart';
import '../theme/phone_theme.dart';
import '../theme/tokens.dart';
import '../widgets/app_icon.dart';
import '../widgets/connected_button_group.dart';
import '../widgets/grouped_list.dart';
import 'chats/compose/compose_editor.dart';
import 'destination_frame.dart';
import 'settings/accounts_section.dart';
import 'settings/assistant_section.dart';
import 'settings/calendar_section.dart';
import 'settings/contacts_section.dart';
import 'settings/devices_section.dart';
import 'settings/feeds_section.dart';
import 'settings/misc_sections.dart';
import 'settings/pc_color_section.dart';
import 'settings/people_groups_section.dart';
import 'settings/set_parts.dart';

/// Settings destination: section list on the left, detail on the right
/// (spec 5.3). Accounts, Appearance and Keyboard are live; the rest fill in
/// with their milestones.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final section = ref.watch(settingsSectionProvider);
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    if (isCompactLayout(context, ref)) {
      final open = ref.watch(settingsDetailOpenProvider);
      if (PhoneLook.of(context) != null) {
        // Gmail's settings pages: a round back button, the page's name, and
        // each choice in a rounded box.
        return SplitPane(
          compact: true,
          detailOpen: open,
          detailOwnsBar: true,
          onCloseDetail: () => ref.read(settingsDetailOpenProvider.notifier).set(false),
          left: const _PhoneList(),
          right: Builder(
            builder: (context) => PhonePage(
              bar: PhoneAppBar(tonalBack: true, onBack: PhoneBack.of(context), backKey: phoneBackKey, title: section.label),
              child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: _Detail(section)),
            ),
          ),
        );
      }
      return SplitPane(
        compact: true,
        detailOpen: open,
        onCloseDetail: () => ref.read(settingsDetailOpenProvider.notifier).set(false),
        left: ListView(
          key: const PageStorageKey('settings-list'),
          padding: const EdgeInsets.only(bottom: AppSpace.lg),
          children: [
            Padding(padding: const EdgeInsets.fromLTRB(24, 14, 12, 6), child: Text('Settings', style: text.headlineMedium)),
            for (final s in SettingsSection.values)
              if (settingsSectionOnPhone(s))
                ListTile(
                  key: ValueKey('settings-row-${s.name}'),
                  leading: AppIcon(s.icon),
                  title: Text(s.label),
                  trailing: AppIcon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
                  onTap: () {
                    ref.read(settingsSectionProvider.notifier).select(s);
                    ref.read(settingsDetailOpenProvider.notifier).set(true);
                  },
                ),
          ],
        ),
        right: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(section.label, style: text.titleLarge),
              const SizedBox(height: AppSpace.md),
              Expanded(child: _Detail(section)),
            ],
          ),
        ),
      );
    }
    final look = PhoneLook.of(context);
    if (look != null && look.pc) {
      // The PC: the parts listed at the left under their labels, the chosen
      // one in the pill; its page beside it, no wider than is easy to read.
      return Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 16, 0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 300,
              child: ListView(
                key: const PageStorageKey('settings-list'),
                padding: const EdgeInsets.only(bottom: 16),
                children: [
                  for (final (name, parts) in _PhoneList.groupsFor(pc: true)) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                      child: Text(name, key: ValueKey('settings-label-$name'), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: scheme.primary)),
                    ),
                    for (final s in parts)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Material(
                          color: s == section ? scheme.secondaryContainer : Colors.transparent,
                          borderRadius: BorderRadius.circular(21),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            key: ValueKey('settings-row-${s.name}'),
                            onTap: () => ref.read(settingsSectionProvider.notifier).select(s),
                            child: SizedBox(
                              height: 42,
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(10, 0, 14, 0),
                                child: Row(
                                  children: [
                                    PhoneCircleIcon(s.icon, tone: _PhoneList._tone(s), size: 30),
                                    const SizedBox(width: 14),
                                    Expanded(child: Text(s.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, color: s == section ? scheme.onSecondaryContainer : scheme.onSurface))),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 28),
            Expanded(
              child: Align(
                alignment: Alignment.topLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 8, 0, 14),
                        child: Text(section.label, key: const ValueKey('settings-title'), style: TextStyle(fontSize: 24, color: scheme.onSurface)),
                      ),
                      Expanded(child: _Detail(section)),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }
    return DestinationFrame(
      title: 'Settings',
      padContent: false,
      child: Row(
        children: [
          SizedBox(
            width: 260,
            child: ListView(
              padding: const EdgeInsets.all(AppSpace.md),
              children: [
                GroupedList(
                  children: [
                    for (final s in SettingsSection.values)
                      ListTile(
                        leading: AppIcon(s.icon),
                        title: Text(s.label),
                        selected: s == section,
                        selectedTileColor: scheme.secondaryContainer,
                        selectedColor: scheme.onSecondaryContainer,
                        onTap: () => ref.read(settingsSectionProvider.notifier).select(s),
                      ),
                  ],
                ),
              ],
            ),
          ),
          VerticalDivider(width: 1, color: scheme.outlineVariant),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(AppSpace.xl),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(section.label, style: text.titleLarge),
                  const SizedBox(height: AppSpace.lg),
                  Expanded(child: _Detail(section)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The phone's Settings list: the same parts, in the same order, under
/// five labels.
class _PhoneList extends ConsumerWidget {
  const _PhoneList();

  static const _groups = [
    ('You', [SettingsSection.accounts, SettingsSection.devices, SettingsSection.assistant]),
    ('Look and alerts', [SettingsSection.appearance, SettingsSection.todayPage, SettingsSection.notifications, SettingsSection.privacy]),
    ('Sorting', [SettingsSection.peopleGroups, SettingsSection.feeds]),
    ('Google', [SettingsSection.contacts, SettingsSection.calendar]),
    ('This app', [SettingsSection.about]),
  ];

  /// The PC has two parts of its own (its keys, and being Windows' mail
  /// app), under "This PC".
  static List<(String, List<SettingsSection>)> groupsFor({required bool pc}) => [
        for (final g in _groups)
          if (g.$1 != 'This app') g,
        if (pc) ('This PC', const [SettingsSection.keyboard, SettingsSection.defaultApp, SettingsSection.about]) else _groups.last,
      ];

  static PhoneTone _tone(SettingsSection s) => switch (s) {
        SettingsSection.accounts || SettingsSection.devices || SettingsSection.contacts || SettingsSection.defaultApp => PhoneTone.blue,
        SettingsSection.assistant || SettingsSection.notifications => PhoneTone.pink,
        SettingsSection.appearance => PhoneTone.yellow,
        SettingsSection.privacy || SettingsSection.calendar => PhoneTone.green,
        SettingsSection.peopleGroups || SettingsSection.todayPage => PhoneTone.teal,
        SettingsSection.feeds => PhoneTone.orange,
        SettingsSection.about || SettingsSection.keyboard => PhoneTone.red,
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return PhonePage(
      bar: PhoneAppBar(tonalBack: true, onBack: () => goToPlace(ref, PhonePlace.today), backKey: const ValueKey('settings-back'), title: 'Settings'),
      child: ListView(
        key: const PageStorageKey('settings-list'),
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          for (final (name, parts) in groupsFor(pc: PhoneLook.of(context)?.pc ?? false)) ...[
            PhoneLabel(name, textKey: ValueKey('settings-label-$name')),
            for (final s in parts)
              if (settingsSectionOnPhone(s) || (PhoneLook.of(context)?.pc ?? false))
                PhoneSegItem(
                  first: s == parts.first,
                  last: s == parts.last,
                  big: 20,
                  side: 12,
                  child: PhoneItem(
                    tapKey: ValueKey('settings-row-${s.name}'),
                    leading: PhoneCircleIcon(s.icon, tone: _tone(s)),
                    title: s.label,
                    trailing: AppIcon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
                    onTap: () {
                      ref.read(settingsSectionProvider.notifier).select(s);
                      ref.read(settingsDetailOpenProvider.notifier).set(true);
                    },
                  ),
                ),
          ],
        ],
      ),
    );
  }
}

class _Detail extends ConsumerWidget {
  const _Detail(this.section);
  final SettingsSection section;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    switch (section) {
      case SettingsSection.accounts:
        final startAdding = ref.watch(settingsAddAccountRequestProvider);
        if (startAdding) {
          WidgetsBinding.instance.addPostFrameCallback((_) => ref.read(settingsAddAccountRequestProvider.notifier).set(false));
        }
        return AccountsDetail(startAdding: startAdding);
      case SettingsSection.devices:
        return const DevicesDetail();
      case SettingsSection.assistant:
        return const AssistantDetail();
      case SettingsSection.appearance:
        return const _AppearanceDetail();
      case SettingsSection.todayPage:
        return const _TodayPageDetail();
      case SettingsSection.privacy:
        return const _PrivacyDetail();
      case SettingsSection.keyboard:
        return const _KeyboardDetail();
      case SettingsSection.peopleGroups:
        return const PeopleGroupsDetail();
      case SettingsSection.notifications:
        return const NotificationsDetail();
      case SettingsSection.defaultApp:
        return const DefaultAppDetail();
      case SettingsSection.feeds:
        return const FeedsDetail();
      case SettingsSection.contacts:
        return const GoogleContactsDetail();
      case SettingsSection.calendar:
        return const GoogleCalendarDetail();
      case SettingsSection.about:
        return const AboutDetail();
    }
  }
}

class _AppearanceDetail extends ConsumerWidget {
  const _AppearanceDetail();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final text = Theme.of(context).textTheme;
    return ListView(
      children: [
        const SetLabel('Theme'),
        const SizedBox(height: AppSpace.sm),
        SizedBox(
          width: 360,
          child: ConnectedButtonGroup<ThemeMode>(
            selected: settings.themeMode,
            onSelected: (m) => ref.read(settingsProvider.notifier).setThemeMode(m),
            items: const [
              ButtonGroupItem(value: ThemeMode.light, label: 'Light', icon: Icons.light_mode_outlined),
              ButtonGroupItem(value: ThemeMode.dark, label: 'Dark', icon: Icons.dark_mode_outlined),
              ButtonGroupItem(value: ThemeMode.system, label: 'System', icon: Icons.brightness_auto_outlined),
            ],
          ),
        ),
        if (PhoneLook.of(context) != null) ...[
          const SizedBox(height: AppSpace.sm),
          Text(PhoneLook.of(context)!.pc ? '“System” follows Windows. The see-through parts come from Windows too.' : '“System” follows your phone. The colors come from your wallpaper.', style: text.bodySmall!.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ],
        // The PC's one color: Windows' accent, or the owner's own.
        if (PhoneLook.of(context)?.pc ?? false) ...[
          const SizedBox(height: AppSpace.xl),
          const PcColorSection(),
        ],
        const SizedBox(height: AppSpace.xl),
        const SetLabel('Clock'),
        const SizedBox(height: AppSpace.sm),
        SizedBox(
          width: 360,
          child: ConnectedButtonGroup<bool>(
            key: const ValueKey('clock-format'),
            selected: ref.watch(clock24Provider).value ?? false,
            onSelected: (h24) async {
              final db = ref.read(databaseProvider);
              await db.putSetting(kClockFormat, h24 ? '24' : '12');
              // The same on every device.
              await db.noteForHelper('pref', 'clock', {'h24': h24});
            },
            items: const [
              ButtonGroupItem(value: false, label: '3:00 PM', icon: Icons.schedule_rounded),
              ButtonGroupItem(value: true, label: '15:00', icon: Icons.schedule_rounded),
            ],
          ),
        ),
        const SizedBox(height: AppSpace.sm),
        Text('How times are written everywhere in Précis, on every device, and in alerts on your phone.', style: text.bodySmall!.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
      ],
    );
  }
}

/// Spec 4.13: global remote-image toggle, aggregate stats, reset.
/// Which parts of the Précis page are shown: one switch for each.
class _TodayPageDetail extends ConsumerStatefulWidget {
  const _TodayPageDetail();

  @override
  ConsumerState<_TodayPageDetail> createState() => _TodayPageDetailState();
}

class _TodayPageDetailState extends ConsumerState<_TodayPageDetail> {
  /// The order just dragged into, shown until the stored one says the same.
  List<TodayCard>? _moved;

  @override
  Widget build(BuildContext context) {
    final off = ref.watch(todayCardsOffProvider).value ?? const <String>{};
    ref.listen(todayCardsOrderProvider, (_, _) => setState(() => _moved = null));
    final order = _moved ?? ref.watch(todayCardsOrderProvider).value ?? TodayCard.values;
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final bg = PhoneLook.of(context)?.row ?? scheme.surfaceContainerLowest;
    return ListView(
      children: [
        Text(
          'Choose what shows on the Précis page, and in what order. To move a part, drag it by the handle at its right. A part that is off is off on every device, and the order is the same on every device. Nothing is deleted: the mail is still in Focus, Chats, Feed and the other pages.',
          key: const ValueKey('today-cards-intro'),
          style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: AppSpace.md),
        ReorderableListView(
          key: const ValueKey('today-cards-list'),
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          onReorderItem: (from, to) {
            final list = [...order];
            list.insert(to, list.removeAt(from));
            setState(() => _moved = list);
            ref.read(databaseProvider).setTodayCardsOrder([for (final c in list) c.id]);
          },
          children: [
            for (final (i, c) in order.indexed)
              Padding(
                key: ValueKey('today-card-row-${c.id}'),
                padding: EdgeInsets.only(bottom: i == order.length - 1 ? 0 : 2),
                child: GroupedListItem(
                  radius: GroupedList.radiusFor(i, order.length),
                  color: bg,
                  child: ListTile(
                    contentPadding: const EdgeInsets.only(left: 16, right: 4),
                    leading: SetIcon(c.icon),
                    title: Text(c.title),
                    subtitle: Text(c.about),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Switch(
                          key: ValueKey('today-card-switch-${c.id}'),
                          value: !off.contains(c.id),
                          onChanged: (on) => ref.read(databaseProvider).setTodayCardOff(c.id, !on),
                        ),
                        ReorderableDragStartListener(
                          index: i,
                          child: Tooltip(
                            message: 'Drag to move',
                            child: Padding(
                              key: ValueKey('today-card-handle-${c.id}'),
                              padding: const EdgeInsets.fromLTRB(10, 12, 10, 12),
                              child: AppIcon(Icons.drag_indicator_rounded, color: scheme.onSurfaceVariant),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: AppSpace.md),
        Text('A part with nothing in it is not drawn, on or off. On a wide PC window the page has two columns: Needs you, Good to know and Waiting on keep to the left one and The Lede stays on top; the order holds within each column.', style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
        const SizedBox(height: AppSpace.xl),
      ],
    );
  }
}

class _PrivacyDetail extends ConsumerWidget {
  const _PrivacyDetail();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final stats = ref.watch(privacyStatsProvider).value;
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    final phone = PhoneLook.of(context) != null;
    Widget stat(String value, String label, IconData icon) => phone
        ? Expanded(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: scheme.brightness == Brightness.dark ? scheme.surfaceContainerHigh : scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(16)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(value, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w500, color: scheme.onSurface, fontFeatures: const [FontFeature.tabularFigures()])),
                  const SizedBox(height: 4),
                  Text(label, style: TextStyle(fontSize: 12, height: 1.3, color: scheme.onSurfaceVariant)),
                ],
              ),
            ),
          )
        : Expanded(
          child: Container(
            padding: const EdgeInsets.all(AppSpace.lg),
            decoration: BoxDecoration(color: scheme.tertiaryContainer, borderRadius: BorderRadius.circular(AppShapes.lg)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppIcon(icon, color: scheme.onTertiaryContainer),
                const SizedBox(height: AppSpace.sm),
                Text(value, style: text.headlineMedium!.copyWith(color: scheme.onTertiaryContainer)),
                Text(label, style: text.bodySmall!.copyWith(color: scheme.onTertiaryContainer)),
              ],
            ),
          ),
        );

    return ListView(
      children: [
        GroupedList(
          children: [
            SwitchListTile(
              secondary: const SetIcon(Icons.shield_outlined, primary: true),
              title: const Text('Block remote images in Feed and Noise'),
              subtitle: const Text('Pictures and tracking pixels in newsletters and receipts are not loaded until you choose to. Mail from people always shows its pictures.'),
              value: settings.blockRemoteImages,
              onChanged: (v) => ref.read(settingsProvider.notifier).setBlockRemoteImages(v),
            ),
          ],
        ),
        const SizedBox(height: AppSpace.xl),
        const SetLabel('This week'),
        const SizedBox(height: AppSpace.sm),
        IntrinsicHeight(
          child: Row(
          crossAxisAlignment: phone ? CrossAxisAlignment.stretch : CrossAxisAlignment.center,
          children: [
            stat('${stats?.trackersBlockedThisWeek ?? 0}', 'trackers blocked this week', Icons.gps_off_rounded),
            SizedBox(width: phone ? 8 : AppSpace.md),
            stat('${stats?.sendersWhoKnowYouRead ?? 0}', 'senders that know you read their mail', Icons.visibility_outlined),
            SizedBox(width: phone ? 8 : AppSpace.md),
            stat('${stats?.imagesBlockedTotal ?? 0}', 'remote references blocked in total', Icons.image_not_supported_outlined),
          ],
        ),
        ),
        const SizedBox(height: AppSpace.xl),
        GroupedList(
          children: [
            ListTile(
              leading: const SetIcon(Icons.bug_report_outlined, primary: true),
              title: Text('Diagnostics stay on this ${deviceWord()}'),
              subtitle: const Text('Crash and error logs are written to a local logs folder for seven days and never sent anywhere. Manage them under About & updates.'),
              trailing: const AppIcon(Icons.chevron_right_rounded),
              onTap: () => ref.read(settingsSectionProvider.notifier).select(SettingsSection.about),
            ),
          ],
        ),
        const SizedBox(height: AppSpace.xl),
        Align(
          alignment: Alignment.centerLeft,
          child: (phone ? OutlinedButton.icon : TextButton.icon)(
            onPressed: () => ref.read(databaseProvider).resetPrivacyStats(),
            icon: const AppIcon(Icons.restart_alt_rounded),
            label: const Text('Reset statistics'),
          ),
        ),
      ],
    );
  }
}

class _KeyboardDetail extends StatelessWidget {
  const _KeyboardDetail();

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      children: [
        GroupedList(
          children: [
            for (final (keys, what) in [...AppShortcuts.descriptions, ...composeShortcutDescriptions])
              ListTile(
                title: Text(what),
                trailing: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(AppShapes.sm),
                  ),
                  child: Text(keys, style: text.labelMedium!.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
