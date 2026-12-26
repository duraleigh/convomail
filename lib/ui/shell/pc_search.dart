import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/account_scope.dart';
import '../../app/destinations.dart';
import '../../app/people_state.dart';
import '../../app/person_list.dart';
import '../../app/search_state.dart';
import '../../app/settings.dart';
import '../../app/shortcuts.dart';
import '../../store/database.dart';
import '../../store/people_queries.dart';
import '../../store/settings_store.dart';
import '../theme/phone_theme.dart';
import '../widgets/app_icon.dart';
import '../widgets/tonal_avatar.dart';
import 'compact_shell.dart';

/// The last things searched for, newest first (five at most), kept between
/// starts. They are offered under the search bar.
final recentSearchesProvider = NotifierProvider<RecentSearches, List<String>>(RecentSearches.new);

class RecentSearches extends Notifier<List<String>> {
  static const _key = 'search.recent';

  @override
  List<String> build() {
    unawaited(_load());
    return const [];
  }

  Future<void> _load() async {
    try {
      final raw = await ref.read(settingsStoreProvider).getSetting(_key);
      if (raw == null || !ref.mounted) return;
      final list = (jsonDecode(raw) as List).whereType<String>().take(5).toList();
      if (state.isEmpty) state = list;
    } catch (_) {
      // Nothing kept yet.
    }
  }

  void add(String q) {
    final t = q.trim();
    if (t.isEmpty) return;
    state = [t, ...state.where((s) => s.toLowerCase() != t.toLowerCase())].take(5).toList();
    unawaited(ref.read(settingsStoreProvider).putSetting(_key, jsonEncode(state)).catchError((Object _) {}));
  }
}

/// The round search bar in the PC's top row. While you type, a list drops
/// from it: the people who match, then the last things you searched for,
/// then "Search all mail for …". Enter (or that last line) shows every
/// result, in Chats.
class PcSearchBar extends ConsumerStatefulWidget {
  const PcSearchBar({super.key});

  @override
  ConsumerState<PcSearchBar> createState() => _PcSearchBarState();
}

class _PcSearchBarState extends ConsumerState<PcSearchBar> {
  late final TextEditingController _controller = TextEditingController(text: ref.read(peopleSearchProvider));
  final _link = LayerLink();
  final _portal = OverlayPortalController();
  late final FocusNode _focus = ref.read(searchFocusProvider);

  @override
  void initState() {
    super.initState();
    _focus.addListener(_focusChanged);
    _controller.addListener(_typed);
  }

  @override
  void dispose() {
    _focus.removeListener(_focusChanged);
    _controller.dispose();
    super.dispose();
  }

  void _focusChanged() {
    if (!mounted) return;
    if (_focus.hasFocus) {
      _showList();
    } else {
      // A click on a line of the list lands before the list goes away.
      Future<void>.delayed(const Duration(milliseconds: 150), () {
        if (mounted && !_focus.hasFocus && _portal.isShowing) _portal.hide();
      });
    }
    setState(() {});
  }

  void _typed() {
    if (!mounted) return;
    if (_focus.hasFocus) _showList();
    setState(() {});
  }

  void _showList() {
    final wanted = _controller.text.trim().isNotEmpty || ref.read(recentSearchesProvider).isNotEmpty;
    if (wanted && !_portal.isShowing) _portal.show();
    if (!wanted && _portal.isShowing) _portal.hide();
  }

  /// Shows every result for [q], in Chats.
  void _search(String q) {
    final t = q.trim();
    if (t.isEmpty) return;
    ref.read(recentSearchesProvider.notifier).add(t);
    if (_controller.text != t) _controller.text = t;
    ref.read(compactPageProvider.notifier).show(CompactPage.main);
    if (!ref.read(destinationProvider).isList) ref.read(destinationProvider.notifier).select(Destination.chats);
    if (ref.read(peopleFilterProvider) == PeopleFilter.sent) ref.read(peopleFilterProvider.notifier).select(PeopleFilter.all);
    ref.read(searchOpenProvider.notifier).open();
    ref.read(peopleSearchProvider.notifier).set(t);
    if (_portal.isShowing) _portal.hide();
  }

  /// The person's every email in the left column, their newest on the right.
  void _openPerson(PeopleRow row) {
    if (_portal.isShowing) _portal.hide();
    _focus.unfocus();
    _controller.clear();
    unawaited(showPersonList(ref.read, row));
  }

