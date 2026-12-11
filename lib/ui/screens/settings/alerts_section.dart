import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart' show XTypeGroup, openFile;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/alert_kinds.dart';
import '../../../helper/helper_sync.dart';
import '../../../platform/android_bridge.dart';
import '../../../platform/phone_alerts.dart';
import '../../../platform/windows_integration.dart' show playSoundFile;
import '../../../store/database.dart';
import '../../../store/helper_queries.dart';
import '../../../sync/sent_sound.dart';
import '../../theme/tokens.dart';
import '../../widgets/grouped_list.dart';
import 'set_parts.dart';

/// Quiet hours as kept in this device's notes (the same on every device).
final quietHoursProvider = StreamProvider<({bool on, String from, String to})>((ref) {
  final db = ref.watch(databaseProvider);
  return (db.select(db.settings)..where((s) => s.key.equals(kQuietHours))).watchSingleOrNull().map((row) {
    try {
      final j = jsonDecode(row?.value ?? '') as Map;
      return (on: j['on'] == true, from: '${j['from'] ?? '22:00'}', to: '${j['to'] ?? '07:00'}');
    } catch (_) {
      return (on: false, from: '22:00', to: '07:00');
    }
  });
});

/// Whether a sound plays when mail has gone out.
final sentSoundOnProvider = StreamProvider<bool>((ref) {
  final db = ref.watch(databaseProvider);
  return (db.select(db.settings)..where((s) => s.key.equals(kSentSound))).watchSingleOrNull().map((row) => row?.value != '0');
});

/// The switch for the "sent" sound. Shown on every device, with or without a helper.
class SentSoundSetting extends ConsumerWidget {
  const SentSoundSetting({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return GroupedList(
      children: [
        SwitchListTile(
          key: const ValueKey('sound-sent'),
          secondary: const SetIcon(Icons.volume_up_outlined, primary: true),
          title: const Text('Play a sound when mail has gone out'),
          subtitle: const Text('Two soft notes, once the mail server has taken your message.'),
          value: ref.watch(sentSoundOnProvider).value ?? true,
          onChanged: (on) async {
            await ref.read(databaseProvider).putSetting(kSentSound, on ? '1' : '0');
            if (on) await ref.read(sentSoundProvider)();
          },
        ),
      ],
    );
  }
}

/// One switch and one choice for each kind of alert, on this device: on or
/// off, and with a sound (the device's, or one picked), silent, or minimized.
class AlertKindsSettings extends ConsumerWidget {
  const AlertKindsSettings({super.key});

  static Future<void> _set(WidgetRef ref, AlertKind kind, AlertChoice choice) async {
    final db = ref.read(databaseProvider);
    await db.putAlertChoices((await db.alertChoices()).withChoice(kind, choice));
    await ref.read(phoneAlertsProvider).kindsChanged();
  }

  /// The sound's name as shown on its button.
  static String _soundName(AlertChoice c) {
    if (c.sound.isEmpty) return Platform.isAndroid ? 'The phone’s usual sound' : 'Windows’ usual sound';
    return c.soundName.isEmpty ? 'A sound you picked' : c.soundName;
  }

  static Future<void> _pickOnPhone(WidgetRef ref, AlertKind kind, AlertChoice c) async {
    final picked = await ref.read(androidBridgeProvider).pickSound(c.sound);
    if (picked != null) await _set(ref, kind, c.copyWith(sound: picked.sound, soundName: picked.name));
  }

  static Future<void> _pickFile(WidgetRef ref, AlertKind kind, AlertChoice c) async {
    final file = await openFile(acceptedTypeGroups: const [XTypeGroup(label: 'Sound (.wav)', extensions: ['wav'])]);
    if (file == null) return;
    await _set(ref, kind, c.copyWith(sound: file.path, soundName: file.name));
    playSoundFile(file.path);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final choices = ref.watch(alertChoicesProvider).value ?? const AlertChoices({});
    final phone = Platform.isAndroid;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SetLabel('What alerts you on this ${deviceWord()}'),
        const SizedBox(height: AppSpace.sm),
        Text(
          'Each kind has its own switch. A kind that is on can arrive with a sound, silent (it shows, with no sound), or minimized (no sound and no pop-up: it waits in the list of notifications).',
          style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: AppSpace.sm),
        GroupedList(
          children: [
            for (final kind in AlertKind.values) ...[
              SwitchListTile(
                key: ValueKey('alert-on-${kind.id}'),
                secondary: SetIcon(kind.icon, primary: true),
                title: Text(kind.title),
                subtitle: Text(kind.about),
                value: choices.of(kind).on,
                onChanged: (on) => _set(ref, kind, choices.of(kind).copyWith(on: on)),
              ),
              if (choices.of(kind).on)
                ListTile(
                  key: ValueKey('alert-how-${kind.id}'),
                  leading: const SizedBox(width: 24),
                  title: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    runSpacing: 4,
                    children: [
                      DropdownButton<AlertMode>(
                        key: ValueKey('alert-mode-${kind.id}'),
                        value: choices.of(kind).mode,
                        underline: const SizedBox.shrink(),
                        items: [for (final m in AlertMode.values) DropdownMenuItem(value: m, child: Text(m.title))],
                        onChanged: (m) => m == null ? null : _set(ref, kind, choices.of(kind).copyWith(mode: m)),
                      ),
                      if (choices.of(kind).mode == AlertMode.sound)
                        phone
                            ? OutlinedButton(
                                key: ValueKey('alert-sound-${kind.id}'),
                                onPressed: () => _pickOnPhone(ref, kind, choices.of(kind)),
                                child: Text(_soundName(choices.of(kind)), maxLines: 1, overflow: TextOverflow.ellipsis),
                              )
                            : PopupMenuButton<String>(
                                key: ValueKey('alert-sound-${kind.id}'),
                                tooltip: 'Pick the sound',
                                onSelected: (v) {
                                  final c = choices.of(kind);
                                  if (v == 'file') {
                                    _pickFile(ref, kind, c);
                                  } else if (v == 'Default') {
                                    _set(ref, kind, c.copyWith(sound: '', soundName: ''));
                                  } else {
                                    _set(ref, kind, c.copyWith(sound: 'win:$v', soundName: windowsAlertSounds[v] ?? v));
                                  }
                                },
                                itemBuilder: (_) => [
                                  for (final e in windowsAlertSounds.entries) PopupMenuItem(value: e.key, child: Text(e.value)),
                                  const PopupMenuDivider(),
                                  const PopupMenuItem(value: 'file', child: Text('A sound file of yours (.wav)…')),
                                ],
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                                  decoration: BoxDecoration(border: Border.all(color: scheme.outline), borderRadius: BorderRadius.circular(AppShapes.full)),
                                  child: Text(_soundName(choices.of(kind)), maxLines: 1, overflow: TextOverflow.ellipsis, style: text.labelLarge!.copyWith(color: scheme.primary)),
                                ),
                              ),
                    ],
                  ),
                ),
            ],
          ],
        ),
        const SizedBox(height: AppSpace.xl),
      ],
    );
  }
}

