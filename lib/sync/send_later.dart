import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:enough_mail/enough_mail.dart' show MimeMessage;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../app/time_format.dart';
import '../helper/device_join.dart' show appFilesDirProvider;
import '../helper/helper_client.dart';
import '../helper/helper_sync.dart';
import '../mail/mail_transport.dart';
import '../mail/models.dart';
import '../mail/outgoing.dart';
import '../store/compose_queries.dart';
import '../store/database.dart';
import '../store/helper_queries.dart' show kLaterSetting, decodeLater;
import '../store/sync_queries.dart';
import 'send_service.dart';

/// One email set to go out later, as every device sees it: who it goes to,
/// its subject and first words, when, and whether it could not be sent.
class ScheduledEmail {
  const ScheduledEmail({required this.id, required this.at, this.from = '', this.to = '', this.subject = '', this.snippet = '', this.files = 0, this.failed = false, this.error = ''});

  final String id;
  final DateTime at;
  final String from;
  final String to;
  final String subject;
  final String snippet;
  final int files;
  final bool failed;
  final String error;

  static ScheduledEmail? fromItem(String id, Object? data) {
    if (data is! Map) return null;
    final at = (data['at'] as num?)?.toInt();
    if (at == null) return null;
    return ScheduledEmail(
      id: id,
      at: DateTime.fromMillisecondsSinceEpoch(at * 1000),
      from: '${data['from'] ?? ''}',
      to: '${data['to'] ?? ''}',
      subject: '${data['subject'] ?? ''}',
      snippet: '${data['snippet'] ?? ''}',
      files: (data['n'] as num?)?.toInt() ?? 0,
      failed: data['state'] == 'failed',
      error: '${data['error'] ?? ''}',
    );
  }
}

/// Every email waiting to go out later, soonest first.
final scheduledEmailsProvider = StreamProvider<List<ScheduledEmail>>((ref) {
  final db = ref.watch(databaseProvider);
  return (db.select(db.settings)..where((s) => s.key.equals(kLaterSetting))).watchSingleOrNull().map((row) {
    final all = [
      for (final e in decodeLater(row?.value).entries) ?ScheduledEmail.fromItem(e.key, e.value),
    ]..sort((a, b) => a.at.compareTo(b.at));
    return all;
  });
});

/// The times Send later offers, as Gmail does: tomorrow at 8:00 and at
/// 13:00, and Monday at 8:00 (next week's, on a Monday).
List<({String label, DateTime at})> sendLaterChoices(DateTime now) {
  final tomorrow = DateTime(now.year, now.month, now.day + 1);
  final ahead = (8 - now.weekday) % 7;
  final monday = DateTime(now.year, now.month, now.day + (ahead == 0 ? 7 : ahead));
  return [
    (label: 'Tomorrow morning', at: tomorrow.add(const Duration(hours: 8))),
    (label: 'Tomorrow afternoon', at: tomorrow.add(const Duration(hours: 13))),
    (label: 'Monday morning', at: monday.add(const Duration(hours: 8))),
  ];
}

/// "Tue, Dec 29, 8:00 AM": when an email set for later goes.
String laterWhen(DateTime at) {
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final l = at.toLocal();
  final year = l.year == DateTime.now().year ? '' : ' ${l.year}';
  return '${days[l.weekday - 1]}, ${months[l.month - 1]} ${l.day}$year, ${clockTime(l)}';
}

final sendLaterProvider = Provider<SendLater>((ref) => SendLater(ref));

/// Send later: the finished email is handed to the helper, which keeps it
/// sealed and sends it at its time, whether or not this device is on. Every
/// device sees what is waiting, and can change its time, send it now, take
/// it back to change it, or cancel it.
class SendLater {
  SendLater(this._ref);
  final Ref _ref;

  AppDatabase get _db => _ref.read(databaseProvider);

  /// Whether this device follows a helper, which Send later needs.
  bool get available => _ref.read(helperProvider).connected;

  Future<HelperClient> _client() async {
    final c = await _ref.read(helperProvider.notifier).client();
    if (c == null) throw const MailTransportException('Send later needs the live site, and this device is not joined to it.');
    return c;
  }

  void _refresh() => unawaited(_ref.read(helperProvider.notifier).syncNow());

