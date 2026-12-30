import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/compose_state.dart';
import '../../../app/conversation_state.dart';
import '../../../app/layout.dart';
import '../../../app/people_state.dart';
import '../../../app/search_state.dart';
import '../../../store/database.dart';
import '../../../store/thread_queries.dart';
import '../../../sync/row_actions.dart';
import '../../phone/phone_parts.dart';
import '../../theme/phone_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/tonal_avatar.dart';
import 'compose/reply_composer.dart';
import 'files/files_panel.dart';
import 'message_card.dart';
import 'people_list_pane.dart';
import 'search_results_view.dart' show markTerms, markedSpan;
import 'thread_actions.dart';
import 'thread_view_panel.dart';

/// Right pane of Chats (spec 4.3, 5.3): the selected row's conversation,
/// grouped by day, one card per thread; tapping a collapsed card expands
/// its messages inline; "View thread" opens the cross-participant overlay.
class ConversationPane extends ConsumerWidget {
  const ConversationPane({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final selectedKey = ref.watch(selectedRowProvider);
    final rows = ref.watch(peopleRowsProvider).value ?? const [];
    final row = rows.where((r) => r.rowKey == selectedKey).firstOrNull;
    final messages = ref.watch(selectedRowMessagesProvider);
    final openThread = ref.watch(openThreadProvider);
    final filesOpen = ref.watch(filesPanelOpenProvider);
    final convSearch = ref.watch(conversationSearchProvider);
    final matches = ref.watch(conversationMatchesProvider).value;
    if (ref.read(autoFilesProvider) && row != null && !_autoFilesOpened) {
      _autoFilesOpened = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => ref.read(filesPanelOpenProvider.notifier).open());
    }
    // Opening a chat shows every thread closed, one line each; one opens
    // (and is marked read) when it is tapped.
    ref.listen(selectedRowMessagesProvider, (prev, next) {
      // While loading, the value is still the previous chat's list.
      if (next.isLoading) return;
      final list = next.value;
      final key = ref.read(selectedRowProvider);
      if (list == null || list.isEmpty || key == null || ref.read(_newestOpenedForProvider) == key) return;
      ref.read(_newestOpenedForProvider.notifier).set(key);
      // The chat's recent mail downloads behind the list, ready to open.
      unawaited(prefetchBodies((id) => ref.read(messageBodyProvider(id).future), list));
    });
    ref.listen(selectedRowProvider, (prev, next) {
      if (prev != next) {
        ref.read(replyRequestProvider.notifier).close();
        ref.read(filesPanelOpenProvider.notifier).close();
        ref.read(conversationSearchProvider.notifier).close();
      }
    });

    final phoneReply = row != null && ref.watch(replyRequestProvider) != null && isCompactLayout(context, ref);
    final look = PhoneLook.of(context);
    return Padding(
      // Runs to the window's own edges: no inset border of its own.
      padding: EdgeInsets.zero,
      child: Material(
        color: look?.page ?? scheme.surfaceContainerLow,
        borderRadius: BorderRadius.zero,
        clipBehavior: Clip.antiAlias,
        // A selection can go stale when its messages vanish from the server
        // (deleted elsewhere) or get re-filed; fall back to the empty state
        // rather than showing a raw row key.
        child: selectedKey == null || (row == null && (messages.value?.isEmpty ?? false))
            ? const EmptyState(icon: Icons.chat_bubble_outline_rounded, title: 'Pick a person', message: 'Their whole conversation with you will show here.')
            : Stack(
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Gmail's top bar: back, who it is, then search, files and "mark all read".
                      if (look != null && !phoneReply)
                        PhoneAppBar(
                          onBack: PhoneBack.of(context),
                          backKey: phoneBackKey,
                          titleWidget: Row(
                            children: [
                              if (row != null) ...[rowAvatar(row, size: 32), const SizedBox(width: 10)],
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(row?.title ?? _titleFromMessages(messages.value), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w500, color: scheme.onSurface)),
                                    if (row != null)
                                      Text(
                                        [if (!row.isGroup && row.identityKey != row.title) row.identityKey, '${row.total} message${row.total == 1 ? '' : 's'}'].join(' · '),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          actions: [
                            IconButton(
                              key: const ValueKey('conversation-search-button'),
                              tooltip: convSearch == null ? 'Search in conversation' : 'Close search',
                              isSelected: convSearch != null,
                              onPressed: () {
                                final n = ref.read(conversationSearchProvider.notifier);
                                convSearch == null ? n.open() : n.close();
                              },
                              icon: const AppIcon(Icons.search_rounded),
                            ),
                            IconButton(key: const ValueKey('files-button'), tooltip: 'Files', onPressed: row == null ? null : () => ref.read(filesPanelOpenProvider.notifier).open(), icon: const AppIcon(Icons.folder_outlined)),
                            IconButton(
                              tooltip: row?.unread == 0 ? 'All read' : 'Mark all as read',
                              onPressed: row == null || row.unread == 0 ? null : () => ref.read(rowActionsProvider).markRowRead(row.rowKey),
                              icon: const AppIcon(Icons.mark_email_read_outlined),
                            ),
                          ],
                        ),
                      if (!phoneReply && look == null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 14, 12, 8),
                        child: Row(
                          children: [
                            if (row != null) rowAvatar(row, size: 32),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(row?.title ?? _titleFromMessages(messages.value), style: text.titleLarge, overflow: TextOverflow.ellipsis),
                                  if (row != null && !row.isGroup && row.identityKey != row.title)
                                    Text(row.identityKey, style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant), overflow: TextOverflow.ellipsis),
                                ],
                              ),
                            ),
                            if (row != null) Text('${row.total} message${row.total == 1 ? '' : 's'}', style: text.labelMedium!.copyWith(color: scheme.onSurfaceVariant)),
                            IconButton(
                              key: const ValueKey('conversation-search-button'),
                              tooltip: convSearch == null ? 'Search in conversation' : 'Close search',
                              isSelected: convSearch != null,
                              onPressed: () {
                                final n = ref.read(conversationSearchProvider.notifier);
                                convSearch == null ? n.open() : n.close();
                              },
                              icon: const AppIcon(Icons.search_rounded),
                            ),
                            IconButton(
                              key: const ValueKey('files-button'),
                              tooltip: 'Files',
                              onPressed: row == null ? null : () => ref.read(filesPanelOpenProvider.notifier).open(),
                              icon: const AppIcon(Icons.folder_outlined),
                            ),
                            IconButton(
                              tooltip: row?.unread == 0 ? 'All read' : 'Mark all as read',
                              onPressed: row == null || row.unread == 0 ? null : () => ref.read(rowActionsProvider).markRowRead(row.rowKey),
                              icon: const AppIcon(Icons.mark_email_read_outlined),
                            ),
                          ],
                        ),
                      ),
                      if (convSearch != null && !phoneReply) _ConversationSearchBar(query: convSearch, matchCount: matches?.length),
                      if (!phoneReply)
                      Expanded(
                        child: messages.when(
                          loading: () => const Center(child: CircularProgressIndicator()),
                          error: (e, _) => Center(child: Text('$e')),
                          data: (list) {
                            if (list.isEmpty) return const EmptyState(icon: Icons.mark_email_read_outlined, title: 'Nothing here', message: 'No messages in this conversation.');
                            final visible = matches == null ? list : list.where((m) => matches.contains(m.id)).toList();
                            if (visible.isEmpty) {
                              return const EmptyState(icon: Icons.search_off_rounded, title: 'No matches here', message: 'Nothing in this conversation matches.');
                            }
                            return _ThreadedList(messages: visible, forceExpanded: matches != null);
                          },
                        ),
                      ),
                      // On a phone an open reply has the whole screen above the keyboard.
                      if (row != null && phoneReply)
                        Expanded(child: ReplyComposer(row: row, messages: messages.value ?? const [], fill: true))
                      else if (row != null)
                        ReplyComposer(row: row, messages: messages.value ?? const []),
                    ],
                  ),
                  if (openThread != null) ThreadViewPanel(threadKey: openThread),
                  if (filesOpen && row != null) FilesPanel(row: row),
                ],
              ),
      ),
    );
  }
}

