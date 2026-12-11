import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../mail/models.dart';
import '../../../../store/compose_queries.dart';
import '../../../../store/database.dart';
import '../../../phone/phone_parts.dart';
import '../../../theme/phone_theme.dart';
import '../../../theme/tokens.dart';
import '../../../widgets/tonal_avatar.dart';

/// Parses `Name <addr>`, `addr`, or a comma/semicolon list into addresses.
/// Returns null when nothing in [input] is a valid address.
List<RemoteAddress>? parseRecipients(String input) {
  final out = <RemoteAddress>[];
  for (final raw in input.split(RegExp(r'[;,]'))) {
    final t = raw.trim();
    if (t.isEmpty) continue;
    final m = RegExp(r'^(?:"?([^"<]*)"?\s*)?<([^>]+)>$').firstMatch(t);
    final address = (m?.group(2) ?? t).trim();
    final name = (m?.group(1) ?? '').trim();
    if (!isValidAddress(address)) continue;
    out.add(RemoteAddress(address, name));
  }
  return out.isEmpty ? null : out;
}

bool isValidAddress(String s) => RegExp(r'^[^\s@<>]+@[^\s@<>]+\.[^\s@<>]+$').hasMatch(s.trim());

/// One recipient line (To / Cc / Bcc): chips for entered addresses and a
/// text field with autocomplete from known contacts (spec 4.4, 5.2 #3).
class RecipientField extends ConsumerStatefulWidget {
  const RecipientField({super.key, required this.label, required this.recipients, required this.onChanged, this.trailing, this.autofocus = false, this.focusNode});

  final String label;
  final List<RemoteAddress> recipients;
  final ValueChanged<List<RemoteAddress>> onChanged;
  final Widget? trailing;
  final bool autofocus;
  final FocusNode? focusNode;

  @override
  ConsumerState<RecipientField> createState() => _RecipientFieldState();
}

class _RecipientFieldState extends ConsumerState<RecipientField> {
  final _controller = TextEditingController();
  late final FocusNode _focus = widget.focusNode ?? FocusNode(debugLabel: 'recipients-${widget.label}');
  double _fieldWidth = 360;

  @override
  void initState() {
    super.initState();
    // The typing space opens when the row is tapped and folds away after.
    _focus.addListener(_focusChanged);
  }