  /// Hands [s] to the helper to send at [at]. Its draft is removed once the
  /// helper has it. [label] names who it goes to.
  Future<void> schedule(ComposeSubmission s, DateTime at, {required String label, String? bodyJson, String? rowKey}) async {
    if (!at.isAfter(DateTime.now())) throw const MailTransportException('Pick a time that is still ahead.');
    final client = await _client();
    final built = await _ref.read(sendServiceProvider).buildForLater(s);
    final identity = s.identityId == null ? null : await _db.identityById(s.identityId!);
    final original = s.inReplyToMessageId == null ? null : await _db.messageById(s.inReplyToMessageId!);
    List<List<String>> people(List<RemoteAddress> list) => [for (final a in list) [a.address, a.name]];
    final words = MimeFactory.htmlToPlainText(s.bodyHtml).replaceAll(RegExp(r'\s+'), ' ').trim();
    try {
      await client.later(
        at: at,
        raw: base64Encode(utf8.encode(built.raw)),
        from: built.from,
        rcpts: built.rcpts,
        draft: {
          'kind': s.kind,
          'identity': identity?.email,
          'inReplyTo': original?.messageId,
          'rowKey': rowKey,
          'to': people(s.to),
          'cc': people(s.cc),
          'bcc': people(s.bcc),
          'subject': s.subject,
          'bodyHtml': s.bodyHtml,
          'bodyJson': bodyJson,
          'includeQuote': s.includeQuote,
          'files': [for (final a in s.attachments) {'fileName': a.fileName, 'mimeType': a.mimeType, 'contentId': a.contentId, 'path': a.path}],
        },
        view: {'to': label, 'subject': s.subject, 'snippet': words.length > 140 ? '${words.substring(0, 140)}…' : words, 'n': s.attachments.length},
      );
    } on HelperException catch (e) {
      throw MailTransportException(e.unreachable ? 'The live site could not be reached, so the email was not set for later. Try again.' : e.message);
    }
    if (s.draftId != null) await _db.deleteDraft(s.draftId!);
    _refresh();
  }

  /// A new time. False when it is no longer waiting (it went, or another
  /// device took it back).
  Future<bool> changeTime(String id, DateTime at) async {
    if (!at.isAfter(DateTime.now())) throw const MailTransportException('Pick a time that is still ahead.');
    final ok = await (await _client()).laterTime(id, at);
    _refresh();
    return ok;
  }

  /// Sends it now. Null when it went, or why it did not.
  Future<String?> sendNow(String id) async {
    final why = await (await _client()).laterNow(id);
    _refresh();
    return why;
  }

  /// Cancels it: it will not be sent, and it is not kept.
  Future<void> cancel(String id) async {
    await (await _client()).laterGet(id, cancel: true);
    _refresh();
  }

  /// Takes it off the schedule and makes it a draft on this device, files
  /// and all, to change and send or set for later again. Returns the draft
  /// and the time it was set for; null when it is no longer waiting.
  Future<({Draft draft, DateTime at})?> takeBack(String id) async {
    final client = await _client();
    final got = await client.laterGet(id);
    if (got == null) {
      _refresh();
      return null;
    }
    final draftId = await _draftFrom(id, got.draft, got.raw);
    try {
      if (await client.laterGet(id, cancel: true) == null) {
        // It went (or was taken back elsewhere) meanwhile.
        await _db.deleteDraft(draftId);
        _refresh();
        return null;
      }
    } catch (_) {
      await _db.deleteDraft(draftId);
      rethrow;
    }
    _refresh();
    final draft = await _db.draftById(draftId);
    return draft == null ? null : (draft: draft, at: got.at);
  }

