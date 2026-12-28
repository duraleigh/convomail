import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/compose_state.dart';
import '../../../../store/compose_queries.dart';
import '../../../../store/database.dart';
import '../../../theme/phone_theme.dart';
import '../../../widgets/app_icon.dart';
import 'compose_form.dart';

final latestNewDraftProvider = StreamProvider<Draft?>((ref) => ref.watch(databaseProvider).watchLatestNewDraft());

/// The draft a new-message window opens: the one it names (an email taken
/// back off the schedule), or the newest new-message draft.
final composeDraftProvider = StreamProvider.family<Draft?, int?>((ref, id) => id == null ? ref.watch(databaseProvider).watchLatestNewDraft() : ref.watch(databaseProvider).watchDraft(id));

/// New-message composer that replaces the right pane in place (spec 5.3).
/// Resumes the most recent unsent new-message draft when there is one.
class ComposePane extends ConsumerWidget {
  const ComposePane({super.key, required this.request});
  final ComposeRequest request;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final draft = ref.watch(composeDraftProvider(request.draftId));

    return Padding(
      // Runs to the window's own edges: no inset border of its own.
      padding: EdgeInsets.zero,
      child: Material(
        color: PhoneLook.of(context)?.row ?? scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.zero,
        clipBehavior: Clip.antiAlias,
        child: draft.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text('$e')),
          data: (d) => ComposeForm(
            // A new key per request so a fresh Ctrl+N after a send starts clean.
            // A message that came with something in it keeps its form while
            // it is written: its own draft being saved must not start it over.
            key: ValueKey(request.isPrefilled ? 'compose-${request.hashCode}' : 'compose-${request.hashCode}-${d?.id}'),
            request: request,
            existingDraft: request.isPrefilled ? null : d,
            onClose: () => ref.read(composeProvider.notifier).close(),
            header: Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 8),
              child: Row(
                children: [
                  AppIcon(Icons.edit_outlined, color: scheme.primary),
                  const SizedBox(width: 10),
                  Expanded(child: Text(d != null && !request.isPrefilled ? 'Draft' : 'New message', style: text.titleLarge)),
                  IconButton(tooltip: 'Close (Esc)', onPressed: () => ref.read(composeProvider.notifier).close(), icon: const AppIcon(Icons.close_rounded)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
