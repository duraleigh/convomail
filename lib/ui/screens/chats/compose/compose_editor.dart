import 'dart:convert';
import 'dart:io';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:pasteboard/pasteboard.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../../theme/phone_theme.dart';
import '../../../widgets/app_icon.dart';

/// Owns the editor document for one composition and exports it (spec 4.4:
/// block-based editor with headings, lists, bold/italic/underline, inline
/// images).
class ComposeEditorController extends ChangeNotifier {
  ComposeEditorController({String? bodyJson, String? html, List<Node> signature = const []}) {
    Document? doc;
    if (bodyJson != null && bodyJson.isNotEmpty) {
      try {
        doc = Document.fromJson(jsonDecode(bodyJson) as Map<String, dynamic>);
      } catch (_) {}
    }
    if (doc == null && html != null && html.trim().isNotEmpty) {
      try {
        doc = htmlToDocument(html);
      } catch (_) {}
    }
    doc ??= Document.blank(withInitialText: true);
    if (signature.isNotEmpty && (bodyJson == null || bodyJson.isEmpty)) {
      doc.root.insert(paragraphNode());
      for (final n in signature) {
        doc.root.insert(n);
        _signature.add(n);
      }
    }
    if (doc.root.children.isEmpty) doc.root.insert(paragraphNode());
    editorState = EditorState(document: doc);
    editorState.transactionStream.listen((_) => notifyListeners());
  }

  late final EditorState editorState;

  /// Puts the cursor at the start of the message, where a reply is written
  /// (above the signature). On a phone this is also what brings the
  /// keyboard up for the message, not for another field.
  void cursorToStart() {
    final first = editorState.document.root.children.firstOrNull;
    if (first == null) return;
    editorState.updateSelectionWithReason(Selection.collapsed(Position(path: first.path)), reason: SelectionUpdateReason.uiEvent);
  }

  /// The signature blocks this composer put in, so a change of From address
  /// can swap them for the new address's signature.
  final List<Node> _signature = [];

  /// Replaces the signature put in earlier with [next], keeping its place.
  /// Blocks the user deleted stay deleted; with none left, [next] goes at
  /// the end.
  Future<void> replaceSignature(List<Node> next) async {
    final remaining = _signature.where((n) => n.parent != null && identical(_rootOf(n), editorState.document.root)).toList();
    final t = editorState.transaction;
    Path at;
    if (remaining.isNotEmpty) {
      at = remaining.first.path;
      t.deleteNodes(remaining);
    } else {
      final children = editorState.document.root.children;
      at = [children.length];
      if (next.isNotEmpty && children.isNotEmpty && !(children.last.type == ParagraphBlockKeys.type && (children.last.delta?.isEmpty ?? false))) {
        t.insertNode(at, paragraphNode());
        at = [children.length + 1];
      }
    }
    if (next.isNotEmpty) t.insertNodes(at, next, deepCopy: false);
    _signature
      ..clear()
      ..addAll(next);
    if (t.operations.isNotEmpty) await editorState.apply(t, withUpdateSelection: false);
  }

  static Node _rootOf(Node n) {
    var r = n;
    while (r.parent != null) {
      r = r.parent!;
    }
    return r;
  }

  /// Editor JSON for the draft table.
  String toJson() => jsonEncode(editorState.document.toJson());

  /// HTML fragment for the outgoing message.
  String toHtml() {
    try {
      // Picture sizes as whole pixels: "200", not "200.0".
      return singleSpaced(documentToHTML(editorState.document).replaceAllMapped(RegExp(r'(width|height)="(\d+)(?:\.\d+)?"'), (m) => '${m[1]}="${m[2]}"'));
    } catch (_) {
      return plainText().split('\n').map((l) => '<div>${l.isEmpty ? '<br>' : const HtmlEscape().convert(l)}</div>').join();
    }
  }

