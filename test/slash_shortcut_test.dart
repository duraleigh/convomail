import 'package:convomail/app/search_state.dart';
import 'package:convomail/app/shortcuts.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<ProviderContainer> pump(WidgetTester tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(
        home: Scaffold(body: AppShortcutScope(child: Column(children: [TextField(key: ValueKey('email-words')), Text('no box here')]))),
      ),
    ));
    await tester.pump();
    return container;
  }

  testWidgets('"/" while typing an email is just a letter, not search', (tester) async {
    final container = await pump(tester);
    await tester.tap(find.byKey(const ValueKey('email-words')));
    await tester.pump();
    final handled = await tester.sendKeyEvent(LogicalKeyboardKey.slash);
    await tester.pump();
    expect(handled, isFalse, reason: 'the key must go on to the box');
    expect(container.read(searchOpenProvider), isFalse);
    // The box itself still takes the "/" as typed text.
    await tester.enterText(find.byKey(const ValueKey('email-words')), 'and/or 1/2');
    expect(find.text('and/or 1/2'), findsOneWidget);
  });

  testWidgets('"/" when not typing still opens search; Ctrl+F always does', (tester) async {
    final container = await pump(tester);
    expect(typingInABox(), isFalse);
    expect(await tester.sendKeyEvent(LogicalKeyboardKey.slash), isTrue);
    await tester.pump();
    expect(container.read(searchOpenProvider), isTrue);
  });
}
