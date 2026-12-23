import 'package:drift/drift.dart';

import '../domain/timely_extractor.dart';
import '../store/classification_queries.dart';
import '../store/database.dart' hide ClassificationRule;
import '../store/sync_queries.dart';
import '../store/timely_queries.dart';
import 'classification_service.dart';

/// Reads mail for timely information (spec 4.21) and stores what it finds.
class TimelyService {
  TimelyService(this.db, this.classification, {this.extractor = const TimelyExtractor()});

  final AppDatabase db;
  final ClassificationService classification;
  final TimelyExtractor extractor;

  /// Whether a subject could be about a code, a delivery, travel or a bill.
  /// Other mail is not worth downloading for this.
  static final _subjectHint = RegExp(
    r'code|verif|otp|passcode|pin\b|sign.?in|log.?in|authenti|password|security|2fa|ship|deliver|track|order|arriv|package|parcel|flight|trip|itinerary|boarding|reservation|booking|confirm|check.?in|hotel|stay|train|ticket|rental|bill|statement|payment|due|invoice',
    caseSensitive: false,
  );

  static bool worthReading(Message m) => _subjectHint.hasMatch(m.subject) && m.size <= TimelyQueries.maxMessageSize;

  /// Reads one message whose body is stored, or marks it checked. Mail from
  /// people the user knows is left alone, so a friend's forwarded itinerary
  /// stays a friend's message. Returns how many items it yielded.
  Future<int> processMessage(int messageId) async {
    final m = await db.messageById(messageId);
    if (m == null || m.isFromMe || m.timelyCheckedAt != null) return 0;
    final contact = await (db.select(db.contacts)..where((c) => c.key.equals(m.fromContactKey))).getSingleOrNull();
    final facts0 = await db.senderFacts(m.fromContactKey);
    final known = contact != null && contact.classification != 'feeds' && (contact.inAddressBook || (facts0?.userHasWrittenTo ?? false));
    if (known) {
      await db.markTimelyChecked(m.id, found: false);
      return 0;
    }
    final received = m.date ?? m.internalDate ?? DateTime.now();
    final facts = extractor.extract(_input(m, contact));
    await db.upsertTimely(m, facts, received);
    await db.markTimelyChecked(m.id, found: facts.isNotEmpty);
    // This is evidence about the sender: see SenderFacts.messagesWithTimely.
    if (facts.isNotEmpty) await classification.classifySenders([m.fromContactKey], log: false);
    return facts.length;
  }

  TimelyInput _input(Message m, Contact? contact) => TimelyInput(
        // The email's own id where it has one, so a thing known only by its
        // email is the same thing on every device.
        messageKey: (m.messageId ?? '').isNotEmpty ? m.messageId! : '${m.accountId}:${m.folderId}:${m.uid}',
        received: m.date ?? m.internalDate ?? DateTime.now(),
        subject: m.subject,
        fromName: contact?.shownName ?? m.fromName,
        fromAddress: m.fromAddress,
        text: m.bodyText ?? '',
        html: m.bodyHtml ?? '',
      );

  static const _deliveriesAgain = 'timely.deliveries.again';

  /// Once (Dec 23, 2026): every delivery still on its card has its email
  /// read again, now that a carrier must be named in the email's own words
  /// and a bare number must be labelled as a package's (a Delta email's
  /// SkyMiles number was taken for a DHL parcel). One that is no longer a
  /// delivery is taken off its card, on every device. Returns how many.
  Future<int> recheckDeliveriesAgainOnce({DateTime? now}) async {
    if (await db.getSetting(_deliveriesAgain) == '1') return 0;
    final at = now ?? DateTime.now();
    var off = 0;
    final items = await (db.select(db.timelyItems)
          ..where((t) => t.type.equals('delivery') & t.dismissedAt.isNull() & t.messageId.isNotNull() & t.hideAfter.isBiggerThanValue(at)))
        .get();
    for (final t in items) {
      final m = await db.messageById(t.messageId!);
      if (m == null || m.bodyFetchedAt == null) continue;
      final contact = await (db.select(db.contacts)..where((c) => c.key.equals(m.fromContactKey))).getSingleOrNull();
      final facts = extractor.extract(_input(m, contact));
      if (facts.any((f) => f.type == TimelyType.delivery && f.dedupeKey == t.dedupeKey)) continue;
      await db.dismissTimely(t.id);
      off++;
    }
    await db.putSetting(_deliveriesAgain, '1');
    return off;
  }
}
