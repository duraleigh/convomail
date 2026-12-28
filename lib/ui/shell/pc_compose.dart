import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/compose_state.dart';
import '../screens/chats/compose/compose_form.dart';
import '../screens/chats/compose/compose_pane.dart' show composeDraftProvider;
import '../theme/phone_theme.dart';
import '../widgets/app_icon.dart';

/// The PC's writing window: a new email is written in a small window at
/// the bottom right, over the page you are on, as on Gmail on the web. The
/// two arrows in its title make it large; the line folds it down to its
/// title; the x closes it (what was written is kept as a draft).
class PcComposeWindow extends ConsumerStatefulWidget {
  const PcComposeWindow({super.key});

  @override
  ConsumerState<PcComposeWindow> createState() => _PcComposeWindowState();
}

class _PcComposeWindowState extends ConsumerState<PcComposeWindow> {
  bool _large = false;
  bool _folded = false;
  /// What was last typed as the subject; null until something is.
  String? _title;

  @override
  Widget build(BuildContext context) {
    final request = ref.watch(composeProvider);
    // A new email starts in the small window, open.
    ref.listen(composeProvider, (prev, next) {
      if (next != null && !identical(prev, next)) {
        setState(() {
          _folded = false;
          _large = false;
          _title = null;
        });
      }
    });
    if (request == null) return const SizedBox.shrink();
    final look = PhoneLook.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final draft = ref.watch(composeDraftProvider(request.draftId));
    void close() => ref.read(composeProvider.notifier).close();
    // The top line is the subject: what is typed, or what the email came with.
    final shown = (_title ?? (request.isPrefilled ? request.subject : (draft.value?.subject ?? request.subject))).trim();

    Widget button(String key, IconData icon, String tip, VoidCallback onTap) => IconButton(
          key: ValueKey(key),
          tooltip: tip,
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints.tightFor(width: 32, height: 32),
          padding: EdgeInsets.zero,
          icon: AppIcon(icon, size: 18, color: scheme.onSurfaceVariant),
          onPressed: onTap,
        );

    final header = Material(
      color: look.bar,
      child: InkWell(
        // A click on the title folds the window, and opens it again.
        onTap: () => setState(() => _folded = !_folded),
        child: SizedBox(
          height: 44,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 8, 0),
            child: Row(
              children: [
                Expanded(child: Text(shown.isEmpty ? 'New message' : shown, key: const ValueKey('compose-title'), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: scheme.onSurface))),
                if (!_folded) button('compose-fold', Icons.remove_rounded, 'Fold down', () => setState(() => _folded = true)),
                button('compose-large', _large && !_folded ? Icons.close_fullscreen_rounded : Icons.open_in_full_rounded, _folded ? 'Open' : (_large ? 'Make small' : 'Make large'), () => setState(() {
                      if (_folded) {
                        _folded = false;
                      } else {
                        _large = !_large;
                      }
                    })),
                button('compose-window-close', Icons.close_rounded, 'Close (Esc)', close),
              ],
            ),
          ),
        ),
      ),
    );

    final form = draft.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('$e')),
      data: (d) => ComposeForm(
        // A new key per request, so a fresh Ctrl+N after a send starts
        // clean; a message that came with something in it keeps its form
        // while it is written.
        key: ValueKey(request.isPrefilled ? 'compose-${request.hashCode}' : 'compose-${request.hashCode}-${d?.id}'),
        request: request,
        existingDraft: request.isPrefilled ? null : d,
        onClose: close,
        onSubject: (s) {
          if (!mounted || s == _title) return;
          // The form may say so while it is being built.
          if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) setState(() => _title = s);
            });
          } else {
            setState(() => _title = s);
          }
        },
      ),
    );

    final large = _large && !_folded;
    final window = Material(
      key: const ValueKey('compose-window'),
      color: look.card,
      elevation: 12,
      shadowColor: Colors.black,
      shape: RoundedRectangleBorder(
        borderRadius: large ? BorderRadius.circular(16) : const BorderRadius.vertical(top: Radius.circular(16)),
        side: BorderSide(color: look.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          // Folded, the form stays alive behind the title: nothing is lost.
          Expanded(child: Offstage(offstage: _folded, child: TickerMode(enabled: !_folded, child: form))),
        ],
      ),
    );

    return LayoutBuilder(
      builder: (context, box) {
        if (large) {
          final side = box.maxWidth > 1000 ? 120.0 : 24.0;
          return Stack(
            children: [
              Positioned.fill(child: GestureDetector(onTap: () => setState(() => _large = false), child: ColoredBox(color: Colors.black.withValues(alpha: 0.32)))),
              Positioned(left: side, right: side, top: 28, bottom: 40, child: window),
            ],
          );
        }
        final width = _folded ? 320.0 : (box.maxWidth - 56).clamp(320.0, 580.0);
        final height = _folded ? 44.0 : (box.maxHeight - 16).clamp(300.0, 620.0);
        return Stack(children: [Positioned(right: 28, bottom: 0, width: width, height: height, child: window)]);
      },
    );
  }
}