  /// Each line the way Gmail sends it: a plain block, so the line after
  /// Enter sits right under the one before it in whatever app the email is
  /// read in. (A paragraph, which is what the editor writes, is shown with
  /// an empty line's worth of space around it.) A line left empty is one
  /// empty line.
  static String singleSpaced(String html) {
    final all = html_parser.parseFragment(html);
    dom.Element line() => dom.Element.tag('div');
    for (final para in all.querySelectorAll('p')) {
      final div = line()..attributes.addAll(para.attributes);
      para.reparentChildren(div);
      if (div.nodes.isEmpty) div.append(dom.Element.tag('br'));
      para.replaceWith(div);
    }
    for (final n in all.nodes.toList()) {
      if (n is dom.Element && n.localName == 'br') n.replaceWith(line()..append(dom.Element.tag('br')));
    }
    return all.outerHtml;
  }

  String plainText() {
    final buf = StringBuffer();
    void walk(Node n) {
      final d = n.delta;
      if (d != null) buf.writeln(d.toPlainText());
      for (final c in n.children) {
        walk(c);
      }
    }
    walk(editorState.document.root);
    return buf.toString().trim();
  }

  bool get isEmpty {
    for (final n in editorState.document.root.children) {
      if (n.type == ImageBlockKeys.type) return false;
      if ((n.delta?.toPlainText().trim() ?? '').isNotEmpty) return false;
      if (n.children.isNotEmpty) return false;
    }
    return true;
  }

  Future<void> insertImage(String path) => editorState.insertImageNode(path);

  /// Nothing is written yet above the signature: "Compose email" waits there.
  bool get showsHint {
    final all = editorState.document.root.children;
    final first = all.firstOrNull;
    if (first == null || first.type != ParagraphBlockKeys.type || !(first.delta?.isEmpty ?? true)) return false;
    for (final n in all.skip(1)) {
      if (_signature.contains(n)) continue;
      if (n.type == ImageBlockKeys.type || n.children.isNotEmpty || (n.delta?.toPlainText().trim() ?? '').isNotEmpty) return false;
    }
    return true;
  }

  @override
  void dispose() {
    editorState.dispose();
    super.dispose();
  }
}

/// The editor, with a flat formatting bar along its bottom edge when
/// [showToolbar] is on.
class ComposeEditor extends StatefulWidget {
  const ComposeEditor({
    super.key,
    required this.controller,
    this.autoFocus = false,
    this.showToolbar = false,
    this.onAttachFiles,
    this.onSend,
    this.onEscape,
    this.focusNode,
    this.touch = false,
    this.onCloseToolbar,
  });

  /// The X at the end of the phone's format bar.
  final VoidCallback? onCloseToolbar;

  /// On a phone: larger words, and the phone's own handles for moving the
  /// cursor and picking words.
  final bool touch;

  final ComposeEditorController controller;
  final bool autoFocus;

  /// Shows the formatting bar (bold, lists, quote).
  final bool showToolbar;

  /// Called with paths of files pasted or dropped onto the editor.
  final void Function(List<String> paths)? onAttachFiles;

  /// Ctrl+Enter.
  final VoidCallback? onSend;

  /// Escape while the editor has focus (the editor would otherwise swallow it).
  final VoidCallback? onEscape;
  final FocusNode? focusNode;

  @override
  State<ComposeEditor> createState() => _ComposeEditorState();
}

class _ComposeEditorState extends State<ComposeEditor> {
  EditorState get _es => widget.controller.editorState;

  /// On the phone's format bar: the row of colors that is open, if one is
  /// (the text's color, or its highlight).
  String? _palette;

  static const _textColors = ['0xff9aa0a6', '0xffd93025', '0xffe8710a', '0xfff9ab00', '0xff188038', '0xff12b5cb', '0xff1a73e8', '0xff9334e6', '0xffe52592'];
  static const _highlights = ['0xfffff475', '0xffccff90', '0xffa7ffeb', '0xffaecbfa', '0xffd7aefb', '0xfffdcfe8', '0xfffbbc04', '0xffe8eaed'];

  bool _hasColor(String key) {
    final sel = _es.selection;
    if (sel == null) return false;
    if (_es.toggledStyle[key] != null) return true;
    return _es.getDeltaAttributeValueInSelection<String>(key, sel) != null;
  }

