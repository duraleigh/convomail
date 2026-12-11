import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:convomail/ui/screens/chats/compose/compose_editor.dart';
import 'package:flutter_test/flutter_test.dart';

/// Enter goes to the next line, single spaced, in the email that is sent:
/// each line is a plain block, as Gmail sends it, not a paragraph with an
/// empty line's worth of space around it.
void main() {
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
