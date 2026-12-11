import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/alert_kinds.dart';
import '../app/mail_state.dart';
import '../app/settings.dart';
import '../app/timely_state.dart';
import '../domain/piles.dart';
import '../domain/trip_cards.dart';
import '../store/database.dart';
import '../store/mail_queries.dart';
import '../ui/screens/trip_cards.dart';
import 'notification_center.dart';

/// The setting that keeps when the hourly "Good To Know" last counted.
const kPcKnowAt = 'alerts.pc.knowAt';

/// What "now" is; a test sets its own clock.
final pcAlertClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Alerts on the PC, by the same rules as on a phone:
///
///  - an email that needs you: at once, one alert for each, titled with
///    who wrote and carrying the sentence written for it; a click opens
///    that email. One more when its "by" time is within the hour.
///  - "Good To Know": one alert at the top of the hour, 06:00 to 20:00,
///    saying how many new Good to know emails are still unopened; none
///    when there are none. A click opens the Précis page.
///  - a new delivery, a newly booked leg of travel, a new FYI notice and a
///    sign-in code: at once, one for each, when that kind is switched on.
///
/// Nothing alerts for what was already there when Précis started, or for
/// mail that came while it was closed: the phone has said so already.
class PcAlerts {
  PcAlerts(this._ref);
  final Ref _ref;
  Timer? _timer;
  late DateTime _started;
  int _hour = 0;
  final _seen = <String>{};
  bool _focusBased = false;
  bool _timelyBased = false;
  bool _cardsBased = false;

  /// How long after it arrives an email from a person is given for the
  /// assistant to read it, before the hourly count takes it as it is.
  static const _readingTime = Duration(minutes: 5);

  DateTime _now() => _ref.read(pcAlertClockProvider)();
  AppDatabase get _db => _ref.read(databaseProvider);
  static int _hourOf(DateTime t) => DateTime(t.year, t.month, t.day, t.hour).millisecondsSinceEpoch ~/ 3600000;

  void start({bool timer = true}) {
    _started = _now();
    _hour = _hourOf(_started);
    _ref.listen(focusMailProvider, (_, next) {
      final items = next.value;
      if (items != null) unawaited(needs(items));
    }, fireImmediately: true);
    _ref.listen(timelyItemsProvider, (_, next) {
      final items = next.value;
      if (items != null) unawaited(timely(items));
    }, fireImmediately: true);
    _ref.listen(helperCardsProvider, (_, next) {
      final cards = next.value;
      if (cards != null) unawaited(travel(cards));
    }, fireImmediately: true);
    if (timer) _timer = Timer.periodic(const Duration(seconds: 20), (_) => unawaited(tick()));
  }

  void dispose() => _timer?.cancel();

  /// Shows [n] the way the user asked for its kind, unless that kind, or
  /// every alert on this PC, is switched off.
  Future<bool> _show(AlertKind kind, OutgoingNotification Function(AlertChoice c) build, {int? accountId}) async {
    final settings = _ref.read(settingsProvider);
    if (!settings.notificationsEnabled) return false;
    if (accountId != null && settings.mutedAccounts.contains(accountId)) return false;
    final choice = (await _db.alertChoices()).of(kind);
    if (!choice.on) return false;
    await _ref.read(notificationSinkProvider).show(build(choice));
    return true;
  }

  bool _fresh(DateTime? at) => at != null && !at.isBefore(_started.subtract(const Duration(minutes: 2)));

  /// The emails that need the user now. Each new one alerts once.
  Future<void> needs(List<MailItem> items) async {
    final first = !_focusBased;
    _focusBased = true;
    for (final i in items) {
      if (!_seen.add('needs:${i.id}') || first) continue;
      // Put there by hand, or back from "Later", or from before Précis started: no alert.
      if (i.focusFix == 'yes' || !_fresh(i.at)) continue;
      await _show(
        AlertKind.needs,
        (c) => OutgoingNotification(id: 'needs:${i.id}', title: i.senderName, body: i.line, rowKey: i.rowKey, messageId: i.id, mid: i.messageId, kind: AlertKind.needs, mode: c.mode, sound: c.sound),
        accountId: i.accountId,
      );
    }
  }