/// Whether this phone may ring, as kept in its notes.
final phoneRingProvider = StreamProvider<bool>((ref) {
  final db = ref.watch(databaseProvider);
  return (db.select(db.settings)..where((s) => s.key.equals(kPhoneRing))).watchSingleOrNull().map((row) => row?.value != '0');
});

/// Alerts on phones: what rings, quiet hours (the same on every device),
/// and, on a phone, whether this one rings at all.
class AlertsSettings extends ConsumerWidget {
  const AlertsSettings({super.key});

  static TimeOfDay _time(String clock) {
    final parts = clock.split(':');
    return TimeOfDay(hour: (int.tryParse(parts.first) ?? 0) % 24, minute: (parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0) % 60);
  }

  static String _clock(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final link = ref.watch(helperProvider);
    if (!link.connected) return const SizedBox.shrink();
    final quiet = ref.watch(quietHoursProvider).value ?? (on: false, from: '22:00', to: '07:00');
    final state = ref.watch(phoneAlertStateProvider);
    final ring = ref.watch(phoneRingProvider).value ?? true;

    Future<void> setQuiet({bool? on, String? from, String? to}) async {
      final next = {'on': on ?? quiet.on, 'from': from ?? quiet.from, 'to': to ?? quiet.to};
      final db = ref.read(databaseProvider);
      await db.putSetting(kQuietHours, jsonEncode(next));
      await db.noteForHelper('pref', 'quiet', next);
    }

    Future<void> pick(bool isFrom) async {
      final picked = await showTimePicker(context: context, initialTime: _time(isFrom ? quiet.from : quiet.to), helpText: isFrom ? 'Quiet hours start' : 'Quiet hours end');
      if (picked != null) await setQuiet(from: isFrom ? _clock(picked) : null, to: isFrom ? null : _clock(picked));
    }

    final here = switch (state) {
      PhoneAlertState.on => 'On. This phone rings when something needs you.',
      PhoneAlertState.off => 'Off. This phone stays silent; your other devices are not changed.',
      PhoneAlertState.notSetUp => 'Alerts are not set up on the helper yet. That is done once, on the helper’s own page, under “Alerts to phones”.',
      PhoneAlertState.blocked => 'Android is not letting Précis show alerts. Allow them in the phone’s settings for Précis, then turn this on again.',
      PhoneAlertState.failed => 'This phone could not sign up with Google’s alert service. Précis tries again the next time it opens.',
      PhoneAlertState.notJoined => 'This phone is not joined to the helper.',
      PhoneAlertState.notAPhone => '',
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SetLabel('Alerts on your phones'),
        const SizedBox(height: AppSpace.sm),
        Text(
          'A phone rings at once when an email needs you, when a reminder you set comes due, and once, an hour before a “by” time. Good to know is counted once an hour instead. Feed and Noise never ring. While Précis is open in front of you on a PC, phones stay silent for mail.',
          style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: AppSpace.sm),
        GroupedList(
          children: [
            if (state != PhoneAlertState.notAPhone)
              SwitchListTile(
                key: const ValueKey('alerts-ring-here'),
                secondary: const SetIcon(Icons.notifications_active_outlined, primary: true),
                title: const Text('Ring on this phone'),
                subtitle: Text(here),
                value: ring,
                onChanged: (on) => ref.read(phoneAlertsProvider).setRing(on),
              ),
            SwitchListTile(
              key: const ValueKey('alerts-quiet'),
              secondary: const SetIcon(Icons.bedtime_outlined, primary: true),
              title: const Text('Quiet hours'),
              subtitle: const Text('During these hours an alert still arrives, but without a sound. The same on every phone.'),
              value: quiet.on,
              onChanged: (on) => setQuiet(on: on),
            ),
            if (quiet.on)
              ListTile(
                key: const ValueKey('alerts-quiet-times'),
                leading: const SizedBox(width: 24),
                title: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    const Text('From'),
                    OutlinedButton(key: const ValueKey('alerts-quiet-from'), onPressed: () => pick(true), child: Text(_time(quiet.from).format(context))),
                    const Text('to'),
                    OutlinedButton(key: const ValueKey('alerts-quiet-to'), onPressed: () => pick(false), child: Text(_time(quiet.to).format(context))),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: AppSpace.xl),
      ],
    );
  }
}
