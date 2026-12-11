import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:convomail/ui/screens/chats/compose/compose_editor.dart';
import 'package:convomail/ui/theme/phone_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Enter goes to the next line, single spaced, in the email that is sent:
/// each line is a plain block, as Gmail sends it, not a paragraph with an
/// empty line's worth of space around it.
void main() {
  testWidgets('on the screen a line started with Enter sits as close as a wrapped line: no space of its own', (tester) async {
    tester.view.physicalSize = const Size(411, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = ComposeEditorController(html: '<div>There is still a</div><div>gap when I touch the enter key. But there is no gap when the text wraps itself.</div><div>three</div>');
    await tester.pumpWidget(MaterialApp(
      theme: PhoneTheme.dark(null),
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.3)), child: child!),
      home: Scaffold(body: ComposeEditor(controller: c, touch: true)),
    ));
    await tester.pumpAndSettle();
    final lines = [for (final e in find.byType(ParagraphBlockComponentWidget).evaluate()) e.renderObject! as RenderBox];
    expect(lines, hasLength(3));
    double top(RenderBox b) => b.localToGlobal(Offset.zero).dy;
    final one = lines[0].size.height;
    // The first line starts a little below the subject, and each line after
    // starts exactly where the one before ends.
    expect(top(lines[0]), 12);
    expect(top(lines[1]), top(lines[0]) + one);
    expect(top(lines[2]), top(lines[1]) + lines[1].size.height);
    // The wrapped paragraph is a whole number of lines of that same height.
    final wrapped = lines[1].size.height / one;
    expect(wrapped, greaterThan(1));
    expect(wrapped, wrapped.roundToDouble());
    expect(lines[2].size.height, one);
  });

  test('each line is sent as a plain block; a line left empty is one empty line', () {
    final c = ComposeEditorController();
    final root = c.editorState.document.root;
    for (final n in root.children.toList()) {
      n.unlink();
    }
    root.insert(paragraphNode(delta: Delta()..insert('Hi Nora,')));
    root.insert(paragraphNode(delta: Delta()..insert('The call is at noon.')));
    root.insert(paragraphNode());
    root.insert(paragraphNode(delta: Delta()..insert('See you ')..insert('then', attributes: {'bold': true})));
    expect(c.toHtml(), '<div>Hi Nora,</div><div>The call is at noon.</div><div><br></div><div>See you <strong>then</strong></div>');
    expect(c.toHtml(), isNot(contains('<p')));
  });

  test('lists, quotes and links are kept as they are; what a paragraph carried is carried by its line', () {
    expect(ComposeEditorController.singleSpaced('<p style="text-align: center">Middle</p><ul><li>one</li></ul><blockquote>said</blockquote><p><a href="https://example.com">a link</a></p>'),
        '<div style="text-align: center">Middle</div><ul><li>one</li></ul><blockquote>said</blockquote><div><a href="https://example.com">a link</a></div>');
    expect(ComposeEditorController.singleSpaced('<p></p>'), '<div><br></div>');
  });

  test('what was sent that way opens again as the same lines', () {
    final c = ComposeEditorController(html: '<div>one</div><div><br></div><div>two</div>');
    expect([for (final n in c.editorState.document.root.children) n.delta?.toPlainText()], ['one', '', 'two']);
  });
}
