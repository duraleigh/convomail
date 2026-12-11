import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../platform/android_bridge.dart';
import '../store/database.dart';

/// Google's own address for an event in Google Calendar, built the way
/// Google builds it: the event's id and its calendar, joined by a space, in
/// base64 with no padding. A calendar's address is shortened as Google
/// shortens it ("@gmail.com" to "@m"). Null for an event that is not in a
/// Google calendar.
String? calendarEventLink(String? eventId, String? calendarId) {
  if (eventId == null || eventId.isEmpty || calendarId == null || calendarId.isEmpty) return null;
  const short = {
    '@gmail.com': '@m',
    '@group.calendar.google.com': '@g',
    '@group.v.calendar.google.com': '@v',
    '@import.calendar.google.com': '@i',
  };
  var calendar = calendarId;
  for (final e in short.entries) {
    if (calendar.endsWith(e.key)) {
      calendar = calendar.substring(0, calendar.length - e.key.length) + e.value;
      break;
    }
  }
  final eid = base64Url.encode(utf8.encode('$eventId $calendar')).replaceAll('=', '');
  return 'https://www.google.com/calendar/event?eid=$eid';
}

/// Opens [event] in Google Calendar: the Calendar app on a phone (the
/// browser when the app is not there), the Calendar website on a PC.
Future<void> openCalendarEvent(WidgetRef ref, PlannerEvent event) async {
  final link = calendarEventLink(event.uid, event.calendarId);
  if (link == null) return;
  if (Platform.isAndroid) {
    final opened = await ref.read(androidBridgeProvider).openCalendarEvent(link).catchError((Object _) => false);
    if (opened) return;
  }
  await launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication);
}