  /// Enter: a name that matches exactly one person opens that person;
  /// anything else searches all mail.
  void _submit(String v) {
    final only = peopleMatching(ref.read(listRowsProvider(InboxTab.people)).value ?? const <PeopleRow>[], v);
    if (only.length == 1) {
      _openPerson(only.single);
      return;
    }
    _search(v);
    _focus.requestFocus();
  }

  void _clear() {
    _controller.clear();
    if (ref.read(searchOpenProvider) || ref.read(peopleSearchProvider).isNotEmpty) ref.read(searchOpenProvider.notifier).close();
    _focus.requestFocus();
  }

  void _escape() {
    if (_portal.isShowing) _portal.hide();
    if (_controller.text.isEmpty || ref.read(peopleSearchProvider).isEmpty) {
      _controller.clear();
      if (ref.read(searchOpenProvider)) ref.read(searchOpenProvider.notifier).close();
    }
    _focus.unfocus(disposition: UnfocusDisposition.previouslyFocusedChild);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final look = PhoneLook.of(context)!;
    // A search that ends elsewhere (the list is closed, a page is left)
    // empties the bar too.
    ref.listen(peopleSearchProvider, (_, next) {
      if (next.isEmpty && !_focus.hasFocus && _controller.text.isNotEmpty) _controller.clear();
    });
    // Ctrl+F or "/": type straight away.
    ref.listen(searchOpenProvider, (prev, next) {
      if (next && prev != true) WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
    });
    final open = _portal.isShowing;
    final includeFeeds = ref.watch(settingsProvider.select((s) => s.searchIncludeFeeds));
    final accounts = ref.watch(accountsProvider).value ?? const <Account>[];
    final scope = ref.watch(accountScopeProvider);

    return CompositedTransformTarget(
      link: _link,
      child: OverlayPortal(
        controller: _portal,
        overlayChildBuilder: (context) => CompositedTransformFollower(
          link: _link,
          targetAnchor: Alignment.bottomLeft,
          followerAnchor: Alignment.topLeft,
          showWhenUnlinked: false,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: _link.leaderSize?.width ?? 600, child: _SearchList(text: _controller.text, onSearch: _search, onPerson: _openPerson)),
          ),
        ),
        child: CallbackShortcuts(
          bindings: {const SingleActivator(LogicalKeyboardKey.escape): _escape},
          child: Material(
            key: const ValueKey('top-search'),
            color: look.search,
            shape: RoundedRectangleBorder(
              borderRadius: open ? const BorderRadius.vertical(top: Radius.circular(24)) : BorderRadius.circular(24),
              side: _focus.hasFocus ? BorderSide(color: scheme.primary, width: 2) : BorderSide.none,
            ),
            clipBehavior: Clip.antiAlias,
            child: SizedBox(
              height: 48,
              child: Row(
                children: [
                  const SizedBox(width: 18),
                  AppIcon(Icons.search_rounded, size: 24, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 14),
                  Expanded(
                    child: TextField(
                      key: const ValueKey('pc-search-field'),
                      controller: _controller,
                      focusNode: _focus,
                      textInputAction: TextInputAction.search,
                      style: TextStyle(fontSize: 16, color: scheme.onSurface),
                      decoration: InputDecoration(
                        isCollapsed: true,
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        hintText: 'Search in mail',
                        hintStyle: TextStyle(fontSize: 16, color: scheme.onSurfaceVariant),
                      ),
                      onSubmitted: _submit,
                    ),
                  ),
                  if (_controller.text.isNotEmpty) IconButton(key: const ValueKey('top-search-clear'), tooltip: 'Clear', icon: const AppIcon(Icons.close_rounded), onPressed: _clear),
                  PopupMenuButton<int>(
                    key: const ValueKey('pc-search-options'),
                    tooltip: accounts.length > 1 ? 'Search options, and whose mail is shown' : 'Search options',
                    icon: const AppIcon(Icons.tune_rounded),
                    onSelected: (v) {
                      if (v == 0) {
                        ref.read(settingsProvider.notifier).setSearchIncludeFeeds(!includeFeeds);
                        return;
                      }
                      // Whose mail is shown, everywhere in the app (the choice
                      // the round account picture used to hold).
                      ref.read(accountScopeProvider.notifier).select(v == -1 ? null : v);
                      ref.read(selectedRowProvider.notifier).select(null);
                    },
                    itemBuilder: (_) => [
                      CheckedPopupMenuItem<int>(value: 0, checked: includeFeeds, child: const Text('Search Feed and Noise too')),
                      if (accounts.length > 1) ...[
                        const PopupMenuDivider(),
                        CheckedPopupMenuItem<int>(key: const ValueKey('scope-all'), value: -1, checked: scope == null, child: const Text('Show all accounts')),
                        for (final a in accounts)
                          CheckedPopupMenuItem<int>(
                            key: ValueKey('scope-${a.id}'),
                            value: a.id,
                            checked: scope == a.id,
                            child: Row(
                              children: [
                                Container(width: 10, height: 10, decoration: BoxDecoration(color: accountColor(a.id, scheme), shape: BoxShape.circle)),
                                const SizedBox(width: 10),
                                Flexible(child: Text('Only ${a.email}', overflow: TextOverflow.ellipsis)),
                              ],
                            ),
                          ),
                      ],
                    ],
                  ),
                  const SizedBox(width: 4),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What drops from the search bar while you type.
class _SearchList extends ConsumerWidget {
  const _SearchList({required this.text, required this.onSearch, required this.onPerson});
  final String text;
  final void Function(String q) onSearch;
  final void Function(PeopleRow row) onPerson;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final look = PhoneLook.of(context)!;
    final q = text.trim().toLowerCase();
    final rows = ref.watch(listRowsProvider(InboxTab.people)).value ?? const <PeopleRow>[];
    final matching = peopleMatching(rows, q);
    final people = matching.take(4).toList();
    // Enter opens the person when only one matches; otherwise it searches.
    final enterOpensPerson = matching.length == 1;
    final recent = ref.watch(recentSearchesProvider).where((s) => q.isEmpty || (s.toLowerCase().contains(q) && s.toLowerCase() != q)).take(q.isEmpty ? 5 : 3).toList();
    final small = TextStyle(fontSize: 13, color: scheme.onSurfaceVariant);

    Widget line({required Widget lead, required Widget body, Widget? end, required VoidCallback onTap, Key? key}) => InkWell(
          key: key,
          onTap: onTap,
          child: SizedBox(
            height: 44,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Row(children: [SizedBox(width: 28, child: Center(child: lead)), const SizedBox(width: 14), Expanded(child: body), ?end]),
            ),
          ),
        );

    return Material(
      key: const ValueKey('pc-search-list'),
      color: look.menu,
      elevation: 6,
      shadowColor: Colors.black,
      shape: RoundedRectangleBorder(borderRadius: const BorderRadius.vertical(bottom: Radius.circular(24)), side: BorderSide(color: look.line)),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final p in people)
              line(
                key: ValueKey('search-suggest-${p.rowKey}'),
                lead: TonalAvatar(identityKey: p.identityKey, name: p.title, size: 28),
                body: Text.rich(
                  TextSpan(children: [
                    TextSpan(text: p.title, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: scheme.onSurface)),
                    if (!p.isGroup && p.identityKey.contains('@')) TextSpan(text: '   ${p.identityKey}', style: small),
                  ]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                end: enterOpensPerson ? Text('Enter', style: small.copyWith(fontSize: 11)) : null,
                onTap: () => onPerson(p),
              ),
            if (people.isNotEmpty && (recent.isNotEmpty || q.isNotEmpty)) Divider(height: 9, thickness: 1, color: look.line),
            for (final s in recent)
              line(
                lead: AppIcon(Icons.history_rounded, size: 20, color: scheme.onSurfaceVariant),
                body: Text(s, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: scheme.onSurface)),
                onTap: () => onSearch(s),
              ),
            if (q.isNotEmpty) ...[
              if (recent.isNotEmpty) Divider(height: 9, thickness: 1, color: look.line),
              line(
                key: const ValueKey('search-all'),
                lead: AppIcon(Icons.search_rounded, size: 20, color: scheme.onSurfaceVariant),
                body: Text('Search all mail for “${text.trim()}”', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: scheme.onSurface)),
                end: enterOpensPerson ? null : Text('Enter', style: small.copyWith(fontSize: 11)),
                onTap: () => onSearch(text),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
