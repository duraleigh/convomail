import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../helper/helper_sync.dart';
import '../../sync/calendar_sync.dart';
import '../../sync/sync_controller.dart';

/// Asks for everything new right now: new mail and the calendar first, then
/// the helper, so what it says about the mail that just came in arrives in
/// the same round. What goes wrong shows where it always does (the "up to
/// date" pill turns red); this never throws.
Future<void> checkEverythingNow(WidgetRef ref) => ref.read(checkEverythingNowProvider)();

/// The check itself, kept in one place so the pull and the pill do the same.
final checkEverythingNowProvider = Provider<Future<void> Function()>((ref) => () async {
  final helper = ref.read(helperProvider.notifier);
  final mail = ref.read(syncControllerProvider);
  final calendar = ref.read(calendarSyncProvider);
  try {
    await Future.wait<void>([
      mail.checkNow(),
      calendar.syncNow().then<void>((_) {}).catchError((Object _) {}),
      helper.syncNow().catchError((Object _) {}),
    ]).timeout(const Duration(seconds: 45));
    await helper.syncNow().timeout(const Duration(seconds: 30));
  } catch (_) {}
});

/// Pull to refresh on the Android app: drag a list down from the top and
/// Précis checks for everything new at once. On a computer it does nothing.
///
/// [child] holds the page's list. A page with nothing in it (an empty-state
/// message) passes [fill] so it can still be pulled.
class PullToCheck extends ConsumerWidget {
  const PullToCheck({super.key, required this.child, this.fill = false});

  final Widget child;
  final bool fill;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (defaultTargetPlatform != TargetPlatform.android) return child;
    final body = fill
        ? LayoutBuilder(
            builder: (context, box) => SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              child: SizedBox(height: box.maxHeight, child: child),
            ),
          )
        : child;
    return RefreshIndicator(
      key: const ValueKey('pull-to-check'),
      onRefresh: () => checkEverythingNow(ref),
      child: body,
    );
  }
}
