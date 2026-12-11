import 'package:convomail/app/alert_kinds.dart';
import 'package:convomail/app/mail_state.dart';
import 'package:convomail/app/settings.dart';
import 'package:convomail/mail/models.dart';
import 'package:convomail/mail/transport_factory.dart';
import 'package:convomail/platform/credential_store.dart';
import 'package:convomail/store/database.dart';
import 'package:convomail/store/helper_queries.dart';
import 'package:convomail/store/mail_queries.dart';
import 'package:convomail/store/people_queries.dart';
import 'package:convomail/store/settings_store.dart';
import 'package:convomail/sync/notification_center.dart';
import 'package:convomail/sync/pc_alerts.dart';
import 'package:convomail/sync/sync_engine.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_mail_transport.dart';
import 'support/test_db.dart';

/// Alerts on the PC: an email that needs you alerts at once, by itself,
/// with the sentence written for it; everything else from a person waits
/// for the hourly "Good To Know"; and each kind can be switched off or
/// made silent or minimized.
void main() {
  const me = RemoteAddress('me@example.com');
  late AppDatabase db;
  late FakeMailTransport imap;
  late Account account;
  late RecordingNotificationSink sink;
  late ProviderContainer container;
  late DateTime clock;

  String got(String address, String name, String subject, {required String id, required DateTime at}) {
    imap.folder('INBOX').add(RemoteMessageHeader(uid: 0, from: RemoteAddress(address, name), to: const [me], subject: subject, messageId: id, date: at));
    return id;
  }

  Future<void> sync() async {
    final syncer = AccountSyncer(db: db, transport: imap, account: account, credentials: () async => const MailCredentials(username: 'me@example.com', password: 'secret'));
    await syncer.syncOnce();
    await db.refreshDirtyRows();
  }

  Future<void> reading(String messageId, String line, {bool focus = false, String ask = '', bool know = false}) => db.applyingFromHelper(
      () => db.applyHelperItem('read', messageId, {'line': line, 'focus': focus, 'ask': ask, 'why': <String>[], 'answered': false, 'at': 1, 'know': know, 'thing': ''}, deleted: false));

  Future<void> opened(String messageId) => db.customStatement('UPDATE messages SET is_seen = 1 WHERE message_id = ?', [messageId]);

  /// Lets what was just stored reach whoever is listening.
  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  setUp(() async {
    db = testDatabase();
    imap = FakeMailTransport();
    account = await insertTestAccount(db);
    sink = RecordingNotificationSink();
    clock = DateTime.now();
    container = ProviderContainer(overrides: [
      settingsStoreProvider.overrideWith((ref) => InMemorySettingsStore()),
      databaseProvider.overrideWith((ref) => db),
      credentialStoreProvider.overrideWith((ref) => InMemoryCredentialStore()),
      transportFactoryProvider.overrideWith((ref) => () => imap),
      notificationSinkProvider.overrideWith((ref) => sink),
      pcAlertClockProvider.overrideWith((ref) => () => clock),
    ]);
    imap.folder('INBOX', role: FolderRole.inbox);
    imap.folder('Sent', role: FolderRole.sent);
    // People the user writes to, so their mail is from real people.
    for (final to in ['renee@booking.example', 'sam@band.example', 'dana@venue.example']) {
      imap.folder('Sent').add(RemoteMessageHeader(uid: 0, from: me, to: [RemoteAddress(to)], subject: 'Hello', messageId: '<to-$to>', date: clock.subtract(const Duration(days: 9))));
    }
    await sync();
    await db.setHelperConnected(true);
    await db.putSetting('helper.assistantOn', '1');
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  test('what stands until you say otherwise: Needs you, Good to know and OTP on; Deliveries, Travel and FYI off', () async {
    final c = await db.alertChoices();
    expect({for (final k in AlertKind.values) k.id: c.of(k).on}, {'needs': true, 'know': true, 'delivery': false, 'travel': false, 'fyi': false, 'code': true});
    expect(c.of(AlertKind.needs).mode, AlertMode.sound);
    // A choice is kept, and read back the same.
    await db.putAlertChoices(c.withChoice(AlertKind.travel, const AlertChoice(on: true, mode: AlertMode.min)).withChoice(AlertKind.needs, const AlertChoice(on: true, sound: 'win:Mail', soundName: 'Mail')));
    final again = await db.alertChoices();
    expect(again.of(AlertKind.travel).on, isTrue);
    expect(again.of(AlertKind.travel).mode, AlertMode.min);
    expect(again.of(AlertKind.needs).sound, 'win:Mail');
    expect(again.on, {'needs': true, 'know': true, 'delivery': false, 'travel': true, 'fyi': false, 'code': true});
  });

  test('an email that needs you alerts at once, one alert for each, with its sentence; a person\'s other mail does not alert by itself', () async {
    // Already there when Précis starts: never alerted.
    got('renee@booking.example', 'Renee Calloway', 'Old question', id: '<old@x>', at: clock.subtract(const Duration(hours: 5)));
    await sync();
    await reading('<old@x>', 'Renee asked about the old dates.', focus: true, ask: 'Answer Renee.');
    container.read(pcAlertsProvider).start(timer: false);
    container.listen(focusMailProvider, (_, _) {});
    await settle();
    expect(sink.shown, isEmpty);

    // Two arrive and the assistant says both need you; a third is only a friendly note.
    got('renee@booking.example', 'Renee Calloway', 'Charlotte', id: '<yes@x>', at: clock);
    got('sam@band.example', 'Sam Ortiz', 'Set list', id: '<set@x>', at: clock);
    got('dana@venue.example', 'Dana Pruitt', 'Thanks', id: '<thanks@x>', at: clock);
    await sync();
    await settle();
    expect(sink.shown, isEmpty, reason: 'nothing alerts for mail just because it came');
    await reading('<yes@x>', 'Renee needs your yes or no on Charlotte, March 14.', focus: true, ask: 'Say yes or no.');
    await reading('<set@x>', 'Sam needs the set list by Friday.', focus: true, ask: 'Send the set list.');
    await reading('<thanks@x>', 'Dana says thanks for the show.');
    await settle();
    expect(sink.shown, hasLength(2), reason: 'one alert for each, never bundled');
    final renee = sink.shown.firstWhere((n) => n.title == 'Renee Calloway');
    expect(renee.body, 'Renee needs your yes or no on Charlotte, March 14.', reason: 'the sentence written for that email');
    expect(renee.mid, '<yes@x>', reason: 'a click opens that email');
    expect(renee.page, isNull);
    expect(renee.kind, AlertKind.needs);
    expect(sink.shown.map((n) => n.title), contains('Sam Ortiz'));
    expect(sink.shown.map((n) => n.title), isNot(contains('Dana Pruitt')));

    // The same list again (anything else changed) alerts nothing twice.
    await opened('<thanks@x>');
    await settle();
    expect(sink.shown, hasLength(2));
  });

  test('a kind arrives the way you chose, and a kind that is off does not arrive', () async {
    await db.putAlertChoices((await db.alertChoices()).withChoice(AlertKind.needs, const AlertChoice(on: true, mode: AlertMode.silent)));
    container.read(pcAlertsProvider).start(timer: false);
    container.listen(focusMailProvider, (_, _) {});
    await settle();
    got('renee@booking.example', 'Renee Calloway', 'Charlotte', id: '<yes@x>', at: clock);
    await sync();
    await reading('<yes@x>', 'Renee needs your yes or no.', focus: true);
    await settle();
    expect(sink.shown.single.mode, AlertMode.silent);

    await db.putAlertChoices((await db.alertChoices()).withChoice(AlertKind.needs, const AlertChoice(on: false)));
    got('sam@band.example', 'Sam Ortiz', 'Set list', id: '<set@x>', at: clock);
    await sync();
    await reading('<set@x>', 'Sam needs the set list.', focus: true);
    await settle();
    expect(sink.shown, hasLength(1), reason: 'Needs you is switched off');

    // "Alerts on this PC" off: nothing at all.
    await db.putAlertChoices((await db.alertChoices()).withChoice(AlertKind.needs, const AlertChoice(on: true)));
    await container.read(settingsProvider.notifier).setNotificationsEnabled(false);
    got('dana@venue.example', 'Dana Pruitt', 'Hold', id: '<hold@x>', at: clock);
    await sync();
    await reading('<hold@x>', 'Dana needs the hold confirmed.', focus: true);
    await settle();
    expect(sink.shown, hasLength(1));

    // Back on, but the account is muted on this PC: still nothing.
    await container.read(settingsProvider.notifier).setNotificationsEnabled(true);
    await container.read(settingsProvider.notifier).setAccountMuted(account.id, true);
    got('renee@booking.example', 'Renee Calloway', 'One more', id: '<more@x>', at: clock);
    await sync();
    await reading('<more@x>', 'Renee needs one more answer.', focus: true);
    await settle();
    expect(sink.shown, hasLength(1));
  });

  test('"Good To Know" comes once, on the hour, 06:00 to 20:00, and counts only new unopened mail', () async {
    clock = DateTime(2026, 12, 11, 8, 30);
    final alerts = container.read(pcAlertsProvider)..start(timer: false);
    container.listen(focusMailProvider, (_, _) {});
    await settle();

    // Three from people, one of which needs you, and one notice the assistant marks worth knowing.
    got('renee@booking.example', 'Renee Calloway', 'Photos', id: '<photos@x>', at: DateTime(2026, 12, 11, 8, 40));
    got('sam@band.example', 'Sam Ortiz', 'Great night', id: '<night@x>', at: DateTime(2026, 12, 11, 8, 41));
    got('dana@venue.example', 'Dana Pruitt', 'Contract', id: '<contract@x>', at: DateTime(2026, 12, 11, 8, 42));
    await sync();
    await reading('<photos@x>', 'Renee sent the photos from Saturday.');
    await reading('<night@x>', 'Sam says it was a great night.');
    await reading('<contract@x>', 'Dana needs the contract signed.', focus: true, ask: 'Sign the contract.');
    await settle();
    sink.shown.clear();

    clock = DateTime(2026, 12, 11, 8, 59, 50);
    await alerts.tick();
    expect(sink.shown, isEmpty, reason: 'not before the hour');

    clock = DateTime(2026, 12, 11, 9, 0, 10);
    await alerts.tick();
    expect(sink.shown, hasLength(1));
    expect(sink.shown.single.title, 'Good To Know');
    expect(sink.shown.single.body, 'You have 2 new emails', reason: 'the one that needs you is not counted here');
    expect(sink.shown.single.page, 'today', reason: 'a click opens the Précis page');
    expect(sink.shown.single.kind, AlertKind.know);

    // The same hour again: nothing. The next hour with nothing new: nothing.
    clock = DateTime(2026, 12, 11, 9, 0, 40);
    await alerts.tick();
    clock = DateTime(2026, 12, 11, 10, 0, 5);
    await alerts.tick();
    expect(sink.shown, hasLength(1));

    // One new and opened before the hour, one new and unopened: "1 new email".
    got('renee@booking.example', 'Renee Calloway', 'More photos', id: '<more@x>', at: DateTime(2026, 12, 11, 10, 20));
    got('sam@band.example', 'Sam Ortiz', 'Thanks', id: '<thanks@x>', at: DateTime(2026, 12, 11, 10, 25));
    await sync();
    await reading('<more@x>', 'Renee sent more photos.');
    await reading('<thanks@x>', 'Sam says thanks.');
    await opened('<more@x>');
    clock = DateTime(2026, 12, 11, 11, 0, 5);
    await alerts.tick();
    expect(sink.shown, hasLength(2));
    expect(sink.shown.last.body, 'You have 1 new email');

    // All opened: no alert that hour.
    got('dana@venue.example', 'Dana Pruitt', 'Parking', id: '<parking@x>', at: DateTime(2026, 12, 11, 11, 30));
    await sync();
    await reading('<parking@x>', 'Dana says parking is behind the venue.');
    await opened('<parking@x>');
    clock = DateTime(2026, 12, 11, 12, 0, 5);
    await alerts.tick();
    expect(sink.shown, hasLength(2));

    // After 20:00 nothing is said; 06:00 the next morning counts the evening's mail.
    clock = DateTime(2026, 12, 11, 20, 0, 5);
    await alerts.tick();
    got('sam@band.example', 'Sam Ortiz', 'Late idea', id: '<late@x>', at: DateTime(2026, 12, 11, 20, 30));
    await sync();
    await reading('<late@x>', 'Sam has an idea for the encore.');
    clock = DateTime(2026, 12, 11, 21, 0, 5);
    await alerts.tick();
    clock = DateTime(2026, 12, 12, 5, 0, 5);
    await alerts.tick();
    expect(sink.shown, hasLength(2), reason: '21:00 and 05:00 are outside the hours');
    clock = DateTime(2026, 12, 12, 6, 0, 5);
    await alerts.tick();
    expect(sink.shown, hasLength(3));
    expect(sink.shown.last.body, 'You have 1 new email');

    // Switched off: counted, not said.
    await db.putAlertChoices((await db.alertChoices()).withChoice(AlertKind.know, const AlertChoice(on: false)));
    got('renee@booking.example', 'Renee Calloway', 'Morning', id: '<morning@x>', at: DateTime(2026, 12, 12, 6, 30));
    await sync();
    await reading('<morning@x>', 'Renee says good morning.');
    clock = DateTime(2026, 12, 12, 7, 0, 5);
    await alerts.tick();
    expect(sink.shown, hasLength(3));
  });

  test('an email put off with "Later" comes back when its time is up, unless it was answered since', () async {
    final weeksAgo = clock.subtract(const Duration(days: 30));
    got('renee@booking.example', 'Renee Calloway', 'Dates', id: '<answered@x>', at: weeksAgo);
    got('sam@band.example', 'Sam Ortiz', 'Poster', id: '<waiting@x>', at: weeksAgo);
    got('dana@venue.example', 'Dana Pruitt', 'Parking', id: '<replied@x>', at: weeksAgo);
    await sync();
    Future<int> id(String mid) async => (await (db.select(db.messages)..where((m) => m.messageId.equals(mid))).getSingle()).id;
    final past = clock.subtract(const Duration(days: 20));
    for (final mid in ['<answered@x>', '<waiting@x>', '<replied@x>']) {
      await db.setLaterUntil(await id(mid), past);
    }
    // Renee's needed an answer and got one; Sam's is still waiting; Dana's was replied to from the mail itself.
    await db.applyingFromHelper(() => db.applyHelperItem('read', '<answered@x>', {'line': 'Renee asked for dates.', 'focus': true, 'ask': 'Send dates.', 'why': <String>[], 'answered': true, 'at': 1, 'know': false, 'thing': ''}, deleted: false));
    await reading('<waiting@x>', 'Sam sent the poster.');
    await reading('<replied@x>', 'Dana asked about parking.');
    await db.customStatement("UPDATE messages SET is_answered = 1 WHERE message_id = '<replied@x>'");
    final list = await db.watchGoodToKnow(since: clock.subtract(const Duration(hours: 2))).first;
    expect([for (final i in list) i.messageId], ['<waiting@x>'], reason: 'the two that were answered do not come back');
  });

  test('Good to know on the page is every email from a real person, whatever the assistant said of it', () async {
    got('renee@booking.example', 'Renee Calloway', 'Photos', id: '<photos@x>', at: clock.subtract(const Duration(minutes: 30)));
    got('sam@band.example', 'Sam Ortiz', 'Contract', id: '<contract@x>', at: clock.subtract(const Duration(minutes: 20)));
    got('dana@venue.example', 'Dana Pruitt', 'Not read yet', id: '<unread@x>', at: clock.subtract(const Duration(minutes: 10)));
    await sync();
    await reading('<photos@x>', 'Renee sent the photos from Saturday.');
    await reading('<contract@x>', 'Sam needs the contract signed.', focus: true, ask: 'Sign it.');
    final list = await db.watchGoodToKnow(since: clock.subtract(const Duration(hours: 2))).first;
    expect([for (final i in list) i.messageId], ['<unread@x>', '<photos@x>'], reason: 'the friendly note and the one not read yet; not the one that needs you');
    expect(list.last.reading!.know, isFalse, reason: 'the assistant did not call it worth knowing; it is from a person, so it is here');
    expect(list.first.line, 'Not read yet', reason: 'with no sentence yet, its subject');
  });
}