  /// Colors the picked words, or what is typed next when nothing is picked.
  void _color(String key, String? hex) {
    final sel = _es.selection;
    if (sel != null) {
      if (sel.isCollapsed) {
        _es.updateToggledStyle(key, hex);
      } else {
        _es.formatDelta(sel, {key: hex});
      }
    }
    setState(() => _palette = null);
  }

  /// Gmail's "clear formatting": the picked words go back to plain, and a
  /// list or quote goes back to an ordinary line.
  Future<void> _clear() async {
    final sel = _es.selection;
    if (sel == null) return;
    const flags = ['bold', 'italic', 'underline', 'strikethrough', 'code'];
    const colors = ['font_color', 'bg_color'];
    if (sel.isCollapsed) {
      for (final k in flags) {
        if (_es.toggledStyle[k] == true) _es.updateToggledStyle(k, false);
      }
      for (final k in colors) {
        if (_es.toggledStyle[k] != null) _es.updateToggledStyle(k, null);
      }
    } else {
      await _es.formatDelta(sel, {for (final k in [...flags, ...colors]) k: null});
    }
    final n = _currentNode();
    if (n != null && n.delta != null && n.type != ParagraphBlockKeys.type) {
      await _es.formatNode(null, (node) => node.delta == null ? node.copyWith() : node.copyWith(type: ParagraphBlockKeys.type, attributes: {blockComponentDelta: node.delta!.toJson()}));
    }
    _es.selection = _es.selection;
    if (mounted) setState(() {});
  }

  /// Highlighted words are drawn dark while writing, as the person who gets
  /// the email will see them, so they can be read on a dark page too.
  InlineSpan _spans(BuildContext context, Node node, int index, TextInsert text, TextSpan before, TextSpan after) {
    final a = text.attributes;
    var span = after;
    if (a != null && a[AppFlowyRichTextKeys.backgroundColor] != null && a[AppFlowyRichTextKeys.textColor] == null) {
      span = TextSpan(text: after.text, style: (after.style ?? const TextStyle()).copyWith(color: const Color(0xFF202124)), recognizer: after.recognizer, children: after.children);
    }
    return mobileTextSpanDecoratorForAttribute(context, node, index, text, before, span);
  }