/// Title for a row that is no longer in the list (hidden by a filter):
/// the other party's name from its messages.
String _titleFromMessages(List<Message>? list) {
  final m = list?.where((m) => !m.isFromMe).firstOrNull ?? list?.firstOrNull;
  if (m == null) return 'Conversation';
  return m.fromName.isNotEmpty ? m.fromName : m.fromAddress;
}

bool _autoExpanded = false;
bool _autoFilesOpened = false;

/// Groups the row's messages by day, then by thread key within a day.
/// Inline search field under the conversation header (spec 4.6).
class _ConversationSearchBar extends ConsumerStatefulWidget {
  const _ConversationSearchBar({required this.query, required this.matchCount});
  final String query;
  final int? matchCount;

  @override
  ConsumerState<_ConversationSearchBar> createState() => _ConversationSearchBarState();
}

class _ConversationSearchBarState extends ConsumerState<_ConversationSearchBar> {
  late final _controller = TextEditingController(text: widget.query);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final count = widget.matchCount;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 12, 8),
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => ref.read(conversationSearchProvider.notifier).close()},
        child: Row(
          children: [
            Expanded(
              child: SearchBar(
                key: const ValueKey('conversation-search-field'),
                controller: _controller,
                autoFocus: true,
                hintText: 'Search this conversation',
                leading: const AppIcon(Icons.search_rounded, size: 20),
                constraints: const BoxConstraints(minHeight: 40, maxHeight: 40),
                onChanged: (v) => ref.read(conversationSearchProvider.notifier).set(v),
                trailing: [
                  if (widget.query.trim().isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Text(
                        count == null ? '…' : '$count match${count == 1 ? '' : 'es'}',
                        style: text.labelMedium!.copyWith(color: count == 0 ? scheme.error : scheme.onSurfaceVariant),
                      ),
                    ),
                ],
              ),
            ),
            IconButton(tooltip: 'Close (Esc)', onPressed: () => ref.read(conversationSearchProvider.notifier).close(), icon: const AppIcon(Icons.close_rounded)),
          ],
        ),
      ),
    );
  }
}

