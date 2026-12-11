import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/compose_state.dart';
import '../../app/layout.dart';
import '../../app/people_state.dart';
import '../../app/settings.dart';
import '../shell/split_pane.dart';
import '../theme/phone_theme.dart';
import '../theme/tokens.dart';
import '../widgets/empty_state.dart';
import 'chats/compose/compose_pane.dart';
import 'chats/conversation_pane.dart';
import 'chats/people_list_pane.dart';

/// Chats destination: the People list in the middle pane and the selected
/// conversation on the right (spec 5.3).
class ChatsScreen extends ConsumerWidget {
  const ChatsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final compact = isCompactLayout(context, ref);
    // On the PC a new email is written in its own small window, over the
    // page (see PcComposeWindow), unless the window is too narrow for that.
    final compose = (PhoneLook.of(context)?.pc ?? false) && !compact ? null : ref.watch(composeProvider);
    return SplitPane(
      // On a phone: the list of people, then one conversation (or a new message).
      compact: compact,
      // On the phone a conversation, and a new email, draw Gmail's top bar themselves.
      detailOwnsBar: PhoneLook.of(context) != null,
      detailOpen: compose != null || (compact && ref.watch(selectedRowProvider) != null),
      onCloseDetail: () {
        if (ref.read(composeProvider) != null) {
          ref.read(composeProvider.notifier).close();
        } else if (ref.read(replyRequestProvider) != null) {
          // An open reply closes first, then the conversation.
          ref.read(replyRequestProvider.notifier).close();
        } else {
          ref.read(selectedRowProvider.notifier).select(null);
        }
      },
      // The width the user last dragged to.
      initialLeftWidth: ref.watch(settingsProvider.select((s) => s.middlePaneWidth)),
      onLeftWidthChanged: (w) => ref.read(settingsProvider.notifier).setMiddlePaneWidth(w),
      minLeft: AppLayout.middlePaneMin,
      maxLeft: AppLayout.middlePaneMax,
      minRight: AppLayout.rightPaneMin,
      left: const PeopleListPane(),
      right: compose != null
          ? ComposePane(request: compose)
          : (PhoneLook.of(context)?.pc ?? false) && !compact && ref.watch(multiSelectProvider).isNotEmpty
              ? _Picked(count: ref.watch(multiSelectProvider).length)
              : const ConversationPane(),
    );
  }
}

/// Beside the list on the PC while several lines are picked.
class _Picked extends StatelessWidget {
  const _Picked({required this.count});
  final int count;

  @override
  Widget build(BuildContext context) => EmptyState(
        key: const ValueKey('picked-pane'),
        icon: Icons.people_alt_outlined,
        title: count == 1 ? '1 person picked' : '$count people picked',
        message: 'Move them, merge them into one person, mark their mail read, or archive it.',
      );
}