  /// Gmail's format bar: 48 tall, over the keyboard.
  Widget _gmailBar(ColorScheme scheme, PhoneLook look) {
    Widget b(IconData icon, String tip, bool on, VoidCallback tap, {String? k}) => Tooltip(
          message: tip,
          child: InkWell(
            key: k == null ? null : ValueKey(k),
            borderRadius: BorderRadius.circular(8),
            onTap: tap,
            child: Container(
              width: 36,
              height: 36,
              margin: const EdgeInsets.symmetric(horizontal: 1),
              alignment: Alignment.center,
              decoration: BoxDecoration(color: on ? scheme.secondaryContainer : null, borderRadius: BorderRadius.circular(8)),
              child: AppIcon(icon, size: 22, color: on ? scheme.onSecondaryContainer : scheme.onSurface),
            ),
          ),
        );
    Widget swatch(String key, String? hex) => Tooltip(
          message: hex == null ? 'No color' : 'Color',
          child: InkWell(
            key: ValueKey('format-swatch-${hex ?? 'none'}'),
            customBorder: const CircleBorder(),
            onTap: () => _color(key, hex),
            child: Container(
              width: 30,
              height: 30,
              margin: const EdgeInsets.symmetric(horizontal: 5),
              alignment: Alignment.center,
              decoration: BoxDecoration(shape: BoxShape.circle, color: hex == null ? null : Color(int.parse(hex)), border: Border.all(color: scheme.outline)),
              child: hex == null ? AppIcon(Icons.format_color_reset_rounded, size: 18, color: scheme.onSurface) : null,
            ),
          ),
        );
    final palette = _palette;
    return Container(
      key: const ValueKey('format-bar'),
      height: 48,
      color: look.bar,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: ListenableBuilder(
        listenable: Listenable.merge([_es.selectionNotifier, _es.toggledStyleNotifier]),
        builder: (context, _) => Row(
          children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: palette != null
                      ? [
                          b(Icons.arrow_back_rounded, 'Back', false, () => setState(() => _palette = null), k: 'format-palette-back'),
                          swatch(palette, null),
                          for (final c in palette == AppFlowyRichTextKeys.textColor ? _textColors : _highlights) swatch(palette, c),
                        ]
                      : [
                          b(Icons.format_bold_rounded, 'Bold', _hasAttr(AppFlowyRichTextKeys.bold), () => _es.toggleAttribute(AppFlowyRichTextKeys.bold), k: 'format-bold'),
                          b(Icons.format_italic_rounded, 'Italic', _hasAttr(AppFlowyRichTextKeys.italic), () => _es.toggleAttribute(AppFlowyRichTextKeys.italic), k: 'format-italic'),
                          b(Icons.format_underlined_rounded, 'Underline', _hasAttr(AppFlowyRichTextKeys.underline), () => _es.toggleAttribute(AppFlowyRichTextKeys.underline), k: 'format-underline'),
                          b(Icons.format_color_text_rounded, 'Text color', _hasColor(AppFlowyRichTextKeys.textColor), () => setState(() => _palette = AppFlowyRichTextKeys.textColor), k: 'format-text-color'),
                          b(Icons.format_color_fill_rounded, 'Highlight', _hasColor(AppFlowyRichTextKeys.backgroundColor), () => setState(() => _palette = AppFlowyRichTextKeys.backgroundColor), k: 'format-highlight'),
                          Container(width: 1, height: 24, margin: const EdgeInsets.symmetric(horizontal: 4), color: scheme.outlineVariant),
                          b(Icons.format_list_bulleted_rounded, 'Bulleted list', _isBlock(BulletedListBlockKeys.type), () => _setBlock(BulletedListBlockKeys.type), k: 'format-bullets'),
                          b(Icons.format_list_numbered_rounded, 'Numbered list', _isBlock(NumberedListBlockKeys.type), () => _setBlock(NumberedListBlockKeys.type), k: 'format-numbers'),
                          b(Icons.format_quote_rounded, 'Quote', _isBlock(QuoteBlockKeys.type), () => _setBlock(QuoteBlockKeys.type), k: 'format-quote'),
                          b(Icons.format_clear_rounded, 'Clear formatting', false, _clear, k: 'format-clear'),
                        ],
                ),
              ),
            ),
            b(Icons.close_rounded, 'Hide format bar', false, () {
              setState(() => _palette = null);
              widget.onCloseToolbar?.call();
            }, k: 'format-close'),
          ],
        ),
      ),
    );
  }

  late final List<CommandShortcutEvent> _commands = [
    CommandShortcutEvent(
      key: 'paste image from clipboard',
      command: 'ctrl+v',
      getDescription: () => 'Paste an image',
      handler: _pasteImage,
    ),
    CommandShortcutEvent(
      key: 'close composer',
      command: 'escape',
      getDescription: () => 'Close',
      handler: (_) {
        if (widget.onEscape == null) return KeyEventResult.ignored;
        widget.onEscape!();
        return KeyEventResult.handled;
      },
    ),
    CommandShortcutEvent(
      key: 'send message',
      command: 'ctrl+enter',
      getDescription: () => 'Send',
      handler: (_) {
        widget.onSend?.call();
        return KeyEventResult.handled;
      },
    ),
    CommandShortcutEvent(key: 'underline', command: 'ctrl+u', getDescription: () => 'Underline', handler: (es) {
      es.toggleAttribute(AppFlowyRichTextKeys.underline);
      return KeyEventResult.handled;
    }),
    ...standardCommandShortcutEvents,
  ];

  /// The standard paste runs when the clipboard has text. When it holds
  /// only an image (a screenshot), the image is written to the app's
  /// compose-images folder and inserted as a block.
  KeyEventResult _pasteImage(EditorState es) {
    () async {
      final text = await Pasteboard.text;
      if (text != null && text.trim().isNotEmpty) return;
      final bytes = await Pasteboard.image;
      if (bytes == null || bytes.isEmpty) return;
      final dir = Directory(p.join((await getApplicationSupportDirectory()).path, 'compose-images'));
      await dir.create(recursive: true);
      final file = File(p.join(dir.path, 'pasted-${DateTime.now().millisecondsSinceEpoch}.png'));
      await file.writeAsBytes(bytes);
      if (mounted) await es.insertImageNode(file.path);
    }();
    return KeyEventResult.ignored;
  }



  bool _hasAttr(String key) {
    final sel = _es.selection;
    if (sel == null) return false;
    if (sel.isCollapsed) return _es.toggledStyle[key] == true || (_es.getDeltaAttributeValueInSelection<bool>(key, sel) ?? false);
    return _es.getDeltaAttributeValueInSelection<bool>(key, sel) ?? false;
  }

  Node? _currentNode() {
    final sel = _es.selection;
    if (sel == null) return null;
    return _es.getNodeAtPath(sel.start.path);
  }

  bool _isBlock(String type, {int? level}) {
    final n = _currentNode();
    if (n == null || n.type != type) return false;
    return level == null || n.attributes[HeadingBlockKeys.level] == level;
  }

  Future<void> _setBlock(String type, {int? level}) async {
    final already = _isBlock(type, level: level);
    await _es.formatNode(null, (node) {
      final delta = node.delta?.toJson() ?? [];
      if (already) return node.copyWith(type: ParagraphBlockKeys.type, attributes: {blockComponentDelta: delta});
      return node.copyWith(type: type, attributes: {blockComponentDelta: delta, HeadingBlockKeys.level: ?level});
    });
    _es.selection = _es.selection;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    // The phone's look: Gmail's writing area.
    final look = PhoneLook.of(context);
    // The phone's own text size setting, which the editor does not follow
    // by itself: what is typed is as large as everything else on the screen.
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    // A line started with Enter sits right under the one before it, as a
    // wrapped line does: no space of its own above or below.
    final single = standardBlockComponentConfiguration.copyWith(padding: (_) => EdgeInsets.zero);
    // The editor puts its padding around every line started with Enter, not
    // around the page: only the sides go there. The space above the first
    // line and below the last is the page's own (the header and footer).
    final sides = EdgeInsets.symmetric(horizontal: look != null ? 16 : 4);
    final words = TextStyleConfiguration(
      // Every line is the same height, the first and last of a paragraph
      // too, so Enter and a wrapped line are spaced alike.
      applyHeightToFirstAscent: true,
      applyHeightToLastDescent: true,
      text: text.bodyLarge!.copyWith(fontSize: look != null ? 16 : (widget.touch ? 17 : 15), height: 1.5, color: scheme.onSurface),
      bold: const TextStyle(fontWeight: FontWeight.w700),
      href: TextStyle(color: scheme.primary, decoration: TextDecoration.underline),
      code: TextStyle(fontFamily: widget.touch ? 'monospace' : 'Cascadia Mono', backgroundColor: scheme.surfaceContainerHigh),
    );
    // The editor works differently under a finger than under a mouse; it
    // is told which it is, so a phone gets its own cursor handles.
    final style = widget.touch
        ? EditorStyle.mobile(
            padding: sides,
            textSpanDecorator: look != null ? _spans : null,
            cursorColor: scheme.primary,
            dragHandleColor: scheme.primary,
            selectionColor: scheme.primary.withValues(alpha: 0.22),
            textStyleConfiguration: words,
            textScaleFactor: scale,
          )
        : EditorStyle.desktop(
            padding: sides,
            cursorColor: scheme.primary,
            selectionColor: scheme.primary.withValues(alpha: 0.22),
            textStyleConfiguration: words,
            textScaleFactor: scale,
          );

    final editor = AppFlowyEditor(
      editorState: _es,
      editorStyle: style,
      autoFocus: widget.autoFocus,
      focusNode: widget.focusNode,
      header: SizedBox(height: look != null ? 12 : 8),
      footer: const SizedBox(height: 12),
      // In the new look "Compose email" is the one hint; the editor's own
      // ("Enter a / to insert a block") stays out of its way.
      blockComponentBuilders: look == null
          ? standardBlockComponentBuilderMap
          : {
              ...standardBlockComponentBuilderMap,
              ParagraphBlockKeys.type: ParagraphBlockComponentBuilder(configuration: single, showPlaceholder: (_, _) => false),
              BulletedListBlockKeys.type: BulletedListBlockComponentBuilder(configuration: single.copyWith(placeholderText: (_) => AppFlowyEditorL10n.current.listItemPlaceholder)),
              NumberedListBlockKeys.type: NumberedListBlockComponentBuilder(configuration: single.copyWith(placeholderText: (_) => AppFlowyEditorL10n.current.listItemPlaceholder)),
            },
      characterShortcutEvents: standardCharacterShortcutEvents,
      commandShortcutEvents: _commands,
    );
    // The formatting bar sits flat along the bottom of the writing area and
    // only when asked for, so it never covers what is being written.
    if (look != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListenableBuilder(
              listenable: widget.controller,
              child: editor,
              builder: (context, child) => Stack(
                children: [
                  Positioned.fill(child: child!),
                  if (widget.controller.showsHint)
                    Positioned(
                      left: 16,
                      top: 12,
                      child: IgnorePointer(child: Text('Compose email', key: const ValueKey('compose-hint'), style: words.text.copyWith(color: scheme.onSurfaceVariant))),
                    ),
                ],
              ),
            ),
          ),
          if (widget.showToolbar) _gmailBar(scheme, look),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: editor),
        if (widget.showToolbar)
          Container(
            key: const ValueKey('format-bar'),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6)))),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            child: ValueListenableBuilder<Selection?>(
              valueListenable: _es.selectionNotifier,
              builder: (context, _, _) => SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _tool(Icons.format_bold_rounded, 'Bold (Ctrl+B)', _hasAttr(AppFlowyRichTextKeys.bold), () => _es.toggleAttribute(AppFlowyRichTextKeys.bold)),
                    _tool(Icons.format_italic_rounded, 'Italic (Ctrl+I)', _hasAttr(AppFlowyRichTextKeys.italic), () => _es.toggleAttribute(AppFlowyRichTextKeys.italic)),
                    _tool(Icons.format_underlined_rounded, 'Underline (Ctrl+U)', _hasAttr(AppFlowyRichTextKeys.underline), () => _es.toggleAttribute(AppFlowyRichTextKeys.underline)),
                    _tool(Icons.strikethrough_s_rounded, 'Strikethrough', _hasAttr(AppFlowyRichTextKeys.strikethrough), () => _es.toggleAttribute(AppFlowyRichTextKeys.strikethrough)),
                    _divider(scheme),
                    _tool(Icons.title_rounded, 'Heading', _isBlock(HeadingBlockKeys.type, level: 1), () => _setBlock(HeadingBlockKeys.type, level: 1)),
                    _tool(Icons.text_fields_rounded, 'Subheading', _isBlock(HeadingBlockKeys.type, level: 2), () => _setBlock(HeadingBlockKeys.type, level: 2)),
                    _tool(Icons.format_list_bulleted_rounded, 'Bulleted list', _isBlock(BulletedListBlockKeys.type), () => _setBlock(BulletedListBlockKeys.type)),
                    _tool(Icons.format_list_numbered_rounded, 'Numbered list', _isBlock(NumberedListBlockKeys.type), () => _setBlock(NumberedListBlockKeys.type)),
                    _tool(Icons.format_quote_rounded, 'Quote', _isBlock(QuoteBlockKeys.type), () => _setBlock(QuoteBlockKeys.type)),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _tool(IconData icon, String tooltip, bool active, VoidCallback onPressed) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: tooltip,
      isSelected: active,
      onPressed: onPressed,
      iconSize: 20,
      visualDensity: VisualDensity.compact,
      style: IconButton.styleFrom(
        foregroundColor: scheme.onSurfaceVariant,
        backgroundColor: active ? scheme.secondaryContainer : null,
      ),
      icon: AppIcon(icon),
    );
  }

  Widget _divider(ColorScheme scheme) => Container(width: 1, height: 20, margin: const EdgeInsets.symmetric(horizontal: 6), color: scheme.outlineVariant);
}

/// Keyboard shortcut summary shown in Settings → Keyboard.
const List<(String, String)> composeShortcutDescriptions = [
  ('Ctrl+Enter', 'Send'),
  ('Ctrl+B / I / U', 'Bold / Italic / Underline'),
  ('# , - , 1. at line start', 'Heading, bulleted list, numbered list'),
];
