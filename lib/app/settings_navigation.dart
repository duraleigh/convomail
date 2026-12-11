import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Sections of the Settings destination (spec 5.3). Held in a provider so
/// other screens can deep-link, e.g. "Add account" from the empty inbox.
enum SettingsSection {
  accounts('Accounts', Icons.account_circle_outlined),
  devices('Your devices', Icons.devices_other_rounded),
  assistant('The assistant and its cost', Icons.auto_awesome_outlined),
  appearance('Appearance', Icons.palette_outlined),
  todayPage('The Précis page', Icons.dashboard_customize_outlined),
  notifications('Notifications', Icons.notifications_outlined),
  privacy('Privacy', Icons.shield_outlined),
  peopleGroups('People Groups', Icons.group_outlined),
  feeds('Feed and Noise', Icons.rss_feed_rounded),
  contacts('Google Contacts', Icons.contacts_outlined),
  calendar('Google Calendar', Icons.calendar_month_outlined),
  keyboard('Keyboard', Icons.keyboard_outlined),
  defaultApp('Default mail app', Icons.mail_outline_rounded),
  about('About & updates', Icons.info_outline_rounded);

  const SettingsSection(this.label, this.icon);
  final String label;
  final IconData icon;
}

final settingsSectionProvider = NotifierProvider<SettingsSectionNotifier, SettingsSection>(SettingsSectionNotifier.new);

class SettingsSectionNotifier extends Notifier<SettingsSection> {
  @override
  SettingsSection build() => SettingsSection.accounts;
  void select(SettingsSection s) => state = s;
}

/// Set when a screen wants Settings → Accounts to open with the add flow.
final settingsAddAccountRequestProvider = NotifierProvider<AddAccountRequestNotifier, bool>(AddAccountRequestNotifier.new);

class AddAccountRequestNotifier extends Notifier<bool> {
  AddAccountRequestNotifier({bool initial = false}) : _initial = initial; // ignore: prefer_initializing_formals
  final bool _initial;

  @override
  bool build() => _initial;
  void set(bool v) => state = v;
}
