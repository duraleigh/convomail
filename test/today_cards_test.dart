import 'package:convomail/app/calendar_link.dart';
import 'package:convomail/app/today_cards.dart';
import 'package:convomail/store/helper_queries.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/test_db.dart';

void main() {
  test('the parts of the Précis page come in the stored order; a part the list does not name follows', () {
    expect(TodayCard.inOrder(const []), TodayCard.values);
    final moved = TodayCard.inOrder(const ['travel', 'schedule', 'nonsense', 'travel', 'lede']);
    expect(moved.take(3), [TodayCard.travel, TodayCard.schedule, TodayCard.lede]);
    expect(moved.length, TodayCard.values.length);
    expect(moved.toSet(), TodayCard.values.toSet());
    expect(moved[3], TodayCard.needsYou, reason: 'the rest keep their usual order');
  });

  test('a new order is kept, and goes to the other devices together with what is off', () async {
    final db = testDatabase();
    addTearDown(db.close);
    await db.setHelperConnected(true);
    await db.setTodayCardOff('done', true);
    await db.setTodayCardsOrder(['travel', 'lede']);
    expect(HelperQueries.decodeIdList(await db.getSetting(kTodayCardsOrder)), ['travel', 'lede']);
    final notes = await db.select(db.helperOutbox).get();
    expect(notes.last.kind, 'pref');
    expect(notes.last.data, contains('"order":["travel","lede"]'));
    expect(notes.last.data, contains('"off":["done"]'));

    // From another device: its order replaces this one. An older device sends no order, and the order stays.
    await db.applyingFromHelper(() => db.applyHelperItem('pref', 'cards', {'off': <String>[], 'order': ['schedule']}, deleted: false));
    expect(HelperQueries.decodeIdList(await db.getSetting(kTodayCardsOrder)), ['schedule']);
    await db.applyingFromHelper(() => db.applyHelperItem('pref', 'cards', {'off': ['later']}, deleted: false));
    expect(HelperQueries.decodeIdList(await db.getSetting(kTodayCardsOrder)), ['schedule']);
    expect(HelperQueries.decodeFyiOff(await db.getSetting(kTodayCardsOff)), {'later'});
  });

  test('an event has the address Google itself gives it', () {
    expect(calendarEventLink('abc123', 'someone@gmail.com'), 'https://www.google.com/calendar/event?eid=YWJjMTIzIHNvbWVvbmVAbQ');
    expect(calendarEventLink('xyz_20261211T170000Z', 'team9@group.calendar.google.com'), 'https://www.google.com/calendar/event?eid=eHl6XzIwMjYxMjExVDE3MDAwMFogdGVhbTlAZw');
    expect(calendarEventLink('ev1', 'me@work.example'), 'https://www.google.com/calendar/event?eid=ZXYxIG1lQHdvcmsuZXhhbXBsZQ');
    expect(calendarEventLink(null, 'someone@gmail.com'), isNull, reason: 'not a Google event: nothing to open');
    expect(calendarEventLink('abc123', null), isNull);
  });
}