  /// A draft on this device from what the helper kept, with the email's
  /// files written out next to the app's other files.
  Future<int> _draftFrom(String id, Map<String, Object?> d, String raw) async {
    final accounts = await _db.allAccounts();
    if (accounts.isEmpty) throw const MailTransportException('Add an account in Settings first.');
    final idEmail = '${d['identity'] ?? ''}'.toLowerCase();
    Identity? identity;
    for (final a in accounts) {
      for (final i in await _db.identitiesForAccount(a.id)) {
        if (i.email.toLowerCase() == idEmail) identity ??= i;
      }
    }
    final accountId = identity?.accountId ?? accounts.first.id;
    identity ??= (await _db.identitiesForAccount(accountId)).firstOrNull;
    final rfc = d['inReplyTo'] as String?;
    final original = rfc == null || rfc.isEmpty ? null : await (_db.select(_db.messages)..where((m) => m.messageId.equals(rfc))..limit(1)).getSingleOrNull();

    // The files, out of the email itself.
    var bodyHtml = '${d['bodyHtml'] ?? ''}';
    var bodyJson = d['bodyJson'] as String?;
    final files = <OutgoingAttachment>[];
    final wanted = [for (final f in (d['files'] as List?) ?? const []) if (f is Map) f.cast<String, Object?>()];
    final dir = Directory(p.join((await _ref.read(appFilesDirProvider)()).path, 'later', id));
    final parts = <({String name, String? cid, List<int> bytes})>[];
    try {
      final mime = MimeMessage.parseFromText(utf8.decode(base64Decode(raw), allowMalformed: true));
      for (final part in mime.allPartsFlat) {
        final name = part.decodeFileName();
        if (name == null || name.isEmpty) continue;
        final bytes = part.decodeContentBinary();
        if (bytes == null) continue;
        final cid = part.getHeaderValue('content-id')?.replaceAll(RegExp(r'^<|>$'), '');
        parts.add((name: name, cid: cid, bytes: bytes));
      }
    } catch (_) {
      // The email's words are kept even if its files cannot be read.
    }
    String write(String name, List<int> bytes) {
      dir.createSync(recursive: true);
      final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      var path = p.join(dir.path, safe);
      for (var n = 2; File(path).existsSync(); n++) {
        path = p.join(dir.path, '${p.basenameWithoutExtension(safe)} ($n)${p.extension(safe)}');
      }
      File(path).writeAsBytesSync(bytes);
      return path;
    }

    final used = <int>{};
    for (final f in wanted) {
      final kept = f['path'] as String?;
      if (kept != null && File(kept).existsSync()) {
        files.add(OutgoingAttachment(fileName: '${f['fileName']}', mimeType: '${f['mimeType']}', path: kept, contentId: f['contentId'] as String?));
        continue;
      }
      final i = parts.indexWhere((x) => x.name == f['fileName'] && !used.contains(parts.indexOf(x)));
      if (i < 0) continue;
      used.add(i);
      files.add(OutgoingAttachment(fileName: '${f['fileName']}', mimeType: '${f['mimeType']}', path: write(parts[i].name, parts[i].bytes), contentId: f['contentId'] as String?));
    }
    // Pictures in the words: one whose file is not on this device comes
    // from the email.
    for (final m in RegExp(r'''src=["']([^"']+)["']''').allMatches(bodyHtml).toList()) {
      final src = m.group(1)!;
      if (src.startsWith('http') || src.startsWith('cid:') || src.startsWith('data:')) continue;
      final path = src.startsWith('file://') ? Uri.parse(src).toFilePath() : src;
      if (File(path).existsSync()) continue;
      final name = p.basename(path.replaceAll('\\', '/'));
      final i = [for (var j = 0; j < parts.length; j++) j].where((j) => !used.contains(j) && parts[j].cid != null && parts[j].name == name).firstOrNull;
      if (i == null) continue;
      used.add(i);
      final now = write(parts[i].name, parts[i].bytes);
      bodyHtml = bodyHtml.replaceAll(src, now);
      if (bodyJson != null) bodyJson = bodyJson.replaceAll(jsonEncode(src).substring(1, jsonEncode(src).length - 1), jsonEncode(now).substring(1, jsonEncode(now).length - 1));
    }

    List<RemoteAddress> people(Object? v) => [for (final a in (v as List?) ?? const []) if (a is List && a.isNotEmpty) RemoteAddress('${a[0]}', a.length > 1 ? '${a[1]}' : '')];
    return _db.saveDraft(DraftsCompanion(
      accountId: Value(accountId),
      identityId: Value(identity?.id),
      kind: Value(original == null && '${d['kind']}' != 'new' ? 'new' : '${d['kind'] ?? 'new'}'),
      rowKey: Value(d['rowKey'] as String?),
      inReplyToMessageId: Value(original?.id),
      recipientsTo: Value(AddressJson.encode(people(d['to']))),
      recipientsCc: Value(AddressJson.encode(people(d['cc']))),
      recipientsBcc: Value(AddressJson.encode(people(d['bcc']))),
      subject: Value('${d['subject'] ?? ''}'),
      bodyJson: Value(bodyJson),
      bodyHtml: Value(bodyHtml),
      attachmentsJson: Value(jsonEncode([for (final a in files) a.toJson()])),
      includeQuote: Value(d['includeQuote'] != false),
    ));
  }
}
