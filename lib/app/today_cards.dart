import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../store/database.dart';
import '../store/helper_queries.dart';

/// The parts of the Précis page, in the order the page shows them until the
/// user puts them in another. Each can be turned off in Settings, and moved;
/// both are the same on every device.
enum TodayCard {
  lede('lede', 'The Lede', 'One sentence about what stands out.', Icons.auto_awesome_rounded),
  needsYou('needs-you', 'Needs you', 'Emails that ask something of you.', Icons.bolt_rounded),
  goodToKnow('good-to-know', 'Good to know', 'What came today that matters, though nothing is asked.', Icons.lightbulb_outline_rounded),
  waitingOn('waiting-on', 'Waiting on', 'What you sent that has no answer yet.', Icons.hourglass_top_rounded),
  schedule('schedule', 'Schedule', 'Today on your calendar.', Icons.calendar_today_rounded),
  otp('otp', 'OTP', 'Sign-in codes and confirm links.', Icons.password_rounded),
  travel('travel', 'Travel', 'Flights and trains, leg by leg.', Icons.flight_takeoff_rounded),
  bookings('bookings', 'Bookings', 'Hotels, cars, tables, appointments and events.', Icons.event_available_rounded),
  deliveries('deliveries', 'Deliveries', 'Packages on their way.', Icons.local_shipping_outlined),
  payments('payments', 'Payments', 'Bills and what is due.', Icons.receipt_long_outlined),
  fyi('fyi', 'FYI', 'Other notices worth a look.', Icons.info_outline_rounded),
  later('later', 'Later', 'What you put off, and your reminders.', Icons.snooze_rounded),
  done('done', 'Done', 'What you finished today.', Icons.check_circle_outline_rounded);

  const TodayCard(this.id, this.title, this.about, this.icon);

  /// The name the page's own card goes by (its key is `today-<id>`).
  final String id;
  final String title;
  final String about;
  final IconData icon;

  /// The parts in the order of the stored [ids]; a part the list does not
  /// name (a new one) comes after them, in its usual place among the rest.
  static List<TodayCard> inOrder(List<String> ids) {
    final out = <TodayCard>[];
    for (final id in ids) {
      for (final c in values) {
        if (c.id == id && !out.contains(c)) out.add(c);
      }
    }
    return [...out, for (final c in values) if (!out.contains(c)) c];
  }
}

/// The parts of the Précis page that are turned off, by id.
final todayCardsOffProvider = StreamProvider<Set<String>>((ref) {
  final db = ref.watch(databaseProvider);
  return (db.select(db.settings)..where((s) => s.key.equals(kTodayCardsOff))).watchSingleOrNull().map((row) => HelperQueries.decodeFyiOff(row?.value));
});

/// The parts of the Précis page in the user's order.
final todayCardsOrderProvider = StreamProvider<List<TodayCard>>((ref) {
  final db = ref.watch(databaseProvider);
  return (db.select(db.settings)..where((s) => s.key.equals(kTodayCardsOrder))).watchSingleOrNull().map((row) => TodayCard.inOrder(HelperQueries.decodeIdList(row?.value)));
});
