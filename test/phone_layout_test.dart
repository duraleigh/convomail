import 'package:appflowy_editor/appflowy_editor.dart' show AppFlowyEditor, ParagraphBlockKeys, ParagraphBlockComponentBuilder, paragraphNode;
import 'package:convomail/app/destinations.dart';
import 'package:convomail/app/layout.dart';
import 'package:convomail/app/mail_state.dart';
import 'package:convomail/app/people_state.dart';
import 'package:convomail/helper/helper_sync.dart';
import 'package:convomail/mail/models.dart';
import 'package:convomail/mail/transport_factory.dart';
import 'package:convomail/main.dart';
import 'package:convomail/platform/credential_store.dart';
import 'package:convomail/store/database.dart' hide ClassificationRule;
import 'package:convomail/store/helper_queries.dart';
import 'package:convomail/store/people_queries.dart';
import 'package:convomail/store/settings_store.dart';
import 'package:convomail/sync/sync_engine.dart';
import 'package:convomail/ui/screens/chats/compose/compose_editor.dart';
import 'package:convomail/ui/screens/chats/html_body_view.dart';
import 'package:convomail/ui/widgets/pull_to_check.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_helper.dart';
import 'support/fake_mail_transport.dart';
import 'support/test_db.dart';

/// Step 5 of the Précis plan: the phone's layout. One screen at a time, a
/// bar along the bottom, Back to return, swipes on Focus rows. The same
/// screens as the PC, laid out for a phone.
void main() {
  const me = RemoteAddress('me@example.com');
  const brief = BulkSignals(listUnsubscribe: true, listId: true, listIdValue: 'brief.dailybrief.com');
  late AppDatabase db;
  late FakeMailTransport imap;
  late Account account;
  late InMemorySettingsStore settings;
  late FakeHelper helper;

  DateTime ago({int days = 0, int hours = 0}) => DateTime.now().subtract(Duration(days: days, hours: hours));

  void got(String address, String name, String subject, {required String id, BulkSignals signals = BulkSignals.none, DateTime? at}) =>
      imap.folder('INBOX').add(RemoteMessageHeader(uid: 0, from: RemoteAddress(address, name), to: const [me], subject: subject, messageId: id, date: at ?? ago(hours: 3), signals: signals));

  Future<void> says(String kind, String messageId, Map<String, Object?> data) => db.applyingFromHelper(() => db.applyHelperItem(kind, messageId, data, deleted: false));
  Future<Message> message(String messageId) async => (await (db.select(db.messages)..where((m) => m.messageId.equals(messageId))).get()).first;

  ProviderContainer scope(Destination opensOn, {bool phone = true, List<Override> more = const []}) => ProviderContainer(
        overrides: [
          ...more,
          settingsStoreProvider.overrideWith((ref) => settings),
          databaseProvider.overrideWith((ref) => db),
          credentialStoreProvider.overrideWith((ref) => InMemoryCredentialStore()),
          transportFactoryProvider.overrideWith((ref) => () => imap),
          helperHttpProvider.overrideWith((ref) => helper.call),
          htmlRendererProvider.overrideWith((ref) => (context, html, {maxHeight = 1200}) => PlainHtmlFallback(html: html)),
          destinationProvider.overrideWith(() => DestinationNotifier(initial: opensOn)),
          forceCompactProvider.overrideWith((ref) => phone ? true : null),
          isTouchDeviceProvider.overrideWith((ref) => phone),
        ],
      );

  /// Shows the app at a phone's size. With [joined], the device has joined
  /// the stand-in helper first, as a phone does when it is set up.
  Future<ProviderContainer> pump(WidgetTester tester, Destination opensOn, {Size size = const Size(412, 915), bool phone = true, bool joined = false, List<Override> more = const []}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = scope(opensOn, phone: phone, more: more);
    addTearDown(c.dispose);
    if (joined) {
      await tester.runAsync(() async {
        await c.read(helperProvider.notifier).connect('localhost', 'good-code', name: 'My phone', fresh: true);
        await c.read(helperProvider.notifier).idle();
      });
    }
    await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const PrecisApp(startSync: false)));
    await tester.pumpAndSettle();
    return c;
  }

  Future<void> teardown(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 50));
  }

  /// The phone's own Back button.
  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  setUp(() async {
    db = testDatabase();
    imap = FakeMailTransport();
    settings = InMemorySettingsStore();
    helper = FakeHelper();
    account = await insertTestAccount(db);
    await db.into(db.identities).insert(IdentitiesCompanion.insert(accountId: account.id, email: 'me@example.com', name: const Value('Clay Example'), isDefault: const Value(true)));
    imap.folder('INBOX', role: FolderRole.inbox);
    imap.folder('Sent', role: FolderRole.sent);
    imap.folder('Sent').add(RemoteMessageHeader(uid: 0, from: me, to: const [RemoteAddress('renee@booking.example')], subject: 'Spring dates', messageId: '<mine@example.com>', date: ago(days: 3)));
    got('renee@booking.example', 'Renee Calloway', 'Re: Spring dates', id: '<renee@x>', at: ago(hours: 2));
    got('alerts@bank.example', 'First Citizens Bank', 'Your automatic payment did not go through', id: '<bank@x>', at: ago(days: 2));
    got('news@pollstar.example', 'Pollstar Daily', 'Daily #1', id: '<daily-1@x>', signals: brief, at: ago(hours: 4));
    got('deals@flash.example', 'FlashDeals', '70% off, today only', id: '<flash-1@x>', signals: brief, at: ago(hours: 5));
    final syncer = AccountSyncer(db: db, transport: imap, account: account, credentials: () async => const MailCredentials(username: 'me@example.com', password: 'secret'));
    await syncer.syncOnce();
    await db.refreshDirtyRows();
    // This device follows a helper whose assistant is on, and it has read the mail.
    await db.setHelperConnected(true);
    await db.putSetting('helper.assistantOn', '1');
    await says('sort', '<daily-1@x>', {'cls': 'feeds', 'cat': 'Newsletter', 'pile': 'feed'});
    await says('sort', '<flash-1@x>', {'cls': 'feeds', 'cat': 'Promotion', 'pile': 'noise'});
    await says('read', '<renee@x>', {'line': 'Renee needs your yes or no on Charlotte.', 'focus': true, 'ask': 'Say yes or no to Charlotte.', 'due': null, 'why': ['It asks you for a yes or no.'], 'answered': false, 'at': 1});
    await says('read', '<bank@x>', {'line': 'A payment failed.', 'focus': true, 'ask': 'Update the card on file.', 'due': null, 'why': ['A payment failed.'], 'answered': false, 'at': 1});
    await db.refreshDirtyRows();
  });

  tearDown(() async => db.close());

  testWidgets('a phone shows one screen at a time, with four pictures along the bottom (Précis, Focus, Chats, Feed) and no words', (tester) async {
    await pump(tester, Destination.today);
    final bar = find.byKey(const ValueKey('compact-bar'));
    expect(bar, findsOneWidget);
    for (final tab in ['today', 'focus', 'chats', 'feed']) {
      expect(find.descendant(of: bar, matching: find.byKey(ValueKey('bar-$tab'))), findsOneWidget, reason: tab);
    }
    for (final word in ['Précis', 'Focus', 'Chats', 'Feed', 'More', 'Noise']) {
      expect(find.descendant(of: bar, matching: find.text(word)), findsNothing, reason: 'pictures only: $word');
    }
    // Gmail's frame: the round search bar with the menu at its left and the account at its right.
    expect(find.byKey(const ValueKey('compact-menu')), findsOneWidget);
    expect(find.byKey(const ValueKey('compact-search')), findsOneWidget);
    expect(find.text('Search in mail'), findsOneWidget);
    // The side menu carries the same count.
    await tester.tap(find.byKey(const ValueKey('compact-menu')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const ValueKey('menu-count-focus'))).data, '2');
    await back(tester);
    expect(find.byType(NavigationRail), findsNothing, reason: 'no side rail on a phone');
    // The one number on the bar: how many emails need you.
    expect(find.descendant(of: find.byKey(const ValueKey('focus-badge')), matching: find.text('2')), findsWidgets);
    expect(find.byKey(const ValueKey('compact-compose')), findsOneWidget);
    // Chats shows a plain dot while a chat has unread mail from a person, so it is never out of sight.
    expect(tester.widget<Badge>(find.byKey(const ValueKey('chats-badge')).first).isLabelVisible, isTrue);
    expect(tester.widget<Badge>(find.byKey(const ValueKey('chats-badge')).first).label, isNull, reason: 'a dot, not a number');
    expect(tester.takeException(), isNull, reason: 'Today fits a phone without running off the edge');
    // The top of the page: the date, then the greeting on one line of its own, never wrapped.
    expect(find.byKey(const ValueKey('today-title')), findsNothing, reason: 'the page is named on the bar only');
    final greeting = find.byKey(const ValueKey('today-greeting'));
    final style = tester.widget<Text>(greeting).style!;
    expect(tester.widget<Text>(greeting).maxLines, 1);
    expect(tester.getSize(greeting).height, lessThan(style.fontSize! * 1.6), reason: 'one line');
    expect(style.fontSize, 26);
    expect(tester.getTopLeft(greeting).dy, greaterThan(tester.getBottomLeft(find.byKey(const ValueKey('today-date'))).dy - 1), reason: 'under the date');
    await teardown(tester);
  });

  testWidgets('Compose is the wide button on every list; on the Précis page it steps out of the way while the page is moved, and comes back when it rests', (tester) async {
    // Enough on the page for it to scroll.
    for (var n = 0; n < 8; n++) {
      got('person$n@x.example', 'Person $n', 'Question $n', id: '<q$n@x>');
    }
    final syncer = AccountSyncer(db: db, transport: imap, account: account, credentials: () async => const MailCredentials(username: 'me@example.com', password: 'secret'));
    await syncer.syncOnce();
    for (var n = 0; n < 8; n++) {
      await says('read', '<q$n@x>', {'line': 'Person $n asks a question.', 'focus': true, 'ask': 'Answer question $n.', 'due': null, 'why': ['It asks.'], 'answered': false, 'at': 1});
    }
    await db.refreshDirtyRows();
    await pump(tester, Destination.today);
    final button = find.byKey(const ValueKey('compact-compose'));
    double scale() => tester.widget<AnimatedScale>(find.byKey(const ValueKey('compact-compose-tuck'))).scale;
    expect(tester.getSize(button).height, 56);
    expect(find.descendant(of: button, matching: find.text('Compose')), findsOneWidget);
    expect(scale(), 1);
    // The last card clears the button: the page can be moved up past it.
    final page = find.byKey(const PageStorageKey('today-scroll'));
    expect((tester.widget<SingleChildScrollView>(page).padding! as EdgeInsets).bottom, greaterThanOrEqualTo(80));

    // A finger moves the page: the button goes.
    final finger = await tester.startGesture(tester.getCenter(page));
    await finger.moveBy(const Offset(0, -40));
    await finger.moveBy(const Offset(0, -120));
    await tester.pump();
    expect(scale(), 0);
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.widget<IgnorePointer>(find.ancestor(of: button, matching: find.byType(IgnorePointer)).first).ignoring, isTrue);
    // Let go: it comes back once the page has rested a moment.
    await finger.up();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    expect(scale(), 1);

    // On the other pages it is as it was.
    await tester.tap(find.byKey(const ValueKey('bar-chats')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('compact-compose-tuck')), findsNothing);
    expect(tester.getSize(find.byKey(const ValueKey('compact-compose'))).width, greaterThan(48));
    expect(tester.takeException(), isNull);
    await teardown(tester);
  });

  testWidgets('pull to refresh on the Android app: the Précis page, even when all of it fits on the screen, and every list', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      var checks = 0;
      final c = await pump(tester, Destination.today, more: [
        checkEverythingNowProvider.overrideWithValue(() async {
          checks++;
        }),
      ]);
      final page = find.byKey(const PageStorageKey('today-scroll'));
      final pos = tester.state<ScrollableState>(find.descendant(of: page, matching: find.byType(Scrollable)).first).position;
      expect(pos.maxScrollExtent, 0, reason: 'this Précis page fits on the screen, as his did');
      await tester.fling(find.byKey(const ValueKey('today-greeting')), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();
      expect(checks, 1, reason: 'a short Précis page can be pulled');
      var n = 1;
      for (final d in [Destination.focus, Destination.chats, Destination.feed, Destination.noise]) {
        c.read(destinationProvider.notifier).select(d);
        await tester.pumpAndSettle();
        await tester.fling(find.byType(RefreshIndicator).first, const Offset(0, 400), 1000);
        await tester.pumpAndSettle();
        expect(checks, ++n, reason: '$d can be pulled');
      }
      expect(tester.takeException(), isNull);
      await teardown(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Focus: the list fills the phone; an email opened fills it instead, and Back returns to the list', (tester) async {
    final renee = await tester.runAsync(() => message('<renee@x>'));
    final c = await pump(tester, Destination.focus);
    expect(find.textContaining('2 emails need you'), findsOneWidget);
    expect(find.text('Pick an email on the left to read it here.'), findsNothing, reason: 'no second pane on a phone');
    await tester.tap(find.byKey(ValueKey('mail-row-${renee!.id}')));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('reading-${renee.id}')), findsOneWidget);
    expect(find.textContaining('2 emails need you'), findsNothing, reason: 'the open email has the whole screen');
    expect(find.byKey(const ValueKey('compact-bar')), findsNothing, reason: 'the bar steps aside for what is open');
    expect(find.byKey(const ValueKey('compact-compose')), findsNothing);
    expect(tester.takeException(), isNull);
    // The arrow goes back.
    await tester.tap(find.byKey(const ValueKey('compact-back')));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 emails need you'), findsOneWidget);
    expect(c.read(openMailProvider('focus')), isNull);
    // So does the phone's own Back button.
    await tester.tap(find.byKey(ValueKey('mail-row-${renee.id}')));
    await tester.pumpAndSettle();
    await back(tester);
    expect(find.textContaining('2 emails need you'), findsOneWidget);
    expect(find.byKey(const ValueKey('compact-bar')), findsOneWidget);
    await teardown(tester);
  });

  testWidgets('when the open email leaves Focus (you answered it), the list is back with its bar, and Back works as usual', (tester) async {
    final renee = await tester.runAsync(() => message('<renee@x>'));
    final c = await pump(tester, Destination.focus);
    await tester.tap(find.byKey(ValueKey('mail-row-${renee!.id}')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('compact-bar')), findsNothing);
    // You answer it (from here or anywhere): the helper says so, and it leaves Focus.
    await tester.runAsync(() => says('read', '<renee@x>', {'line': 'Renee needs your yes or no on Charlotte.', 'focus': true, 'ask': 'Say yes or no to Charlotte.', 'due': null, 'why': <String>[], 'answered': true, 'at': 2}));
    await tester.pumpAndSettle();
    expect(find.textContaining('1 email needs you'), findsOneWidget);
    expect(find.byKey(const ValueKey('compact-bar')), findsOneWidget, reason: 'the list is showing, so the bar is too');
    expect(find.byKey(const ValueKey('compact-compose')), findsOneWidget);
    expect(c.read(openMailProvider('focus')), isNull, reason: 'nothing is open any more');
    expect(c.read(compactDetailProvider), isFalse);
    // Back, with nothing open, steps out of Focus to Today (and only from Today does it leave Précis).
    await back(tester);
    expect(c.read(destinationProvider), Destination.today);
    expect(find.byKey(const ValueKey('compact-bar')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('bar-focus')));
    await tester.pumpAndSettle();
    // The bar works: Chats opens, and coming back to Focus shows the list.
    await tester.tap(find.byKey(const ValueKey('bar-chats')));
    await tester.pumpAndSettle();
    expect(c.read(destinationProvider), Destination.chats);
    await tester.tap(find.byKey(const ValueKey('bar-focus')));
    await tester.pumpAndSettle();
    expect(find.textContaining('1 email needs you'), findsOneWidget);
    expect(find.byKey(const ValueKey('compact-bar')), findsOneWidget);
    await teardown(tester);
  });

  testWidgets('Focus rows on a phone: swipe right is Done, swipe left asks until when (Later); a long press opens the menu', (tester) async {
    final renee = await tester.runAsync(() => message('<renee@x>'));
    final bank = await tester.runAsync(() => message('<bank@x>'));
    await pump(tester, Destination.focus);
    // Left: Later. The row stays until a time is picked.
    await tester.drag(find.byKey(ValueKey('mail-row-${bank!.id}')), const Offset(-320, 0));
    await tester.pumpAndSettle();
    expect(find.text('Later today'), findsWidgets, reason: 'swiping left asks until when');
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Update the card on file.'), findsOneWidget, reason: 'nothing was picked, so nothing changed');
    expect((await tester.runAsync(() => message('<bank@x>')))!.focusFix, isNull, reason: 'left is not "Not Focus" on a phone');
    // Right: Done.
    await tester.drag(find.byKey(ValueKey('mail-row-${renee!.id}')), const Offset(320, 0));
    await tester.pumpAndSettle();
    expect((await tester.runAsync(() => message('<renee@x>')))!.doneAt, isNotNull);
    expect(find.textContaining('1 email needs you'), findsOneWidget);
    // A long press is the phone's right click.
    await tester.longPress(find.byKey(ValueKey('mail-row-${bank.id}')));
    await tester.pumpAndSettle();
    expect(find.text('Done'), findsWidgets);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await teardown(tester);
  });

  testWidgets('replying on a phone: the name in To is whole and in line with its label; one arrow opens Cc, Bcc and the subject; the title has the full width', (tester) async {
    final renee = await tester.runAsync(() => message('<renee@x>'));
    await pump(tester, Destination.focus);
    await tester.tap(find.byKey(ValueKey('mail-row-${renee!.id}')));
    await tester.pumpAndSettle();
    // The heading: Done, Later and "mark unread" are pictures in the top bar; the title has the line under them.
    final title = find.text('Spring dates');
    expect(tester.getSize(title).width, greaterThan(250), reason: 'the title is not squeezed by the buttons');
    expect(tester.getBottomLeft(find.byKey(const ValueKey('mail-done'))).dy, lessThan(tester.getTopLeft(title).dy + 1), reason: 'Done sits in the bar over the title');
    expect(find.byKey(const ValueKey('compact-back')), findsOneWidget);
    for (final k in ['mail-reply', 'mail-reply-all', 'mail-forward']) {
      expect(tester.getSize(find.byKey(ValueKey(k))).height, 48, reason: 'the three pills at the bottom');
    }

    await tester.tap(find.byKey(const ValueKey('mail-reply')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // The reply has the whole screen: the email's heading and list step aside.
    expect(find.byKey(const ValueKey('mail-done')), findsNothing);
    final send = find.byKey(const ValueKey('compose-send'));
    expect(tester.getBottomLeft(send).dy, lessThanOrEqualTo(915));
    final editorTall = tester.getSize(find.byType(ComposeEditor)).height;
    expect(editorTall, greaterThan(300), reason: 'the writing area takes the room there is');
    // The keyboard comes up: the writing area gives way, and Send and what is being typed stay above it.
    tester.view.viewInsets = const FakeViewPadding(bottom: 420);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'nothing runs off the screen with the keyboard up');
    expect(tester.getBottomLeft(send).dy, lessThanOrEqualTo(915 - 420), reason: 'Send is behind the keyboard');
    final editorBox = tester.getRect(find.byType(ComposeEditor));
    expect(editorBox.bottom, lessThanOrEqualTo(915 - 420), reason: 'the writing area runs behind the keyboard');
    expect(editorBox.height, greaterThan(60), reason: 'there is still room to see what is typed');
    expect(editorBox.height, lessThan(editorTall));
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();

    final chip = find.byKey(const ValueKey('chip-To-renee@booking.example'));
    expect(chip, findsOneWidget);
    final name = tester.renderObject<RenderParagraph>(find.descendant(of: chip, matching: find.text('Renee Calloway')));
    // The name has the row to itself up to the arrow (the checks' own letters are far wider than real ones, so a long name still ends in dots here).
    expect(name.size.width, greaterThan(120), reason: 'the name in To is squeezed');
    // "To" and the name sit on one line.
    final label = find.descendant(of: find.byKey(const ValueKey('thread-reply')), matching: find.text('To'));
    expect((tester.getCenter(label).dy - tester.getCenter(chip).dy).abs(), lessThan(7), reason: '"To" and the name are out of line');
    // The To row is one line: the space for typing another name is folded away until the row is tapped.
    final typing = find.byKey(const ValueKey('recipient-typing-To'));
    expect(tester.getSize(typing).width, 24);
    expect((tester.getCenter(typing).dy - tester.getCenter(chip).dy).abs(), lessThan(3), reason: 'no empty band under the name');
    final toField = find.descendant(of: typing, matching: find.byType(TextField));
    expect(tester.widget<TextField>(toField).focusNode!.hasFocus, isFalse, reason: 'in a reply the cursor is in the message, not in To');
    // One small arrow at the end of the row, in line with it too, and no word links crowding the name.
    final more = find.byKey(const ValueKey('compose-show-more'));
    expect(more, findsOneWidget);
    expect(find.text('Cc/Bcc'), findsNothing);
    expect((tester.getCenter(more).dy - tester.getCenter(chip).dy).abs(), lessThan(9));
    expect(tester.getTopRight(chip).dx, lessThanOrEqualTo(tester.getTopLeft(more).dx + 0.5));
    // It opens Cc, Bcc and the subject, each on a line of its own, labels in one column.
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('compose-subject')), findsOneWidget);
    final reply = find.byKey(const ValueKey('thread-reply'));
    final lefts = {for (final l in ['To', 'Cc', 'Bcc', 'Subject']) tester.getTopLeft(find.descendant(of: reply, matching: find.text(l)).first).dx.round()};
    expect(lefts.length, 1, reason: 'the labels start at different places: $lefts');
    expect(find.byKey(const ValueKey('compose-show-more')), findsNothing);
    // Tapping the To row opens the space to type another name; it folds away again when left.
    await tester.tap(typing);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(toField).focusNode!.hasFocus, isTrue);
    expect(tester.getSize(typing).width, greaterThanOrEqualTo(72));
    await tester.enterText(toField, 'sam@x.example ');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chip-To-sam@x.example')), findsOneWidget, reason: 'a second name can still be added on a phone');
    expect(tester.takeException(), isNull);
    // Back closes the reply first (the email stays open), then the email.
    await back(tester);
    expect(find.byKey(const ValueKey('thread-reply')), findsNothing);
    expect(find.byKey(const ValueKey('mail-done')), findsOneWidget, reason: 'the email is still open');
    await back(tester);
    expect(find.textContaining('2 emails need you'), findsOneWidget);
    await teardown(tester);
  });

  testWidgets('reply all on a phone with several people and the keyboard up: the writing area is still there to type in', (tester) async {
    imap.folder('INBOX').add(RemoteMessageHeader(
      uid: 0,
      from: const RemoteAddress('laura@lmc.example', 'Laura McDonald'),
      to: const [me],
      cc: const [RemoteAddress('emily@lmc.example', 'Emily Luders (LMc)'), RemoteAddress('nicole@mgmt.example', 'Nicole Gotlin'), RemoteAddress('johnny@wright.example', 'johnny wright')],
      subject: 'FW: Second to None',
      messageId: '<laura@x>',
      date: ago(hours: 1),
    ));
    await db.into(db.identities).insert(IdentitiesCompanion.insert(accountId: account.id, email: 'other@example.com', name: const Value('Clay Other')));
    final syncer = AccountSyncer(db: db, transport: imap, account: account, credentials: () async => const MailCredentials(username: 'me@example.com', password: 'secret'));
    await syncer.syncOnce();
    await says('read', '<laura@x>', {'line': 'Laura asks about the show.', 'focus': true, 'ask': 'Answer Laura.', 'due': null, 'why': ['It asks.'], 'answered': false, 'at': 1});
    await db.refreshDirtyRows();
    final laura = await tester.runAsync(() => message('<laura@x>'));
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pump(tester, Destination.focus);
    await tester.tap(find.byKey(ValueKey('mail-row-${laura!.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mail-reply-all')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // What is typed is as large as the phone's text size says, and a line
    // started with Enter has no space of its own above or below.
    final editor = tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor));
    expect(editor.editorStyle.textScaleFactor, closeTo(1.3, 0.001));
    final para = editor.blockComponentBuilders[ParagraphBlockKeys.type]! as ParagraphBlockComponentBuilder;
    expect(para.configuration.padding(paragraphNode()), EdgeInsets.zero);
    // Before the keyboard: every address line shows, as on a PC.
    expect(find.byKey(const ValueKey('chip-Cc-nicole@mgmt.example')), findsOneWidget);
    expect(find.byKey(const ValueKey('compose-people-folded')), findsNothing);

    // The keyboard comes up with the cursor in the message: the people fold to one line, and the writing area has the room.
    tester.view.viewInsets = const FakeViewPadding(bottom: 420);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'nothing runs off the screen with the keyboard up');
    final folded = find.byKey(const ValueKey('compose-people-folded'));
    expect(folded, findsOneWidget);
    expect(find.descendant(of: folded, matching: find.textContaining('Laura McDonald, Emily Luders (LMc), Nicole Gotlin, johnny wright')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const ValueKey('compose-people-count'))).data, '4');
    expect(find.byKey(const ValueKey('chip-Cc-nicole@mgmt.example')), findsNothing);
    expect(find.byKey(const ValueKey('compose-from')), findsOneWidget, reason: 'From stays');
    final send = find.byKey(const ValueKey('compose-send'));
    expect(tester.getBottomLeft(send).dy, lessThanOrEqualTo(915 - 420));
    var editorBox = tester.getRect(find.byType(ComposeEditor));
    expect(editorBox.height, greaterThan(150), reason: 'there is room to see what is typed');
    expect(editorBox.bottom, lessThanOrEqualTo(915 - 420));

    // A tap on that line opens the address lines again, ready to type a name. They scroll in their own space:
    // the writing area is never squeezed to nothing.
    await tester.tap(folded);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'nothing runs off the screen with the address lines open');
    expect(find.byKey(const ValueKey('compose-people-folded')), findsNothing);
    expect(find.byKey(const ValueKey('chip-To-laura@lmc.example')), findsOneWidget);
    final toField = find.descendant(of: find.byKey(const ValueKey('recipient-typing-To')), matching: find.byType(TextField));
    expect(tester.widget<TextField>(toField).focusNode!.hasFocus, isTrue);
    editorBox = tester.getRect(find.byType(ComposeEditor));
    expect(editorBox.height, greaterThan(90), reason: 'the writing area keeps some room');
    expect(tester.getBottomLeft(send).dy, lessThanOrEqualTo(915 - 420));
    final lines = tester.getRect(find.byKey(const ValueKey('compose-fields-scroll')));
    expect(lines.bottom, lessThanOrEqualTo(editorBox.top + 0.5));
    // Bcc is further down those lines: it is reached by moving them.
    await tester.drag(find.byKey(const ValueKey('compose-fields-scroll')), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('Bcc')).bottom, lessThanOrEqualTo(lines.bottom + 0.5));

    // Back in the message: folded again.
    await tester.tap(find.byType(ComposeEditor));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('compose-people-folded')), findsOneWidget);
    // The keyboard goes away: everything shows again.
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('compose-people-folded')), findsNothing);
    expect(find.byKey(const ValueKey('chip-Cc-nicole@mgmt.example')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await teardown(tester);
  });

  testWidgets('Chats: the list of people, then one conversation with a way back', (tester) async {
    final c = await pump(tester, Destination.chats);
    expect(find.text('Renee Calloway'), findsOneWidget);
    expect(find.text('Pick a person'), findsNothing, reason: 'no empty second pane on a phone');
    await tester.tap(find.text('Renee Calloway'));
    await tester.pumpAndSettle();
    expect(c.read(selectedRowProvider), 'c:renee@booking.example');
    expect(find.byKey(const ValueKey('compact-back')), findsOneWidget);
    expect(find.byKey(const ValueKey('compact-bar')), findsNothing);
    expect(tester.takeException(), isNull, reason: 'a conversation fits a phone');
    // Replying in a chat: the reply has the screen, and with the keyboard up Send stays above it.
    await tester.tap(find.byKey(const ValueKey('reply-pill')));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 420);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'nothing runs off the screen with the keyboard up');
    expect(tester.getBottomLeft(find.byKey(const ValueKey('compose-send'))).dy, lessThanOrEqualTo(915 - 420), reason: 'Send is behind the keyboard');
    expect(tester.getRect(find.byType(ComposeEditor)).height, greaterThan(60));
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    // Back closes the reply first; the conversation is still open.
    await back(tester);
    expect(find.byKey(const ValueKey('compose-send')), findsNothing);
    expect(c.read(selectedRowProvider), 'c:renee@booking.example');
    await back(tester);
    expect(c.read(selectedRowProvider), isNull);
    expect(find.byKey(const ValueKey('compact-bar')), findsOneWidget);
    // The compose button opens a new message, full screen; Back closes it.
    await tester.tap(find.byKey(const ValueKey('compact-compose')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('compact-back')), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'writing a message fits a phone');
    await tester.tap(find.byKey(const ValueKey('compact-back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('compact-bar')), findsOneWidget);
    await teardown(tester);
  });

  testWidgets('the side menu holds every part of the app; Back from any of them goes to the Précis page', (tester) async {
    final c = await pump(tester, Destination.today, joined: true);
    Future<void> menu(String place) async {
      await tester.tap(find.byKey(const ValueKey('compact-menu')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('phone-menu')), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('menu-$place')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('phone-menu')), findsNothing, reason: 'the menu closes when a place is picked');
    }

    await tester.tap(find.byKey(const ValueKey('compact-menu')));
    await tester.pumpAndSettle();
    for (final key in ['today', 'focus', 'chats', 'feed', 'sent', 'done', 'attachments', 'noise', 'settings']) {
      expect(find.byKey(ValueKey('menu-$key')), findsOneWidget, reason: key);
    }
    await back(tester);
    expect(find.byKey(const ValueKey('phone-menu')), findsNothing, reason: 'Back closes the menu');
    // Noise.
    await menu('noise');
    expect(c.read(destinationProvider), Destination.noise);
    expect(find.text('FlashDeals'), findsWidgets);
    expect(tester.takeException(), isNull);
    await back(tester);
    expect(c.read(destinationProvider), Destination.today, reason: 'Back from Noise goes to the Précis page');
    // Done.
    await menu('done');
    expect(find.text('Nothing marked done yet today.'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await back(tester);
    expect(find.byKey(const ValueKey('today-greeting')), findsOneWidget);
    // Sent: Chats, showing the people you wrote to.
    await menu('sent');
    expect(c.read(destinationProvider), Destination.chats);
    expect(c.read(peopleFilterProvider), PeopleFilter.sent);
    expect(tester.takeException(), isNull);
    // Attachments.
    await menu('attachments');
    expect(c.read(destinationProvider), Destination.attachments);
    expect(find.byKey(const ValueKey('attachments-search')), findsOneWidget);
    expect(tester.takeException(), isNull);
    // Settings: its list first, then one page, then back to the list, then to the Précis page.
    await menu('settings');
    expect(find.byKey(const ValueKey('settings-row-devices')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-row-keyboard')), findsNothing, reason: 'a phone has no keyboard shortcuts page');
    expect(find.byKey(const ValueKey('settings-row-defaultApp')), findsNothing);
    expect(find.byKey(const ValueKey('compact-bar')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('settings-row-notifications')));
    await tester.pumpAndSettle();
    // One switch for each kind of alert comes first.
    expect(find.byKey(const ValueKey('alert-on-needs')), findsOneWidget);
    expect(find.byKey(const ValueKey('alert-on-know')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(find.byKey(const ValueKey('alerts-quiet')), 300, scrollable: find.byType(Scrollable).last);
    expect(find.text('Alerts on your phones'), findsOneWidget);
    expect(find.byKey(const ValueKey('alerts-quiet')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await back(tester);
    expect(find.byKey(const ValueKey('settings-row-devices')), findsOneWidget);
    await back(tester);
    expect(c.read(destinationProvider), Destination.today);
    expect(find.byKey(const ValueKey('compact-bar')), findsOneWidget);
    await teardown(tester);
  });

  testWidgets('quiet hours set here are kept, and noted for every device', (tester) async {
    await pump(tester, Destination.settings, joined: true);
    await tester.tap(find.byKey(const ValueKey('settings-row-notifications')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const ValueKey('alerts-quiet')), 300, scrollable: find.byType(Scrollable).last);
    await tester.ensureVisible(find.byKey(const ValueKey('alerts-quiet')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('alerts-quiet')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('alerts-quiet-from')), findsOneWidget);
    final kept = await tester.runAsync(() => db.getSetting(kQuietHours));
    expect(kept, contains('"on":true'));
    final noted = await tester.runAsync(() => db.customSelect("SELECT data FROM helper_outbox WHERE kind = 'pref' AND k = 'quiet'").get());
    expect(noted!.single.read<String>('data'), contains('"from":"22:00"'));
    await teardown(tester);
  });

  testWidgets('a tablet turned sideways, and every PC, get the side-by-side layout', (tester) async {
    await pump(tester, Destination.focus, size: const Size(1400, 900), phone: false);
    expect(find.byKey(const ValueKey('pc-side')), findsOneWidget, reason: 'the list of pages down the left');
    expect(find.byKey(const ValueKey('compact-bar')), findsNothing);
    // The PC's left list has the same dot on Chats; it goes when the chat is read.
    expect(find.descendant(of: find.byKey(const ValueKey('pc-side')), matching: find.byKey(const ValueKey('chats-badge'))), findsOneWidget);
    await tester.runAsync(() => db.customStatement('UPDATE messages SET is_seen = 1'));
    await tester.runAsync(() => db.customStatement('INSERT OR IGNORE INTO dirty_rows(row_key) SELECT DISTINCT row_key FROM message_row_assignments'));
    await tester.runAsync(db.refreshDirtyRows);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chats-badge')), findsNothing);
    expect(find.text('Pick an email on the left to read it here.'), findsOneWidget);
    await teardown(tester);
  });
}