class _ThreadedList extends ConsumerWidget {
  const _ThreadedList({required this.messages, this.forceExpanded = false});
  final List<Message> messages;

  /// In-conversation search: every (matching) card shows its messages.
  final bool forceExpanded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Family argument must be value-equal across builds, so the keys are
    // joined into one sorted string rather than passed as a List.
    final keyArg = (messages.map((m) => m.threadKey ?? 'm:${m.id}').toSet().toList()..sort()).join('\n');
    final counts = ref.watch(_threadCountsProvider(keyArg)).value ?? const <String, int>{};
    final expanded = ref.watch(expandedMessagesProvider);
    final highlight = ref.watch(conversationHighlightProvider);
    final scrollTo = ref.watch(scrollToMessageProvider);
    if (scrollTo != null && messages.any((m) => m.id == scrollTo)) {
      final target = messages.firstWhere((m) => m.id == scrollTo);
      final key = _cardKey(_cardId(target));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = key.currentContext;
        if (ctx != null) Scrollable.ensureVisible(ctx, alignment: 0.1, duration: const Duration(milliseconds: 250));
        ref.read(scrollToMessageProvider.notifier).clear();
      });
    }
    if (ref.read(autoOpenFirstProvider) && expanded.isEmpty && messages.isNotEmpty && !_autoExpanded) {
      _autoExpanded = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => ref.read(expandedMessagesProvider.notifier).expand(messages.first.id));
    }

    // Build day sections, newest day first; within a day newest thread first.
    final sections = <_DaySection>[];
    for (final m in messages) {
      final ts = (m.date ?? m.internalDate ?? DateTime.fromMillisecondsSinceEpoch(0)).toLocal();
      final day = DateTime(ts.year, ts.month, ts.day);
      var sec = sections.where((s) => s.day == day).firstOrNull;
      if (sec == null) {
        sec = _DaySection(day);
        sections.add(sec);
      }
      final key = m.threadKey ?? 'm:${m.id}';
      sec.threads.putIfAbsent(key, () => []).add(m);
    }

    final phone = PhoneLook.of(context) != null;
    final items = <Widget>[];
    for (final sec in sections) {
      items.add(Padding(
        padding: phone ? const EdgeInsets.fromLTRB(16, 14, 16, 6) : const EdgeInsets.fromLTRB(8, 12, 8, 6),
        child: Text(
          _dayLabel(sec.day),
          style: phone ? TextStyle(fontSize: 12, fontWeight: FontWeight.w500, letterSpacing: 0.3, color: Theme.of(context).colorScheme.onSurfaceVariant) : Theme.of(context).textTheme.labelSmall!.copyWith(letterSpacing: 1),
        ),
      ));
      final keys = sec.threads.keys.toList();
      for (final e in sec.threads.entries) {
        final msgs = e.value;
        final isExpanded = forceExpanded || msgs.any((m) => expanded.contains(m.id));
        items.add(Padding(
          key: _cardKey('${sec.day.millisecondsSinceEpoch}|${e.key}'),
          padding: phone ? EdgeInsets.fromLTRB(8, 0, 8, e.key == keys.last ? 0 : 2) : const EdgeInsets.only(bottom: 8),
          child: _ThreadCard(
            first: e.key == keys.first,
            last: e.key == keys.last,
            threadKey: e.key,
            highlight: highlight,
            messages: msgs,
            threadCount: counts[e.key] ?? msgs.length,
            expanded: isExpanded,
            openIds: forceExpanded ? {for (final m in msgs) m.id} : expanded,
            onOpenMessage: (id) => ref.read(expandedMessagesProvider.notifier).expand(id),
            onToggle: () {
              final n = ref.read(expandedMessagesProvider.notifier);
              if (isExpanded) {
                for (final m in msgs) {
                  if (expanded.contains(m.id)) n.toggle(m.id);
                }
              } else {
                // Only the newest email opens; the older ones stay closed,
                // one line each, in order above it.
                n.expand(msgs.first.id);
                for (final m in msgs.where((m) => !m.isSeen && !m.isFromMe)) {
                  ref.read(rowActionsProvider).markMessageRead(m.id);
                }
              }
            },
            onViewThread: () => ref.read(openThreadProvider.notifier).open(e.key),
          ),
        ));
      }
    }

    return ListView(padding: phone ? const EdgeInsets.only(bottom: 12) : const EdgeInsets.fromLTRB(12, 0, 12, 12), children: items);
  }

  static String _dayLabel(DateTime day) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return 'TODAY';
    if (diff == 1) return 'YESTERDAY';
    if (diff < 7) return 'LAST ${const ['MONDAY', 'TUESDAY', 'WEDNESDAY', 'THURSDAY', 'FRIDAY', 'SATURDAY', 'SUNDAY'][day.weekday - 1]}';
    return '${const ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'][day.month - 1]} ${day.day}${day.year == now.year ? '' : ', ${day.year}'}';
  }
}

