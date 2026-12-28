import 'dart:convert';
import 'dart:io';

import 'package:convomail/helper/device_join.dart' show appFilesDirProvider;
import 'package:convomail/helper/helper_sync.dart';
import 'package:convomail/mail/mail_transport.dart';
import 'package:convomail/mail/models.dart';
import 'package:convomail/mail/outgoing.dart';
import 'package:convomail/platform/credential_store.dart';
import 'package:convomail/store/compose_queries.dart';
import 'package:convomail/store/database.dart';
import 'package:convomail/sync/send_later.dart';
import 'package:convomail/sync/send_service.dart';
import 'package:convomail/ui/screens/scheduled_page.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/fake_helper.dart';
import 'support/test_db.dart';

/// Send later: the finished email goes to the live site, which sends it at
/// its time; every device sees it under Scheduled and can open it again
/// (files and all), give it a new time, send it now or cancel it. The live
/// site here is a stand-in; nothing leaves the test.
void main() {
  group('the times offered', () {
    test('tomorrow at 8:00 and 13:00, and the coming Monday at 8:00', () {
      final wed = sendLaterChoices(DateTime(2026, 12, 30, 15, 20));
      expect(wed.map((c) => c.label), ['Tomorrow morning', 'Tomorrow afternoon', 'Monday morning']);
      expect(wed.map((c) => c.at), [DateTime(2026, 12, 31, 8), DateTime(2026, 12, 31, 13), DateTime(2027, 1, 4, 8)]);
      // On a Monday it is next week's Monday; on a Sunday, tomorrow's.
      expect(sendLaterChoices(DateTime(2027, 1, 4, 9)).last.at, DateTime(2027, 1, 11, 8));
      expect(sendLaterChoices(DateTime(2027, 1, 3, 22)).last.at, DateTime(2027, 1, 4, 8));
    });
  });

  group('with the live site', () {
    late AppDatabase db;
    late FakeHelper helper;
    late ProviderContainer container;
    late Directory files;
    late Account account;
    late int identityId;

    SendLater later() => container.read(sendLaterProvider);
    Future<void> inStep() async {
      await container.read(helperProvider.notifier).syncNow();
      await container.read(helperProvider.notifier).idle();
    }

    Future<List<ScheduledEmail>> scheduled() async {
      final sub = container.listen(scheduledEmailsProvider, (_, _) {});
      await Future<void>.delayed(const Duration(milliseconds: 30));
      final v = await container.read(scheduledEmailsProvider.future);
      sub.close();
      return v;
    }

    setUp(() async {
      db = testDatabase();
      helper = FakeHelper();
      files = Directory.systemTemp.createTempSync('precis-later-');
      account = await insertTestAccount(db);
      identityId = await db.into(db.identities).insert(IdentitiesCompanion.insert(accountId: account.id, email: 'me@example.com', name: const Value('Clay Example'), isDefault: const Value(true)));
      container = ProviderContainer(overrides: [
        databaseProvider.overrideWith((ref) => db),
        credentialStoreProvider.overrideWith((ref) => InMemoryCredentialStore()),
        helperHttpProvider.overrideWith((ref) => helper.call),
        appFilesDirProvider.overrideWith((ref) => () async => files),
      ]);
      await container.read(helperProvider.notifier).connect('localhost', 'good-code', name: 'Test PC');
      await container.read(helperProvider.notifier).idle();
    });

    tearDown(() async {
      await container.read(helperProvider.notifier).idle();
      container.dispose();
      await db.close();
      try {
        files.deleteSync(recursive: true);
      } catch (_) {}
    });

    Future<ComposeSubmission> letter({String subject = 'Plans for Friday'}) async {
      final doc = File(p.join(files.path, 'agenda.pdf'))..writeAsBytesSync(List.generate(3000, (i) => i % 251));
      final draftId = await db.saveDraft(DraftsCompanion(accountId: Value(account.id), identityId: Value(identityId), kind: const Value('new'), subject: Value(subject), bodyHtml: const Value('<p>See you then.</p>')));
      return ComposeSubmission(
        accountId: account.id,
        identityId: identityId,
        to: const [RemoteAddress('pat@friend.example', 'Pat Lee')],
        bcc: const [RemoteAddress('sam@friend.example')],
        subject: subject,
        bodyHtml: '<p>See you then.</p>',
        attachments: [OutgoingAttachment(fileName: 'agenda.pdf', mimeType: 'application/pdf', path: doc.path)],
        draftId: draftId,
      );
    }

    test('the finished email goes to the live site, its draft goes, and every device sees it waiting', () async {
      final at = DateTime.now().add(const Duration(days: 1));
      final s = await letter();
      await later().schedule(s, at, label: 'Pat Lee', bodyJson: '{"document":{}}');

      expect(helper.later, hasLength(1));
      final kept = helper.later.values.single;
      final raw = utf8.decode(base64Decode('${kept['raw']}'));
      expect(raw, contains('Subject: Plans for Friday'));
      expect(raw, contains('agenda.pdf'));
      expect(raw, contains('sam@friend.example'), reason: 'the Bcc line is kept for the copy in Sent; the live site takes it off when sending');
      expect(kept['from'], 'me@example.com');
      expect(kept['rcpts'], ['pat@friend.example', 'sam@friend.example']);
      expect(kept['at'], at.millisecondsSinceEpoch ~/ 1000);
      expect(await db.draftById(s.draftId!), isNull, reason: 'the draft is gone once the live site has it');

      await inStep();
      final list = await scheduled();
      expect(list, hasLength(1));
      expect(list.single.to, 'Pat Lee');
      expect(list.single.subject, 'Plans for Friday');
      expect(list.single.snippet, 'See you then.');
      expect(list.single.files, 1);
      expect(list.single.failed, isFalse);
    });

    test('a time already gone, or no live site, sets nothing', () async {
      final s = await letter();
      await expectLater(later().schedule(s, DateTime.now().subtract(const Duration(minutes: 1)), label: 'Pat Lee'), throwsA(isA<MailTransportException>()));
      helper.unreachable = true;
      await expectLater(later().schedule(s, DateTime.now().add(const Duration(hours: 2)), label: 'Pat Lee'), throwsA(isA<MailTransportException>()));
      expect(helper.later, isEmpty);
      expect(await db.draftById(s.draftId!), isNotNull, reason: 'nothing is lost when it could not be set');
      helper.unreachable = false;
    });

    test('opening it again takes it off the schedule and makes it a draft, its file written out of the email', () async {
      final at = DateTime.now().add(const Duration(days: 2));
      final s = await letter();
      final bytes = File(s.attachments.single.path!).readAsBytesSync();
      await later().schedule(s, at, label: 'Pat Lee');
      // As on another device: the file is not where it was.
      File(s.attachments.single.path!).deleteSync();
      final id = helper.later.keys.single;

      final got = await later().takeBack(id);
      expect(got, isNotNull);
      expect(got!.at.millisecondsSinceEpoch ~/ 1000, at.millisecondsSinceEpoch ~/ 1000);
      expect(helper.later, isEmpty, reason: 'it will not go while it is being changed');
      final d = got.draft;
      expect(d.subject, 'Plans for Friday');
      expect(AddressJson.decode(d.recipientsTo).single.address, 'pat@friend.example');
      expect(AddressJson.decode(d.recipientsBcc).single.address, 'sam@friend.example');
      expect(d.bodyHtml, '<p>See you then.</p>');
      final file = (jsonDecode(d.attachmentsJson) as List).single as Map;
      expect(file['fileName'], 'agenda.pdf');
      expect(p.isWithin(p.join(files.path, 'later', id), '${file['path']}'), isTrue);
      expect(File('${file['path']}').readAsBytesSync(), bytes);

      await inStep();
      expect(await scheduled(), isEmpty);
      // Gone already: nothing to open.
      expect(await later().takeBack(id), isNull);
    });

    test('a new time, Send now, Cancel, and one that could not be sent shows why', () async {
      await later().schedule(await letter(subject: 'One'), DateTime.now().add(const Duration(days: 1)), label: 'Pat Lee');
      await later().schedule(await letter(subject: 'Two'), DateTime.now().add(const Duration(days: 1)), label: 'Pat Lee');
      await later().schedule(await letter(subject: 'Three'), DateTime.now().add(const Duration(days: 1)), label: 'Pat Lee');
      final ids = helper.later.keys.toList();

      final monday = DateTime.now().add(const Duration(days: 5));
      expect(await later().changeTime(ids[0], monday), isTrue);
      expect(helper.later[ids[0]]!['at'], monday.millisecondsSinceEpoch ~/ 1000);
      await expectLater(later().changeTime(ids[0], DateTime.now().subtract(const Duration(hours: 1))), throwsA(isA<MailTransportException>()));

      expect(await later().sendNow(ids[1]), isNull);
      expect(helper.laterSent, [ids[1]]);

      await later().cancel(ids[2]);
      expect(helper.later.keys, [ids[0]]);

      helper.laterRefuse = 'Your mail server said no.';
      expect(await later().sendNow(ids[0]), 'Your mail server said no.');
      await inStep();
      final list = await scheduled();
      expect(list.map((e) => e.subject), ['One']);
      expect(list.single.failed, isTrue);
      expect(list.single.error, 'Your mail server said no.');
    });

    testWidgets('Scheduled lists what waits, the one that failed in red', (tester) async {
      await tester.runAsync(() async {
        await later().schedule(await letter(subject: 'Quarterly numbers'), DateTime.now().add(const Duration(days: 1)), label: 'Pat Lee');
        helper.put('later', 'zz-failed-1', {'at': DateTime.now().millisecondsSinceEpoch ~/ 1000, 'to': 'Kim Park', 'subject': 'Lunch', 'snippet': '', 'n': 0, 'state': 'failed', 'error': 'Your mail server said no.'});
        await inStep();
      });
      await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const MaterialApp(home: Scaffold(body: ScheduledPage()))));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      expect(find.text('Pat Lee'), findsOneWidget);
      expect(find.textContaining('Quarterly numbers'), findsOneWidget);
      expect(find.text('Kim Park'), findsOneWidget);
      expect(find.text('Not sent'), findsOneWidget);
      expect(find.text('Your mail server said no.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
