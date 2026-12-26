import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:convomail/app/destinations.dart';
import 'package:convomail/app/layout.dart';
import 'package:convomail/app/onboarding.dart';
import 'package:convomail/domain/timely_extractor.dart';
import 'package:convomail/helper/helper_sync.dart';
import 'package:convomail/mail/models.dart';
import 'package:convomail/mail/transport_factory.dart';
import 'package:convomail/main.dart';
import 'package:convomail/platform/credential_store.dart';
import 'package:convomail/platform/windows_look.dart';
import 'package:convomail/store/database.dart' hide ClassificationRule;
import 'package:convomail/store/helper_queries.dart';
import 'package:convomail/store/people_queries.dart';
import 'package:convomail/store/settings_store.dart';
import 'package:convomail/store/timely_queries.dart';
import 'package:convomail/sync/calendar_sync.dart';
import 'package:convomail/sync/sync_engine.dart';
import 'package:convomail/ui/screens/chats/html_body_view.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_helper.dart';
import 'support/fake_mail_transport.dart';
import 'support/test_db.dart';

/// Draws the Précis page, with made-up mail, to pictures: at a phone's size
/// with the text set to 130%, and at a PC's. Not a check: it runs only when
/// PRECIS_LOOK names a folder for the pictures, so the page can be looked at
/// without opening the app.
///
///   PRECIS_LOOK=C:\some\folder flutter test test/look_test.dart
void main() {
  final out = Platform.environment['PRECIS_LOOK'];
  const me = RemoteAddress('me@example.com');
  const brief = BulkSignals(listUnsubscribe: true, listId: true, listIdValue: 'brief.dailybrief.com');
  late AppDatabase db;
  late FakeMailTransport imap;
  late Account account;

  DateTime ago({int days = 0, int hours = 0}) => DateTime.now().subtract(Duration(days: days, hours: hours));
  int secs(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;
  void got(String address, String name, String subject, {required String id, BulkSignals signals = BulkSignals.none, DateTime? at}) =>
      imap.folder('INBOX').add(RemoteMessageHeader(uid: 0, from: RemoteAddress(address, name), to: const [me], subject: subject, messageId: id, date: at ?? ago(hours: 3), signals: signals));
  Future<void> says(String kind, String key, Map<String, Object?> data) => db.applyingFromHelper(() => db.applyHelperItem(kind, key, data, deleted: false));
  Future<Message> message(String messageId) async => (await (db.select(db.messages)..where((m) => m.messageId.equals(messageId))).get()).first;

  Future<void> fonts() async {
    final flutter = File(Platform.resolvedExecutable).parent.path;
    // .../bin/cache/artifacts/engine/windows-x64 -> .../bin/cache/artifacts/material_fonts
    final dir = Directory('$flutter/../../material_fonts');
    Future<ByteData> bytes(String path) async => ByteData.view((await File(path).readAsBytes()).buffer);
    final roboto = FontLoader('Roboto');
    for (final f in ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf', 'roboto-light.ttf']) {
      roboto.addFont(bytes('${dir.path}/$f'));
    }
    await roboto.load();
    await (FontLoader('MaterialIcons')..addFont(bytes('${dir.path}/materialicons-regular.otf'))).load();
    // The phone's own: Google Sans and Google's outlined pictures.
    final sans = FontLoader('Google Sans')
      ..addFont(bytes('assets/fonts/GoogleSans.ttf'))
      ..addFont(bytes('assets/fonts/GoogleSans-Italic.ttf'));
    await sans.load();
    await (FontLoader('MaterialSymbolsOutlined')..addFont(bytes('assets/fonts/MaterialSymbolsOutlined.ttf'))).load();
    final segoe = File(r'C:\Windows\Fonts\SegUIVar.ttf');
    if (segoe.existsSync()) {
      await (FontLoader('Segoe UI Variable Text')..addFont(bytes(segoe.path))).load();
    }
  }

  /// Fills the page. [close]: the first flight leaves tomorrow (drawn large)
  /// and is delayed; otherwise it leaves in three days (a pass).
  Future<void> fill({required bool close, bool delayed = false}) async {
    db = testDatabase();
    imap = FakeMailTransport();
    account = await insertTestAccount(db);
    await db.into(db.identities).insert(IdentitiesCompanion.insert(accountId: account.id, email: 'me@example.com', name: const Value('Clay Example'), isDefault: const Value(true)));
    imap.folder('INBOX', role: FolderRole.inbox);
    imap.folder('Sent', role: FolderRole.sent);
    imap.folder('Sent').add(RemoteMessageHeader(uid: 0, from: me, to: const [RemoteAddress('renee@booking.example')], subject: 'Spring dates', messageId: '<mine@example.com>', date: ago(days: 3)));
    got('renee@booking.example', 'Renee Calloway', 'Re: Spring dates', id: '<renee@x>', at: ago(hours: 2));
    got('alerts@bank.example', 'First Citizens Bank', 'Your automatic payment did not go through', id: '<bank@x>', at: ago(days: 2));
    got('ship@fi.example', 'Google Fi Wireless', 'Your order has shipped', id: '<fi-ship@x>', signals: brief, at: ago(hours: 6));
    got('ship@amazon.example', 'Amazon', 'Delivered: your package', id: '<amz@x>', signals: brief, at: ago(hours: 1));
    got('bill@boost.example', 'Boost Mobile', 'Your bill is ready', id: '<boost@x>', signals: brief, at: ago(hours: 7));
    got('bill@fi.example', 'Google Fi', 'Your statement', id: '<fi-bill@x>', signals: brief, at: ago(hours: 8));
    got('no-reply@login.example', 'Hostinger', 'Your sign-in code', id: '<code@x>', signals: brief, at: ago());
    got('aa@aa.example', 'American Airlines', 'Your trip confirmation', id: '<aa@x>', signals: brief, at: ago(hours: 9));
    final syncer = AccountSyncer(db: db, transport: imap, account: account, credentials: () async => const MailCredentials(username: 'me@example.com', password: 'secret'));
    await syncer.syncOnce();
    await db.refreshDirtyRows();
    await db.setHelperConnected(true);
    await db.putSetting('helper.assistantOn', '1');
    for (final id in ['<fi-ship@x>', '<amz@x>', '<boost@x>', '<fi-bill@x>', '<code@x>', '<aa@x>']) {
      await says('sort', id, {'cls': 'feeds', 'cat': 'Notification', 'pile': 'feed'});
    }
    await says('read', '<renee@x>', {'line': 'Renee needs your yes or no on Charlotte, March 14.', 'focus': true, 'ask': 'Say yes or no to the Charlotte date.', 'due': secs(DateTime.now().add(const Duration(days: 1))), 'why': ['It asks you for a yes or no.'], 'answered': false, 'at': 1});
    await says('read', '<bank@x>', {'line': 'A payment failed.', 'focus': true, 'ask': 'Update the card on file.', 'due': null, 'why': ['A payment failed.'], 'answered': false, 'at': 1});
    await says('read', '<fi-ship@x>', {'line': 'Your SIM kit is on its way.', 'focus': false, 'ask': '', 'due': null, 'why': <String>[], 'answered': false, 'at': 1, 'thing': 'Google Fi Data Only SIM Kit'});
    await says('read', '<amz@x>', {'line': 'Your hard case was delivered.', 'focus': false, 'ask': '', 'due': null, 'why': <String>[], 'answered': false, 'at': 1, 'thing': 'Hard case and more'});
    final now = DateTime.now();
    await db.upsertTimely(await message('<fi-ship@x>'), [TimelyFact(type: TimelyType.delivery, dedupeKey: 'parcel:1', title: 'Google Fi Wireless', detail: 'FedEx', startsAt: DateTime(now.year, now.month, now.day + 1), actionUrl: 'https://example.com/track', actionLabel: 'Track')], ago(hours: 6));
    await db.upsertTimely(await message('<amz@x>'), [const TimelyFact(type: TimelyType.delivery, dedupeKey: 'parcel:2', title: 'Amazon', detail: 'UPS', status: 'delivered')], ago(hours: 1));
    await db.upsertTimely(await message('<boost@x>'), [TimelyFact(type: TimelyType.bill, dedupeKey: 'bill:1', title: 'Boost Mobile', detail: r'$16.58 due', startsAt: DateTime(now.year, now.month, now.day + 2))], ago(hours: 7));
    await db.upsertTimely(await message('<fi-bill@x>'), [TimelyFact(type: TimelyType.bill, dedupeKey: 'bill:2', title: 'Google Fi', detail: r'$183.49 due', startsAt: DateTime(now.year, now.month, now.day + 3), actionUrl: 'https://example.com/pay', actionLabel: 'Pay')], ago(hours: 8));
    await db.upsertTimely(await message('<code@x>'), [const TimelyFact(type: TimelyType.code, dedupeKey: 'code:1', title: 'Hostinger', code: '482913')], now);
    final leaves = close ? now.add(const Duration(hours: 20)) : now.add(const Duration(days: 3));
    Map<String, Object?> leg(String number, String fc, String fcity, String tc, String tcity, DateTime dep, {String state = 'confirmed', String wasDep = '', String wasArr = '', String dep0 = '2026-11-16T19:57', String arr0 = '2026-11-16T22:00'}) => {
          'mode': 'flight', 'carrier': 'American Airlines', 'number': number, 'fc': fc, 'fcity': fcity, 'tc': tc, 'tcity': tcity,
          'dep': dep0, 'arr': arr0, 'dep_at': secs(dep), 'arr_at': secs(dep.add(const Duration(hours: 2, minutes: 3))), 'loc': 'HEYLVT',
          'state': state, 'news_at': 0, 'was_dep': wasDep, 'was_arr': wasArr, 'checkin': '', 'mid': '<aa@x>', 'missing': <String>[],
        };
    await says('leg', 'AA4704|2026-11-16|RDU|LGA', delayed ? leg('AA4704', 'RDU', 'Raleigh/Durham', 'LGA', 'New York LaGuardia', leaves, state: 'delayed', wasDep: '2026-11-16T19:57', wasArr: '2026-11-16T22:00', dep0: '2026-11-16T21:10', arr0: '2026-11-16T23:15') : leg('AA4704', 'RDU', 'Raleigh/Durham', 'LGA', 'New York LaGuardia', leaves));
    await says('leg', 'AA1187|2026-11-18|LGA|RDU', leg('AA1187', 'LGA', 'New York LaGuardia', 'RDU', 'Raleigh/Durham', leaves.add(const Duration(days: 2)), dep0: '2026-11-18T08:15', arr0: '2026-11-18T10:04'));
    final start = leaves.add(const Duration(hours: 4));
    await says('booking', 'car_service|cr-5521', {
      'type': 'car_service', 'name': 'Carey', 'starts': '2026-11-16T23:30', 'ends': '', 'start_at': secs(start), 'end_at': null,
      'place': 'LGA Terminal B', 'to': 'The Ludlow', 'address': '', 'conf': 'CR-5521', 'phone': '800-555-0199', 'person': 'Luis M.', 'party': '', 'state': 'confirmed', 'news_at': 0, 'mid': '<aa@x>',
    });
    await says('booking', 'hotel|88412207', {
      'type': 'hotel', 'name': 'The Ludlow', 'starts': '2026-11-16T15:00', 'ends': '2026-11-18T11:00', 'start_at': secs(start), 'end_at': secs(start.add(const Duration(days: 2))),
      'place': 'New York', 'to': '', 'address': '180 Ludlow St', 'conf': '88412207', 'phone': '', 'person': '', 'party': '', 'state': 'confirmed', 'news_at': 0, 'mid': '<aa@x>',
    });
    await says('day', 'today', {'text': 'Renee needs your yes or no on Charlotte by tomorrow, and the bank payment failed. Your hard case was delivered today, and you fly to New York on Monday at 7:57 PM.', 'at': secs(now) - 600, 'after': 4});
    await db.putSetting(CalendarSync.calendarsKey, jsonEncode([const GoogleCalendarInfo(id: 'work', name: 'Work', color: 0xFF4285F4, writable: true, primary: true).toJson()]));
    if (close) {
      await db.into(db.plannerEvents).insert(PlannerEventsCompanion.insert(title: 'Call with the label', kind: 'google', startAt: Value(DateTime(now.year, now.month, now.day, 15, 30)), endAt: Value(DateTime(now.year, now.month, now.day, 16))));
      await db.into(db.plannerEvents).insert(PlannerEventsCompanion.insert(title: 'Car to RDU', kind: 'google', startAt: Value(DateTime(now.year, now.month, now.day, 17, 30)), endAt: Value(DateTime(now.year, now.month, now.day, 18))));
    }
    await db.delete(db.helperOutbox).go();
    await db.refreshDirtyRows();
  }

  Future<void> shoot(WidgetTester tester, String name, {required Size size, required bool phone, double textScale = 1, Destination opensOn = Destination.today, Future<void> Function(ProviderContainer c)? then, bool light = false, bool firstStart = false, WinLook? win}) async {
    // A PC page is drawn at its real size; a phone page at twice it.
    final double ratio = win != null ? 1 : 2;
    tester.view.physicalSize = size * ratio;
    tester.view.devicePixelRatio = ratio;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(db.close);
    final store = InMemorySettingsStore();
    await store.putSetting('appearance.themeMode', light ? 'light' : 'dark');
    final c = ProviderContainer(
      overrides: [
        settingsStoreProvider.overrideWith((ref) => store),
        databaseProvider.overrideWith((ref) => db),
        credentialStoreProvider.overrideWith((ref) => InMemoryCredentialStore()),
        transportFactoryProvider.overrideWith((ref) => () => imap),
        helperHttpProvider.overrideWith((ref) => FakeHelper().call),
        htmlRendererProvider.overrideWith((ref) => (context, html, {maxHeight = 1200}) => PlainHtmlFallback(html: html)),
        destinationProvider.overrideWith(() => DestinationNotifier(initial: opensOn)),
        forceCompactProvider.overrideWith((ref) => phone ? true : null),
        isTouchDeviceProvider.overrideWith((ref) => phone),
        if (firstStart) showOnboardingProvider.overrideWith((ref) => true),
        if (win != null) winLookProvider.overrideWith(() => WinLookNotifier(initial: win)),
      ],
    );
    addTearDown(c.dispose);
    final key = GlobalKey();
    // The PC's window is see-through in places: a made-up desktop, already
    // blurred, stands behind it.
    const desktop = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF1F4FCF), Color(0xFF7A2E8E), Color(0xFFE0621A), Color(0xFF16897E)], stops: [0, 0.45, 0.75, 1]),
      ),
      child: SizedBox.expand(),
    );
    await tester.pumpWidget(RepaintBoundary(
      key: key,
      child: Stack(textDirection: TextDirection.ltr, fit: StackFit.expand, children: [if (win != null) desktop, UncontrolledProviderScope(container: c, child: const PrecisApp(startSync: false))]),
    ));
    await tester.pumpAndSettle();
    if (then != null) {
      await then(c);
      await tester.pumpAndSettle();
    }
    await tester.runAsync(() async {
      final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: ratio);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$out/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
    final overflow = tester.takeException();
    // ignore: avoid_print
    print('LOOK $name: ${overflow == null ? 'drawn, nothing runs off an edge' : 'PROBLEM: $overflow'}');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 50));
  }

  group('the page, drawn to pictures', skip: out == null ? 'set PRECIS_LOOK to a folder to draw the pictures' : false, () {
    testWidgets('phone, text at 130%, a flight three days off', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await tester.runAsync(fonts);
      await tester.runAsync(() => fill(close: false));
      await shoot(tester, 'phone-pass', size: const Size(412, 2500), phone: true, textScale: 1.3);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('phone, text at 130%, the first screen only', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await tester.runAsync(fonts);
      await tester.runAsync(() => fill(close: false));
      await shoot(tester, 'phone-first-screen', size: const Size(412, 915), phone: true, textScale: 1.3);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('phone, text at 130%, a delayed flight tomorrow and a busy calendar', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await tester.runAsync(fonts);
      await tester.runAsync(() => fill(close: true, delayed: true));
      await shoot(tester, 'phone-large-delayed', size: const Size(412, 2900), phone: true, textScale: 1.3);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('phone, text at 130%, a day with nothing', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await tester.runAsync(fonts);
      await tester.runAsync(() async {
        db = testDatabase();
        imap = FakeMailTransport();
        account = await insertTestAccount(db);
        await db.putSetting(CalendarSync.calendarsKey, jsonEncode([const GoogleCalendarInfo(id: 'work', name: 'Work', color: 0xFF4285F4, writable: true, primary: true).toJson()]));
      });
      await shoot(tester, 'phone-quiet', size: const Size(412, 915), phone: true, textScale: 1.3);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('phone: first start', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await tester.runAsync(fonts);
      await tester.runAsync(() async {
        db = testDatabase();
        imap = FakeMailTransport();
      });
      await shoot(tester, 'phone-first-start', size: const Size(412, 915), phone: true, textScale: 1.3, firstStart: true);
      debugDefaultTargetPlatformOverride = null;
    });

    // The other phone pages, one picture each.
    Future<void> page(WidgetTester tester, String name, Destination opensOn, {Future<void> Function(ProviderContainer c)? then, double height = 915, bool light = false}) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await tester.runAsync(fonts);
      await tester.runAsync(() => fill(close: false));
      await shoot(tester, name, size: Size(412, height), phone: true, textScale: 1.3, opensOn: opensOn, then: then, light: light);
      debugDefaultTargetPlatformOverride = null;
    }

    Future<void> tap(WidgetTester tester, Finder f) async {
      await tester.tap(f.first);
      await tester.pumpAndSettle();
    }

    testWidgets('phone: the Précis page in the light theme', (tester) async => page(tester, 'phone-light', Destination.today, light: true));
    testWidgets('phone: the side menu', (tester) async => page(tester, 'phone-menu', Destination.today, then: (_) => tap(tester, find.byKey(const ValueKey('compact-menu')))));
    testWidgets('phone: Focus', (tester) async => page(tester, 'phone-focus', Destination.focus));
    testWidgets('phone: Chats', (tester) async => page(tester, 'phone-chats', Destination.chats));
    testWidgets('phone: Chats with its filters', (tester) async => page(tester, 'phone-chats-filters', Destination.chats, then: (_) => tap(tester, find.byKey(const ValueKey('filter-menu')))));
    testWidgets('phone: Chats with a row picked', (tester) async => page(tester, 'phone-chats-picked', Destination.chats, then: (_) => tap(tester, find.byKey(const ValueKey('row-pick-c:renee@booking.example')))));
    testWidgets('phone: search', (tester) async => page(tester, 'phone-search', Destination.chats, then: (_) async {
          await tap(tester, find.byKey(const ValueKey('compact-search')));
          await tester.enterText(find.byKey(const ValueKey('top-search')), 'spring');
          await tester.pump(const Duration(milliseconds: 600));
        }));
    testWidgets('phone: Feed', (tester) async => page(tester, 'phone-feed', Destination.feed));
    testWidgets('phone: Noise', (tester) async => page(tester, 'phone-noise', Destination.noise));
    testWidgets('phone: Attachments', (tester) async => page(tester, 'phone-attachments', Destination.attachments));
    testWidgets('phone: a conversation', (tester) async => page(tester, 'phone-conversation', Destination.chats, then: (_) => tap(tester, find.text('Renee Calloway'))));
    testWidgets('phone: an open email', (tester) async => page(tester, 'phone-email', Destination.focus, then: (_) => tap(tester, find.text('Say yes or no to the Charlotte date.'))));
    testWidgets('phone: writing', (tester) async => page(tester, 'phone-compose', Destination.chats, then: (_) => tap(tester, find.byKey(const ValueKey('compact-compose')))));
    testWidgets('phone: a reply, with the format bar', (tester) async => page(tester, 'phone-reply', Destination.focus, then: (_) async {
          await tap(tester, find.text('Say yes or no to the Charlotte date.'));
          await tap(tester, find.byKey(const ValueKey('mail-reply')));
          await tap(tester, find.byKey(const ValueKey('compose-more')));
          await tap(tester, find.byKey(const ValueKey('compose-formatting')));
        }));
    testWidgets('phone: the menu while writing', (tester) async => page(tester, 'phone-compose-menu', Destination.focus, then: (_) async {
          await tap(tester, find.text('Say yes or no to the Charlotte date.'));
          await tap(tester, find.byKey(const ValueKey('mail-reply-all')));
          await tap(tester, find.byKey(const ValueKey('compose-more')));
        }));
    testWidgets('phone: Settings', (tester) async => page(tester, 'phone-settings', Destination.settings));
    testWidgets('phone: Settings, accounts', (tester) async => page(tester, 'phone-set-accounts', Destination.settings, then: (_) => tap(tester, find.byKey(const ValueKey('settings-row-accounts')))));
    testWidgets('phone: Settings, devices', (tester) async => page(tester, 'phone-set-devices', Destination.settings, then: (_) => tap(tester, find.byKey(const ValueKey('settings-row-devices')))));
    testWidgets('phone: Settings, assistant', (tester) async => page(tester, 'phone-set-assistant', Destination.settings, then: (_) => tap(tester, find.byKey(const ValueKey('settings-row-assistant')))));
    testWidgets('phone: Settings, appearance', (tester) async => page(tester, 'phone-set-appearance', Destination.settings, then: (_) => tap(tester, find.byKey(const ValueKey('settings-row-appearance')))));
    testWidgets('phone: Settings, todayPage', (tester) async => page(tester, 'phone-set-todayPage', Destination.settings, then: (_) => tap(tester, find.byKey(const ValueKey('settings-row-todayPage')))));
    testWidgets('phone: Settings, notifications', (tester) async => page(tester, 'phone-set-notifications', Destination.settings, then: (_) => tap(tester, find.byKey(const ValueKey('settings-row-notifications')))));
    testWidgets('phone: Settings, privacy', (tester) async => page(tester, 'phone-set-privacy', Destination.settings, then: (_) => tap(tester, find.byKey(const ValueKey('settings-row-privacy')))));
    testWidgets('phone: Settings, peopleGroups', (tester) async => page(tester, 'phone-set-peopleGroups', Destination.settings, then: (_) => tap(tester, find.byKey(const ValueKey('settings-row-peopleGroups')))));
    testWidgets('phone: Settings, feeds', (tester) async => page(tester, 'phone-set-feeds', Destination.settings, then: (_) => tap(tester, find.byKey(const ValueKey('settings-row-feeds')))));
    testWidgets('phone: Settings, contacts', (tester) async => page(tester, 'phone-set-contacts', Destination.settings, then: (_) => tap(tester, find.byKey(const ValueKey('settings-row-contacts')))));
    testWidgets('phone: Settings, calendar', (tester) async => page(tester, 'phone-set-calendar', Destination.settings, then: (_) => tap(tester, find.byKey(const ValueKey('settings-row-calendar')))));
    testWidgets('phone: Settings, about', (tester) async => page(tester, 'phone-set-about', Destination.settings, then: (_) async {
          await tester.drag(find.byKey(const PageStorageKey('settings-list')), const Offset(0, -400));
          await tester.pumpAndSettle();
          await tap(tester, find.byKey(const ValueKey('settings-row-about')));
        }));

    // The PC, as this PC has Windows set: dark, an orange accent, and
    // "Transparency effects" on.
    const orange = WinLook(accent: Color(0xFFF7630C), accentOnDark: Color(0xFFFF9A57), accentOnLight: Color(0xFFC7500A), transparency: true);
    Future<void> pc(WidgetTester tester, String name, Destination opensOn, {Future<void> Function(ProviderContainer c)? then, bool light = false, WinLook win = orange, Size size = const Size(1440, 900), bool firstStart = false}) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      // Real shadows, as the window draws them.
      debugDisableShadows = false;
      await tester.runAsync(fonts);
      if (firstStart) {
        await tester.runAsync(() async {
          db = testDatabase();
          imap = FakeMailTransport();
        });
      } else {
        await tester.runAsync(() => fill(close: false));
      }
      await shoot(tester, name, size: size, phone: false, opensOn: opensOn, then: then, light: light, win: win, firstStart: firstStart);
      debugDisableShadows = true;
      debugDefaultTargetPlatformOverride = null;
    }

    testWidgets('pc: the Précis page', (tester) async => pc(tester, 'pc-precis', Destination.today));
    testWidgets('pc: the Précis page, light', (tester) async => pc(tester, 'pc-precis-light', Destination.today, light: true));
    testWidgets('pc: Focus', (tester) async => pc(tester, 'pc-focus', Destination.focus));
    testWidgets('pc: Focus, an open email', (tester) async => pc(tester, 'pc-focus-open', Destination.focus, then: (_) => tap(tester, find.text('Say yes or no to the Charlotte date.'))));
    testWidgets('pc: Chats', (tester) async => pc(tester, 'pc-chats', Destination.chats));
    testWidgets('pc: a conversation', (tester) async => pc(tester, 'pc-conversation', Destination.chats, then: (_) => tap(tester, find.text('Renee Calloway'))));
    testWidgets('pc: Feed', (tester) async => pc(tester, 'pc-feed', Destination.feed));
    testWidgets('pc: Noise', (tester) async => pc(tester, 'pc-noise', Destination.noise));
    testWidgets('pc: Attachments', (tester) async => pc(tester, 'pc-attachments', Destination.attachments));
    testWidgets('pc: Settings', (tester) async => pc(tester, 'pc-settings', Destination.settings));
    testWidgets('pc: writing', (tester) async => pc(tester, 'pc-compose', Destination.focus, then: (_) async {
          await tap(tester, find.text('Say yes or no to the Charlotte date.'));
          await tap(tester, find.byKey(const ValueKey('pc-compose')));
        }));
    testWidgets('pc: writing, large', (tester) async => pc(tester, 'pc-compose-large', Destination.focus, then: (_) async {
          await tap(tester, find.byKey(const ValueKey('pc-compose')));
          await tap(tester, find.byKey(const ValueKey('compose-large')));
        }));
    testWidgets('pc: writing, folded', (tester) async => pc(tester, 'pc-compose-folded', Destination.focus, then: (_) async {
          await tap(tester, find.byKey(const ValueKey('pc-compose')));
          await tap(tester, find.byKey(const ValueKey('compose-fold')));
        }));
    testWidgets('pc: a reply', (tester) async => pc(tester, 'pc-reply', Destination.focus, then: (_) async {
          await tap(tester, find.text('Say yes or no to the Charlotte date.'));
          await tap(tester, find.byKey(const ValueKey('mail-reply')));
          await tap(tester, find.byKey(const ValueKey('compose-formatting')));
        }));
    testWidgets('pc: a reply in a conversation', (tester) async => pc(tester, 'pc-conversation-reply', Destination.chats, then: (_) async {
          await tap(tester, find.text('Renee Calloway'));
          await tap(tester, find.text('Re: Spring dates').last);
        }));
    testWidgets('pc: first start', (tester) async => pc(tester, 'pc-first-start', Destination.today, firstStart: true));
    testWidgets('pc: first start, joining', (tester) async => pc(tester, 'pc-first-start-join', Destination.today, firstStart: true, then: (_) => tap(tester, find.byKey(const ValueKey('onboarding-join')))));
    testWidgets('pc: Chats, filters', (tester) async => pc(tester, 'pc-chats-filters', Destination.chats, then: (_) => tap(tester, find.byKey(const ValueKey('filter-menu')))));
    testWidgets('pc: Chats, right-click a person', (tester) async => pc(tester, 'pc-chats-menu', Destination.chats, then: (_) async {
          await tester.tap(find.text('Renee Calloway').first, buttons: kSecondaryButton);
          await tester.pumpAndSettle();
        }));
    testWidgets('pc: Focus, right-click a line', (tester) async => pc(tester, 'pc-focus-menu', Destination.focus, then: (_) async {
          await tester.tap(find.text('Say yes or no to the Charlotte date.').first, buttons: kSecondaryButton);
          await tester.pumpAndSettle();
        }));
    testWidgets('pc: a reply, its three dots', (tester) async => pc(tester, 'pc-reply-more', Destination.focus, then: (_) async {
          await tap(tester, find.text('Say yes or no to the Charlotte date.'));
          await tap(tester, find.byKey(const ValueKey('mail-reply-all')));
          await tap(tester, find.byKey(const ValueKey('compose-more')));
        }));
    testWidgets('pc: the search options', (tester) async => pc(tester, 'pc-search-options', Destination.focus, then: (_) => tap(tester, find.byKey(const ValueKey('pc-search-options')))));
    testWidgets('pc: the left side folded', (tester) async => pc(tester, 'pc-folded', Destination.focus, then: (_) => tap(tester, find.byKey(const ValueKey('pc-fold')))));
    testWidgets('pc: a narrow window', (tester) async => pc(tester, 'pc-narrow', Destination.focus, size: const Size(760, 900)));
    testWidgets('pc: a narrow window, an open email', (tester) async => pc(tester, 'pc-narrow-open', Destination.focus, size: const Size(760, 900), then: (_) => tap(tester, find.text('Say yes or no to the Charlotte date.'))));
    testWidgets('pc: search, as you type', (tester) async => pc(tester, 'pc-search-typing', Destination.focus, then: (_) async {
          await tap(tester, find.byKey(const ValueKey('pc-search-field')));
          await tester.enterText(find.byKey(const ValueKey('pc-search-field')), 'ren');
          await tester.pump(const Duration(milliseconds: 600));
        }));
    testWidgets('pc: search results', (tester) async => pc(tester, 'pc-search', Destination.focus, then: (_) async {
          await tap(tester, find.byKey(const ValueKey('pc-search-field')));
          await tester.enterText(find.byKey(const ValueKey('pc-search-field')), 'spring');
          await tester.testTextInput.receiveAction(TextInputAction.search);
          await tester.pump(const Duration(milliseconds: 600));
        }));
    testWidgets('pc: a person picked from the search bar', (tester) async => pc(tester, 'pc-search-person', Destination.focus, then: (_) async {
          await tap(tester, find.byKey(const ValueKey('pc-search-field')));
          await tester.enterText(find.byKey(const ValueKey('pc-search-field')), 'renee');
          await tester.pump(const Duration(milliseconds: 600));
          await tester.testTextInput.receiveAction(TextInputAction.search);
          await tester.pump(const Duration(milliseconds: 600));
        }));
    testWidgets('pc: Chats, light', (tester) async => pc(tester, 'pc-chats-light', Destination.chats, light: true, then: (_) => tap(tester, find.text('Renee Calloway'))));
    testWidgets('pc: Sent', (tester) async => pc(tester, 'pc-sent', Destination.focus, then: (_) => tap(tester, find.byKey(const ValueKey('side-sent')))));
    testWidgets('pc: Done', (tester) async => pc(tester, 'pc-done', Destination.focus, then: (_) => tap(tester, find.byKey(const ValueKey('side-done')))));
    for (final part in ['devices', 'assistant', 'appearance', 'todayPage', 'notifications', 'privacy', 'peopleGroups', 'feeds', 'contacts', 'calendar', 'keyboard', 'defaultApp', 'about']) {
      testWidgets('pc: Settings, $part', (tester) async => pc(tester, 'pc-set-$part', Destination.settings, then: (_) => tap(tester, find.byKey(ValueKey('settings-row-$part')))));
    }
    testWidgets('pc: plain colors, light', (tester) async => pc(tester, 'pc-plain-light', Destination.focus, light: true, win: const WinLook(accent: Color(0xFFF7630C), accentOnDark: Color(0xFFFF9A57), accentOnLight: Color(0xFFC7500A), transparency: false), then: (_) => tap(tester, find.text('Say yes or no to the Charlotte date.'))));
    testWidgets('pc: a blue accent', (tester) async => pc(tester, 'pc-blue', Destination.focus, win: const WinLook(accent: Color(0xFF0078D4), accentOnDark: Color(0xFF60CDFF), accentOnLight: Color(0xFF005FB8), transparency: true), then: (_) => tap(tester, find.text('Say yes or no to the Charlotte date.'))));
    testWidgets('pc: plain colors', (tester) async => pc(tester, 'pc-plain', Destination.focus, win: const WinLook(accent: Color(0xFFF7630C), accentOnDark: Color(0xFFFF9A57), accentOnLight: Color(0xFFC7500A), transparency: false)));

    testWidgets('PC, a flight tomorrow', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      await tester.runAsync(fonts);
      await tester.runAsync(() => fill(close: true));
      await shoot(tester, 'pc-large', size: const Size(1500, 1500), phone: false);
      debugDefaultTargetPlatformOverride = null;
    });
  });
}
