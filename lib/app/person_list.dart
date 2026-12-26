import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../store/database.dart';
import '../store/people_queries.dart';
import 'account_scope.dart';
import 'conversation_state.dart';
import 'destinations.dart';
import 'people_state.dart';
import 'search_state.dart';

/// A person picked from the search bar. While set, the left column lists
/// every email in your conversation with them (theirs and yours, as their
/// chat holds them), and [opened] is the one shown on the right.
class PersonPick {
  const PersonPick({required this.rowKey, required this.title, required this.identityKey, this.opened});
  final String rowKey;
  final String title;
  final String identityKey;
  final int? opened;

  PersonPick openedAt(int id) => PersonPick(rowKey: rowKey, title: title, identityKey: identityKey, opened: id);
}

final personListProvider = NotifierProvider<PersonListNotifier, PersonPick?>(PersonListNotifier.new);

class PersonListNotifier extends Notifier<PersonPick?> {
  @override
  PersonPick? build() {
    // A new search, or going to another page, puts the usual list back.
    ref.listen(peopleSearchProvider, (_, next) {
      if (next.trim().isNotEmpty) state = null;
    });
    ref.listen(destinationProvider, (prev, next) {
      if (prev != next) state = null;
    });
    return null;
  }

  void show(PersonPick pick) => state = pick;
  void opened(int id) {
    final s = state;
    if (s != null) state = s.openedAt(id);
  }

  void close() => state = null;
}

/// Every email in one person's conversation, newest first: the same emails
/// their chat shows on the right.
final personEmailsProvider = StreamProvider.family<List<Message>, String>((ref, rowKey) {
  return ref.watch(databaseProvider).watchMessagesForRow(rowKey, accountId: ref.watch(accountScopeProvider));
});

/// Shows one email of the picked person on the right, opened and in view.
void openPersonEmail(T Function<T>(ProviderListenable<T>) read, String rowKey, int messageId) {
  read(selectedRowProvider.notifier).select(rowKey);
  read(expandedMessagesProvider.notifier).expand(messageId);
  read(scrollToMessageProvider.notifier).request(messageId);
  read(personListProvider.notifier).opened(messageId);
}

/// Opens [row]'s list in the left column of Chats, with their newest email
/// on the right.
Future<void> showPersonList(T Function<T>(ProviderListenable<T>) read, PeopleRow row) async {
  read(searchOpenProvider.notifier).close();
  read(conversationSearchProvider.notifier).close();
  await openRow(read, row.rowKey);
  read(personListProvider.notifier).show(PersonPick(rowKey: row.rowKey, title: row.title, identityKey: row.identityKey));
  final emails = await read(databaseProvider).watchMessagesForRow(row.rowKey, accountId: read(accountScopeProvider)).first;
  if (emails.isNotEmpty && read(personListProvider)?.rowKey == row.rowKey) openPersonEmail(read, row.rowKey, emails.first.id);
}

/// The people whose name or address holds [q] (what the search bar
/// suggests while you type).
List<PeopleRow> peopleMatching(List<PeopleRow> rows, String q) {
  final t = q.trim().toLowerCase();
  if (t.isEmpty) return const [];
  return rows.where((r) => r.title.toLowerCase().contains(t) || r.identityKey.toLowerCase().contains(t)).toList();
}
