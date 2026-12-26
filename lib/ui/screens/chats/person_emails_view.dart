import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/person_list.dart';
import '../../../store/database.dart';
import '../../phone/phone_parts.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/tonal_avatar.dart';
import 'people_list_pane.dart' show relativeTime;

/// The left column while a person picked from the search bar is shown:
/// every email in your conversation with them, newest first. Clicking one
/// opens it on the right.
class PersonEmailsView extends ConsumerWidget {
  const PersonEmailsView({super.key, required this.pick});
  final PersonPick pick;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final emails = ref.watch(personEmailsProvider(pick.rowKey));
    final list = emails.value ?? const <Message>[];
    if (emails.isLoading && list.isEmpty) return const Center(child: CircularProgressIndicator());
    if (list.isEmpty) return const EmptyState(icon: Icons.mail_outline_rounded, title: 'No emails', message: 'Nothing with this person is in your mail.');
    return ListView.builder(
      key: ValueKey('person-emails-${pick.rowKey}'),
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: list.length,
      itemBuilder: (context, i) {
        final m = list[i];
        final sender = m.isFromMe ? 'You' : (m.fromName.isNotEmpty ? m.fromName : m.fromAddress);
        final unread = !m.isSeen && !m.isFromMe;
        return PhoneSegItem(
          key: ValueKey('person-email-${m.id}'),
          first: i == 0,
          last: i == list.length - 1,
          read: !unread,
          picked: m.id == pick.opened,
          child: PhoneMailRow(
            onTap: () => openPersonEmail(ref.read, pick.rowKey, m.id),
            leading: TonalAvatar(identityKey: m.isFromMe ? 'me' : m.fromContactKey, name: sender, size: 40),
            name: sender,
            unread: unread,
            date: relativeTime(m.date ?? m.internalDate),
            subject: m.subject.isEmpty ? '(no subject)' : m.subject,
            snippet: m.snippet.trim().isEmpty ? null : m.snippet.trim(),
          ),
        );
      },
    );
  }
}

/// How many emails the picked person's list holds, for the bar above it.
int personEmailCount(WidgetRef ref, PersonPick pick) => ref.watch(personEmailsProvider(pick.rowKey)).value?.length ?? 0;