/// One key per thread card (a thread can show under more than one day), kept
/// for the session. The same key object every build means a card, and the
/// email open inside it, survives redraws instead of being built again from
/// scratch (each rebuild reloaded the email: a visible flash).
final _cardKeys = <String, GlobalKey>{};
GlobalKey _cardKey(String id) => _cardKeys.putIfAbsent(id, GlobalKey.new);

String _cardId(Message m) {
  final ts = (m.date ?? m.internalDate ?? DateTime.fromMillisecondsSinceEpoch(0)).toLocal();
  return '${DateTime(ts.year, ts.month, ts.day).millisecondsSinceEpoch}|${m.threadKey ?? 'm:${m.id}'}';
}

class _DaySection {
  _DaySection(this.day);
  final DateTime day;
  final Map<String, List<Message>> threads = {};
}

final _threadCountsProvider = FutureProvider.family<Map<String, int>, String>((ref, joined) => ref.watch(databaseProvider).threadCounts(joined.isEmpty ? const [] : joined.split('\n')));

/// Collapsed: subject, count pill, latest sender and preview, time.
/// Expanded: the messages of this row in the thread, oldest at the top;
/// the ones not opened show as one line each, the newest opens in full.
class _ThreadCard extends StatelessWidget {
  const _ThreadCard({
    required this.threadKey,
    required this.messages,
    required this.threadCount,
    required this.expanded,
    this.openIds = const {},
    this.onOpenMessage,
    required this.onToggle,
    required this.onViewThread,
    this.highlight = const [],
    this.first = false,
    this.last = false,
  });

