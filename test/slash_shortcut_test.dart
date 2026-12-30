import 'package:appflowy_editor/appflowy_editor.dart';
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

  testWidgets('"/" in the email words box (the kind the writing window uses) is a letter, not search', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final words = EditorState.blank();
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: const [AppFlowyEditorLocalizations.delegate],
        home: Scaffold(body: AppShortcutScope(child: SizedBox(height: 300, child: AppFlowyEditor(editorState: words, autoFocus: true)))),
      ),
    ));
    await tester.pumpAndSettle();
    words.selection = Selection.collapsed(Position(path: [0]));
    await tester.pumpAndSettle();
    expect(typingInABox(), isTrue, reason: 'the cursor is in the email words box');
    final handled = await tester.sendKeyEvent(LogicalKeyboardKey.slash);
    await tester.pump();
    expect(container.read(searchOpenProvider), isFalse);
    expect(handled, isFalse, reason: 'the key must go on to the box');
  });
}
