import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/alert_kinds.dart';
import '../app/settings.dart';
import '../store/database.dart';
import '../store/people_queries.dart';
import 'schedule_service.dart';

/// What gets shown to the user outside the window: a toast with a title,
/// body, and what to open when clicked.
class OutgoingNotification {
  const OutgoingNotification({required this.id, required this.title, required this.body, this.rowKey, this.messageId, this.mid, this.page, this.kind, this.mode = AlertMode.sound, this.sound = ''});
  final String id;
  final String title;
  final String body;
  final String? rowKey;
  final int? messageId;

  /// The email a click opens, by its Message-ID.
  final String? mid;

  /// The page a click opens ('today' is the Précis page), when not an email.
  final String? page;

  /// Which kind of alert this is, and how the user asked for that kind to
  /// arrive: with a sound (theirs, when [sound] names one), silent, or
  /// with no pop-up at all.
  final AlertKind? kind;
  final AlertMode mode;
  final String sound;
}

/// Platform sink for notifications (Windows toasts in the app, a recorder
/// in tests).
abstract interface class NotificationSink {
  Future<void> show(OutgoingNotification n);
}

class RecordingNotificationSink implements NotificationSink {
  final List<OutgoingNotification> shown = [];
  @override
  Future<void> show(OutgoingNotification n) async => shown.add(n);
}

final notificationSinkProvider = Provider<NotificationSink>((ref) => RecordingNotificationSink());

/// Called with the clicked notification; the shell opens the row.
final notificationClickProvider = NotifierProvider<NotificationClickNotifier, OutgoingNotification?>(NotificationClickNotifier.new);

class NotificationClickNotifier extends Notifier<OutgoingNotification?> {
  @override
  OutgoingNotification? build() => null;
  void clicked(OutgoingNotification n) => state = n;
  void clear() => state = null;
}

final notificationCenterProvider = Provider<NotificationCenter>((ref) {
  final c = NotificationCenter(ref);
  ref.onDispose(c.dispose);
  return c;
});

/// Forwards the app's own notices (a snooze that ended, a reminder at its
/// time) to the PC's alerts, and counts unread mail for the taskbar icon.
/// What mail alerts, and when, is decided in `pc_alerts.dart`.
class NotificationCenter {
  NotificationCenter(this._ref);
  final Ref _ref;
  StreamSubscription<List<AppNotice>>? _noticeSub;
  final Set<String> _seenNotices = {};

  AppDatabase get _db => _ref.read(databaseProvider);

  /// Starts forwarding in-app notices (snooze ended, reminder due) to toasts.
  void start() {
    _ref.listen<List<AppNotice>>(appNoticesProvider, (prev, next) {
      for (final n in next) {
        if (_seenNotices.add(n.id)) {
          unawaited(_ref.read(notificationSinkProvider).show(OutgoingNotification(id: n.id, title: n.title, body: n.body, rowKey: n.rowKey, messageId: n.messageId)));
        }
      }
    }, fireImmediately: false);
  }

  void dispose() {
    _noticeSub?.cancel();
  }

  /// New messages just synced (local ids). Nothing is shown for them any
  /// more: an email that needs the user alerts once the assistant has read
  /// it, and the rest wait for the hourly "Good To Know" (see [PcAlerts]).
  Future<List<OutgoingNotification>> onNewMessages(List<int> messageIds) async => const [];

  /// Unread total for the taskbar badge and tray tooltip (spec 4.17): People
  /// unread, plus Feeds unread when the scope setting is on, plus unread
  /// from Feeds senders marked "counts toward unread". Muted rows excluded.
  Future<int> badgeCount() async {
    final settings = _ref.read(settingsProvider);
    final rows = await _db.peopleRows();
    final feedsRows = await _db.peopleRows(tab: InboxTab.feeds);
    var n = 0;
    for (final r in rows) {
      if (!r.isSnoozed) n += r.peopleUnread;
    }
    for (final r in feedsRows) {
      if (settings.badgeIncludeFeeds || r.countsTowardUnread) n += r.feedsUnread;
    }
    return n;
  }
}
