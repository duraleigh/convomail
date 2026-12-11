import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../store/database.dart';

/// The setting this device keeps its alert choices under (each device has
/// its own: a phone's sounds are not a PC's).
const kAlertKinds = 'alerts.kinds';

/// The kinds of alert the user sets one by one.
enum AlertKind {
  needs('needs', 'Needs you', 'An email that needs you: at once, one alert for each, with the sentence written for it.', Icons.adjust_rounded, true),
  know('know', 'Good to know', 'One alert on the hour, 06:00 to 20:00, when new Good to know emails are waiting unopened.', Icons.lightbulb_outline_rounded, true),
  delivery('delivery', 'Deliveries', 'A new delivery: at once, one alert for each.', Icons.local_shipping_outlined, false),
  travel('travel', 'Travel', 'A newly booked flight or train: at once, one alert for each.', Icons.flight_takeoff_rounded, false),
  fyi('fyi', 'FYI', 'A new notice on the FYI card: at once, one alert for each.', Icons.info_outline_rounded, false),
  code('code', 'OTP', 'A sign-in code that just came: at once, with the code.', Icons.password_rounded, true);

  const AlertKind(this.id, this.title, this.about, this.icon, this.onAtFirst);
  final String id;
  final String title;
  final String about;
  final IconData icon;

  /// Whether the kind alerts before the user has said anything.
  final bool onAtFirst;
}

/// How an alert of one kind arrives.
enum AlertMode {
  /// With a sound, and it pops up.
  sound('sound', 'With a sound'),

  /// It shows, and makes no sound.
  silent('silent', 'Silent'),

  /// No sound and no pop-up: it waits in the list of notifications.
  min('min', 'Minimized');

  const AlertMode(this.id, this.title);
  final String id;
  final String title;
}

/// The user's choice for one kind of alert.
class AlertChoice {
  const AlertChoice({required this.on, this.mode = AlertMode.sound, this.sound = '', this.soundName = ''});
  final bool on;
  final AlertMode mode;

  /// The sound to play, when not the device's usual one. On a phone, the
  /// address Android gives a sound; on a PC, `win:` and the name of one of
  /// Windows' own alert sounds, or the path of a .wav file.
  final String sound;

  /// What to call [sound] on the screen.
  final String soundName;

  AlertChoice copyWith({bool? on, AlertMode? mode, String? sound, String? soundName}) =>
      AlertChoice(on: on ?? this.on, mode: mode ?? this.mode, sound: sound ?? this.sound, soundName: soundName ?? this.soundName);

  Map<String, Object?> toJson() => {'on': on, 'mode': mode.id, 'sound': sound, 'name': soundName};
}

/// Every kind's choice, with what stands until the user says otherwise.
class AlertChoices {
  const AlertChoices(this._set);
  final Map<AlertKind, AlertChoice> _set;

  AlertChoice of(AlertKind kind) => _set[kind] ?? AlertChoice(on: kind.onAtFirst);

  AlertChoices withChoice(AlertKind kind, AlertChoice choice) => AlertChoices({..._set, kind: choice});

  /// Which kinds are on, by their ids: what the helper is told.
  Map<String, bool> get on => {for (final k in AlertKind.values) k.id: of(k).on};

  String encode() => jsonEncode({for (final k in AlertKind.values) k.id: of(k).toJson()});

  static AlertChoices decode(String? json) {
    final out = <AlertKind, AlertChoice>{};
    try {
      final j = jsonDecode(json ?? '') as Map;
      for (final k in AlertKind.values) {
        final c = j[k.id];
        if (c is! Map) continue;
        out[k] = AlertChoice(
          on: c['on'] is bool ? c['on'] as bool : k.onAtFirst,
          mode: AlertMode.values.firstWhere((m) => m.id == c['mode'], orElse: () => AlertMode.sound),
          sound: c['sound'] is String ? c['sound'] as String : '',
          soundName: c['name'] is String ? c['name'] as String : '',
        );
      }
    } catch (_) {
      // Nothing kept yet, or not readable: what stands at first.
    }
    return AlertChoices(out);
  }
}

/// Windows' own alert sounds, by the names Windows knows them by.
const windowsAlertSounds = <String, String>{
  'Default': 'Windows’ usual alert sound',
  'Mail': 'Mail',
  'IM': 'Message',
  'Reminder': 'Reminder',
  'SMS': 'Text message',
};

extension AlertKindQueries on AppDatabase {
  Future<AlertChoices> alertChoices() async => AlertChoices.decode(await getSetting(kAlertKinds));
  Future<void> putAlertChoices(AlertChoices c) => putSetting(kAlertKinds, c.encode());
}

/// This device's alert choices, as kept.
final alertChoicesProvider = StreamProvider<AlertChoices>((ref) {
  final db = ref.watch(databaseProvider);
  return (db.select(db.settings)..where((s) => s.key.equals(kAlertKinds))).watchSingleOrNull().map((row) => AlertChoices.decode(row?.value));
});