  /// On the phone: whether this box is at an end of its day's group, where
  /// the corners are large.
  final bool first;
  final bool last;

  final String threadKey;
  final List<Message> messages;
  final int threadCount;
  final bool expanded;

  /// Messages shown in full; the rest of an open card show as one line.
  final Set<int> openIds;
  final ValueChanged<int>? onOpenMessage;
  final VoidCallback onToggle;
  final VoidCallback onViewThread;

  /// In-conversation search terms to mark in the subject and preview.
  final List<String> highlight;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final newest = messages.first;
    final unread = messages.any((m) => !m.isSeen && !m.isFromMe);
    final subject = newest.subject.isEmpty ? '(no subject)' : newest.subject;
    final look = PhoneLook.of(context);
    final subjectStyle = look != null ? TextStyle(fontSize: 16, fontWeight: unread ? FontWeight.w700 : FontWeight.w400, color: scheme.onSurface) : text.titleMedium!.copyWith(fontWeight: unread ? FontWeight.w700 : FontWeight.w600);

    return Material(
      color: look != null ? (expanded || unread ? look.row : look.rowRead) : (expanded ? scheme.surfaceContainerLowest : scheme.surfaceContainer),
      borderRadius: look != null ? segRadius(first: first, last: last) : BorderRadius.circular(AppShapes.lgIncreased),
      clipBehavior: Clip.antiAlias,
      child: AnimatedSize(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              key: ValueKey('thread-card-${newest.id}'),
              onTap: onToggle,
              child: Padding(
                padding: look != null ? EdgeInsets.fromLTRB(look.pc ? 12 : 16, 12, 4, 12) : const EdgeInsets.fromLTRB(14, 12, 12, 12),
                child: Row(
                  children: [
                    // On the PC a small arrow at the left shows the thread is closed or open.
                    if (look != null && look.pc) ...[
                      AppIcon(expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 20, color: scheme.onSurfaceVariant),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (highlight.isEmpty)
                            Text(subject, style: subjectStyle, maxLines: expanded ? 3 : 1, overflow: TextOverflow.ellipsis)
                          else
                            RichText(
                              maxLines: expanded ? 3 : 1,
                              overflow: TextOverflow.ellipsis,
                              text: markedSpan(markTerms(subject, highlight), subjectStyle.copyWith(color: scheme.onSurface), TextStyle(backgroundColor: scheme.tertiaryContainer, color: scheme.onTertiaryContainer, fontWeight: FontWeight.w700)),
                            ),
                          if (!expanded) ...[
                            const SizedBox(height: 2),
                            Text(
                              '${newest.isFromMe ? 'You' : (newest.fromName.isNotEmpty ? newest.fromName.split(' ').first : newest.fromAddress)}  ${newest.snippet.isNotEmpty ? newest.snippet : ''}'.trimRight(),
                              style: look != null ? TextStyle(fontSize: 14, color: scheme.onSurfaceVariant) : text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    // How many of this chat's messages the card holds; the
                    // rest of the thread is other people's.
                    if (messages.length > 1 && look != null)
                      PhoneTag('${messages.length}')
                    else if (messages.length > 1)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(color: scheme.secondaryContainer, borderRadius: BorderRadius.circular(AppShapes.full)),
                        child: Text('${messages.length}', style: text.labelSmall!.copyWith(color: scheme.onSecondaryContainer, fontWeight: FontWeight.w700, letterSpacing: 0)),
                      ),
                    if (unread && !expanded && look == null) ...[const SizedBox(width: 8), const CountBadge(1)],
                    const SizedBox(width: 8),
                    Text(
                      relativeTime(newest.date ?? newest.internalDate),
                      style: look != null ? TextStyle(fontSize: 12, fontWeight: unread ? FontWeight.w700 : FontWeight.w400, color: unread ? scheme.onSurface : scheme.onSurfaceVariant) : text.labelSmall!.copyWith(color: unread ? scheme.primary : scheme.onSurfaceVariant, letterSpacing: 0),
                    ),
                    ThreadMenuButton(threadKey: threadKey, messages: messages),
                    if (look == null) AppIcon(expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 20, color: scheme.onSurfaceVariant),
                  ],
                ),
              ),
            ),
            if (expanded)
              Padding(
                padding: look != null ? const EdgeInsets.fromLTRB(16, 0, 8, 14) : const EdgeInsets.fromLTRB(14, 0, 14, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = messages.length - 1; i >= 0; i--) ...[
                      if (i != messages.length - 1) Divider(height: 24, color: scheme.outlineVariant),
                      if (openIds.contains(messages[i].id))
                        MessageCard(key: ValueKey('message-card-${messages[i].id}'), message: messages[i], threadCount: threadCount, inChat: messages.length, onViewThread: onViewThread)
                      else
                        _CollapsedMessage(message: messages[i], onOpen: () => onOpenMessage?.call(messages[i].id)),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Which chat last had its newest message opened automatically, so it
/// happens once per opening and never undoes the user's own collapsing.
final _newestOpenedForProvider = NotifierProvider<_NewestOpenedFor, String?>(_NewestOpenedFor.new);

class _NewestOpenedFor extends Notifier<String?> {
  @override
  String? build() {
    // Opening another chat, or the same one again later, starts over.
    ref.listen(selectedRowProvider, (prev, next) {
      if (prev != next) state = null;
    });
    return null;
  }

  void set(String? key) => state = key;
}

/// One message of an open card shown as a single line: sender, a line of
/// text, time. Clicking it shows the message in full.
class _CollapsedMessage extends StatelessWidget {
  const _CollapsedMessage({required this.message, required this.onOpen});
  final Message message;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final sender = message.isFromMe ? 'You' : (message.fromName.isNotEmpty ? message.fromName : message.fromAddress);
    final unread = !message.isSeen && !message.isFromMe;
    final when = message.date ?? message.internalDate;
    return InkWell(
      key: ValueKey('collapsed-message-${message.id}'),
      borderRadius: BorderRadius.circular(AppShapes.sm),
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            TonalAvatar(identityKey: message.isFromMe ? 'me' : message.fromContactKey, name: sender, size: 28),
            const SizedBox(width: 10),
            Text(sender, style: text.labelLarge!.copyWith(fontWeight: unread ? FontWeight.w700 : FontWeight.w600)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message.snippet.isNotEmpty ? message.snippet : message.subject,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
            if (when != null) ...[
              const SizedBox(width: 10),
              Text(relativeTime(when), style: text.labelSmall!.copyWith(color: scheme.onSurfaceVariant)),
            ],
          ],
        ),
      ),
    );
  }
}