  /// Deliveries, FYI notices and sign-in codes found in the mail.
  Future<void> timely(List<TimelyItem> items) async {
    final first = !_timelyBased;
    _timelyBased = true;
    for (final i in items) {
      final kind = switch (FyiCard.of(i.type)) {
        FyiCard.deliveries => AlertKind.delivery,
        FyiCard.fyi => AlertKind.fyi,
        FyiCard.otp when i.type == 'code' => AlertKind.code,
        _ => null,
      };
      if (kind == null || !_seen.add('timely:${i.id}') || first) continue;
      if (!_fresh(i.mailAt ?? i.updatedAt)) continue;
      final (title, body) = switch (kind) {
        AlertKind.code => (i.title.isEmpty ? 'Sign-in code' : '${i.title} · sign-in code', i.code ?? ''),
        AlertKind.delivery => (i.title.isEmpty ? 'A delivery' : i.title, i.detail.isNotEmpty ? i.detail : 'A delivery is on its way.'),
        _ => (i.title.isEmpty ? 'Précis' : i.title, i.detail),
      };
      if (kind == AlertKind.code && body.isEmpty) continue;
      await _show(
        kind,
        (c) => OutgoingNotification(id: 'timely:${i.id}', title: title, body: body, page: 'today', kind: kind, mode: c.mode, sound: c.sound),
        accountId: i.accountId,
      );
    }
  }

  /// Flights and trains the helper holds. A newly booked leg alerts once.
  Future<void> travel(List<HelperCard> cards) async {
    final first = !_cardsBased;
    _cardsBased = true;
    for (final card in cards) {
      if (card.kind != 'leg' || !_seen.add('leg:${card.k}') || first) continue;
      final leg = TripLeg.fromData(card.k, card.data);
      if (leg == null || !_fresh(card.updatedAt)) continue;
      final what = '${leg.mode == 'train' ? 'Train' : 'Flight'} ${leg.carrier} ${leg.number}'.replaceAll(RegExp(r'\s+'), ' ').trim();
      await _show(
        AlertKind.travel,
        (c) => OutgoingNotification(id: 'leg:${card.k}', title: what, body: leg.route, page: 'today', kind: AlertKind.travel, mode: c.mode, sound: c.sound),
      );
    }
  }

  /// Called every few seconds: the notice an hour before a "by" time, and,
  /// in the first moments of each hour from 06:00 to 20:00, the count of
  /// new Good to know emails.
  Future<void> tick() async {
    final now = _now();
    for (final i in _ref.read(focusMailProvider).value ?? const <MailItem>[]) {
      final due = i.reading?.due;
      if (due == null || !due.isAfter(now) || due.difference(now) > const Duration(hours: 1)) continue;
      if (!_seen.add('due:${i.id}')) continue;
      await _show(
        AlertKind.needs,
        (c) => OutgoingNotification(id: 'due:${i.id}', title: '${i.senderName} · due within the hour', body: i.ask, rowKey: i.rowKey, messageId: i.id, mid: i.messageId, kind: AlertKind.needs, mode: c.mode, sound: c.sound),
        accountId: i.accountId,
      );
    }
    final hour = _hourOf(now);
    if (hour == _hour) return;
    // Outside the hours the hour is left unmarked, so 06:00 counts the night's mail.
    if (now.hour < 6 || now.hour > 20) return;
    _hour = hour;
    await countGoodToKnow(now);
  }

  /// Counts the Good to know emails that are new since the last count and
  /// still unopened, and says how many when there are any.
  Future<int> countGoodToKnow(DateTime now) async {
    final kept = int.tryParse(await _db.getSetting(kPcKnowAt) ?? '');
    var since = kept == null ? _started : DateTime.fromMillisecondsSinceEpoch(kept * 1000);
    final dayAgo = now.subtract(const Duration(hours: 24));
    if (since.isBefore(dayAgo)) since = dayAgo;
    final shown = await _db.readingsShown();
    final muted = _ref.read(settingsProvider).mutedAccounts;
    var n = 0;
    DateTime? waiting;
    for (final i in await _db.goodToKnowSince(since)) {
      if (muted.contains(i.accountId)) continue;
      // Not read by the assistant yet: it may turn out to need the user.
      // It is left for the next hour.
      if (shown && i.reading == null && now.difference(i.at) < _readingTime) {
        if (waiting == null || i.at.isBefore(waiting)) waiting = i.at;
        continue;
      }
      if (i.goodToKnow && !i.needsYou && i.unread && i.doneAt == null && !i.dismissed && !i.putOffAt(now) && (i.person || i.pile != FeedsPile.noise)) n++;
    }
    final next = waiting == null ? now : waiting.subtract(const Duration(seconds: 1));
    await _db.putSetting(kPcKnowAt, '${next.millisecondsSinceEpoch ~/ 1000}');
    if (n == 0) return 0;
    await _show(
      AlertKind.know,
      (c) => OutgoingNotification(id: 'know:${_hourOf(now)}', title: 'Good To Know', body: n == 1 ? 'You have 1 new email' : 'You have $n new emails', page: 'today', kind: AlertKind.know, mode: c.mode, sound: c.sound),
    );
    return n;
  }
}

final pcAlertsProvider = Provider<PcAlerts>((ref) {
  final a = PcAlerts(ref);
  ref.onDispose(a.dispose);
  return a;
});