  void _focusChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _focus.removeListener(_focusChanged);
    _controller.dispose();
    if (widget.focusNode == null) _focus.dispose();
    super.dispose();
  }

  void _add(List<RemoteAddress> list) {
    final existing = {for (final r in widget.recipients) r.address.toLowerCase()};
    final merged = [...widget.recipients, ...list.where((a) => !existing.contains(a.address.toLowerCase()))];
    widget.onChanged(merged);
    _controller.clear();
  }

  void _commitText() {
    final parsed = parseRecipients(_controller.text);
    if (parsed != null) _add(parsed);
  }

  void _remove(RemoteAddress a) => widget.onChanged([
    for (final r in widget.recipients)
      if (r != a) r,
  ]);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final db = ref.watch(databaseProvider);
    // The phone's look: Gmail's address line, 56 tall, with outlined chips.
    final gmail = PhoneLook.of(context) != null;
    final lineHeight = gmail ? 56.0 : 44.0;

    return Padding(
      padding: gmail ? const EdgeInsets.fromLTRB(16, 0, 4, 0) : const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (gmail)
            SizedBox(height: 56, child: Align(alignment: Alignment.centerLeft, widthFactor: 1, child: Padding(padding: const EdgeInsets.only(right: 12), child: Text(widget.label, style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)))))
          else
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: SizedBox(
              width: 64,
              child: Text(widget.label, style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)),
            ),
          ),
          Expanded(
            child: RawAutocomplete<RecipientSuggestion>(
              textEditingController: _controller,
              focusNode: _focus,
              displayStringForOption: (o) => o.address,
              optionsBuilder: (v) async {
                final q = v.text.trim();
                if (q.isEmpty) return const Iterable<RecipientSuggestion>.empty();
                final existing = {for (final r in widget.recipients) r.address.toLowerCase()};
                final found = await db.searchRecipients(q);
                return found.where((s) => !existing.contains(s.address.toLowerCase()));
              },
              onSelected: (s) => _add([s.toAddress()]),
              fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
                return LayoutBuilder(
                  builder: (context, constraints) {
                    _fieldWidth = constraints.maxWidth;
                    // On a phone, a row that already has a name keeps to one
                    // line: the space for typing another name is folded to a
                    // sliver at the end, and opens when the row is tapped.
                    final narrow = gmail || constraints.maxWidth < 300;
                    final folded = narrow && widget.recipients.isNotEmpty && !focusNode.hasFocus && controller.text.isEmpty;
                    return GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: focusNode.requestFocus,
                      child: Focus(
                      onKeyEvent: (node, event) {
                        if (event is! KeyDownEvent) return KeyEventResult.ignored;
                        if (event.logicalKey == LogicalKeyboardKey.backspace && controller.text.isEmpty && widget.recipients.isNotEmpty) {
                          _remove(widget.recipients.last);
                          return KeyEventResult.handled;
                        }
                        if (event.logicalKey == LogicalKeyboardKey.tab && controller.text.trim().isNotEmpty) {
                          _commitText();
                        }
                        return KeyEventResult.ignored;
                      },
                      child: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final r in widget.recipients)
                            // Each name stands in a line as tall as the typing
                            // space, so it is level with the label whether or
                            // not the typing space shares its line.
                            SizedBox(
                              height: lineHeight,
                              child: Align(
                                alignment: Alignment.centerLeft,
                                widthFactor: 1,
                                child: ConstrainedBox(
                                // On a phone a long name ends in dots before it pushes anything onto a second line.
                                constraints: BoxConstraints(maxWidth: narrow ? (constraints.maxWidth - 32).clamp(80, 400).toDouble() : double.infinity),
                                child: gmail
                                    ? _GmailChip(key: ValueKey('chip-${widget.label}-${r.address}'), who: r, onRemove: () => _remove(r))
                                    : InputChip(
                              key: ValueKey('chip-${widget.label}-${r.address}'),
                              avatar: TonalAvatar(identityKey: r.address.toLowerCase(), name: r.name.isEmpty ? r.address : r.name, size: 20),
                              label: Text(r.name.isEmpty ? r.address : r.name, style: text.labelLarge!.copyWith(fontWeight: FontWeight.w500)),
                              side: BorderSide(color: scheme.outlineVariant),
                              backgroundColor: scheme.surfaceContainerLow,
                              tooltip: r.address,
                              onDeleted: () => _remove(r),
                              visualDensity: VisualDensity.compact,
                              // The same height on a phone as on a PC, so the row lines up with its label.
                              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: const StadiumBorder(),
                            ),
                                ),
                              ),
                            ),
                          ConstrainedBox(
                            key: ValueKey('recipient-typing-${widget.label}'),
                            constraints: folded ? const BoxConstraints.tightFor(width: 24) : BoxConstraints(minWidth: narrow ? 72 : 160, maxWidth: 420),
                            child: IntrinsicWidth(
                              child: TextField(
                                controller: controller,
                                focusNode: focusNode,
                                autofocus: widget.autofocus,
                                style: text.bodyMedium,
                                decoration: InputDecoration(
                                  isDense: true,
                                  filled: false,
                                  // No underline of its own: the field's rule
                                  // is the thin line under the whole row.
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  hintText: widget.recipients.isEmpty ? 'Name or address' : '',
                                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                                ),
                                keyboardType: TextInputType.emailAddress,
                                onChanged: (v) {
                                  if (v.endsWith(',') || v.endsWith(';') || (v.endsWith(' ') && isValidAddress(v.trim()))) _commitText();
                                },
                                onSubmitted: (_) {
                                  _commitText();
                                  onFieldSubmitted();
                                },
                                onEditingComplete: _commitText,
                                onTapOutside: (_) => _commitText(),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    );
                  },
                );
              },
              optionsViewBuilder: (context, onSelected, options) {
                final width = _fieldWidth.clamp(280.0, 520.0);
                return Align(
                  alignment: Alignment.topLeft,
                  child: Material(
                    elevation: 3,
                    color: scheme.surfaceContainer,
                    borderRadius: BorderRadius.circular(AppShapes.md),
                    clipBehavior: Clip.antiAlias,
                    child: SizedBox(
                      width: width,
                      child: ListView(
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        children: [
                          for (final o in options)
                            ListTile(
                              dense: true,
                              leading: TonalAvatar(identityKey: o.contactKey, name: o.name.isEmpty ? o.address : o.name, size: 32),
                              title: Text(o.name.isEmpty ? o.address : o.name),
                              subtitle: o.name.isEmpty ? null : Text(o.address),
                              onTap: () => onSelected(o),
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          if (widget.trailing != null) gmail ? SizedBox(height: 56, child: Center(child: widget.trailing!)) : Padding(padding: const EdgeInsets.only(top: 4), child: widget.trailing!),
        ],
      ),
    );
  }
}

/// Gmail's chip for one person: a thin outline, their round picture, their
/// name. A tap shows the address and "Remove".
class _GmailChip extends StatelessWidget {
  const _GmailChip({super.key, required this.who, required this.onRemove});
  final RemoteAddress who;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final name = who.name.isEmpty ? who.address : who.name;
    return Material(
      color: Colors.transparent,
      shape: StadiumBorder(side: BorderSide(color: scheme.outline)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () async {
          final box = context.findRenderObject() as RenderBox;
          final at = box.localToGlobal(Offset.zero) & box.size;
          final screen = MediaQuery.sizeOf(context);
          final picked = await showMenu<String>(
            context: context,
            position: RelativeRect.fromLTRB(at.left, at.bottom + 4, screen.width - at.right, 0),
            items: [
              PopupMenuItem(enabled: false, child: Text(who.address, style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant))),
              const PopupMenuItem(value: 'remove', child: MenuLine(Icons.close_rounded, 'Remove')),
            ],
          );
          if (picked == 'remove') onRemove();
        },
        child: SizedBox(
          height: 32,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 12, 0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TonalAvatar(identityKey: who.address.toLowerCase(), name: name, size: 24),
                const SizedBox(width: 8),
                Flexible(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: scheme.onSurface))),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
