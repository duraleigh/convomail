import 'dart:convert';
import 'dart:io';

import 'package:convomail/helper/helper_client.dart';

/// A stand-in for the helper that speaks its protocol from memory: joining
/// by code, one stream of items, pushes from devices, the first sending-up.
/// No test reaches a real helper through this.
class FakeHelper {
  final Map<String, ({Map<String, Object?> data, bool deleted, int seq, int? origin})> items = {};
  int seq = 0;

  /// Tokens of devices that joined, by device id.
  final Map<int, String> tokens = {};
  final Map<int, String> names = {};
  String? code = 'GOODCODE';

  /// Everything devices sent with a push, in order.
  final List<Map<String, Object?>> pushed = [];

  /// Senders received in the first sending-up, and Message-IDs of sent mail.
  final List<Map<String, Object?>> seeded = [];
  final Set<String> myIds = {};
  int? seedAt;

  /// When true, every call fails as an unplugged network would.
  bool unreachable = false;

  /// How the assistant is doing, as the real helper reports it.
  Map<String, Object?> assistant = {'hasKey': false, 'on': false, 'model': '', 'modelName': '', 'ceiling': 10000000, 'month': 0, 'today': 0, 'problem': '', 'problemKind': '', 'waiting': 0, 'read': 0, 'focus': 0};

  /// The clock offset the device last sent, in minutes.
  String? zone;

  /// The mailbox the helper holds, and what Google allows it. An empty
  /// email means no mailbox is connected yet.
  String mailbox = 'me@example.com';
  String mailboxName = 'Clay Example';
  bool grantsMail = true;
  bool grantsCalendar = true;
  bool grantsContacts = true;

  /// Passes handed to devices, and how long each lasts.
  int passes = 0;
  int passSeconds = 3600;

  /// The addresses the owner sends from, as devices handed them over.
  final Map<String, Map<String, Object?>> sending = {};
  int sendingRev = 0;
  int sendingPuts = 0;

  /// Alerts: what the phone app needs to sign up (null until set up), and
  /// what each device said about where to reach it.
  Map<String, String>? alertsApp;
  final Map<int, Map<String, Object?>> pushAddresses = {};

  /// Devices that said Précis was open in front of the user.
  final Set<int> inFront = {};

  /// Emails set for later, as kept: the email (base64), from, to, what is
  /// kept to open it again, when, and whether it was sent.
  final Map<String, Map<String, Object?>> later = {};
  final List<String> laterSent = [];

  /// Why a Send now fails, when it should.
  String? laterRefuse;

  /// Kinds the helper refuses, to check one bad change cannot block others.
  final Set<String> refuse = {};
  int calls = 0;
  int seedCalls = 0;

  /// Stops the first sending-up after this many sender batches (as if the
  /// app were closed part-way); null lets it finish.
  int? failSeedAfter;

  String _key(String kind, String k) => '$kind\u0000$k';

  /// The helper itself writes an item (a decision, or a change from another
  /// device).
  void put(String kind, String k, Map<String, Object?> data, {int? origin}) {
    items[_key(kind, k)] = (data: data, deleted: false, seq: ++seq, origin: origin);
  }

  void remove(String kind, String k, {int? origin}) {
    items[_key(kind, k)] = (data: const {}, deleted: true, seq: ++seq, origin: origin);
  }

  Map<String, Object?>? item(String kind, String k) {
    final i = items[_key(kind, k)];
    return i == null || i.deleted ? null : i.data;
  }

  bool gone(String kind, String k) => items[_key(kind, k)]?.deleted ?? false;

  /// Everything pushed of one kind, newest last.
  List<Map<String, Object?>> pushedOf(String kind) => [for (final p in pushed) if (p['kind'] == kind) p];

  Future<HelperResponse> call(String method, Uri uri, {Map<String, String> headers = const {}, String? body}) async {
    calls++;
    if (unreachable) throw const SocketException('no route');
    HelperResponse json(Object data, [int status = 200]) => HelperResponse(status, jsonEncode(data));
    final j = body == null || body.isEmpty ? const <String, Object?>{} : (jsonDecode(body) as Map).cast<String, Object?>();
    final path = uri.path;
    if (path == '/api/ping') return json({'ok': true, 'version': 'fake'});
    if (path == '/api/pair') {
      if (code == null || '${j['code']}'.replaceAll(RegExp('[^A-Za-z0-9]'), '').toUpperCase() != code) return json({'error': 'That code is not right, or it is more than 10 minutes old.'}, 403);
      code = null;
      final id = tokens.length + 1;
      tokens[id] = '$id.token-for-device-$id-xxxxxxxxxxxxxxxxxxxx';
      names[id] = '${j['name']}';
      return json({'device': id, 'token': tokens[id], 'seq': 0});
    }
    final token = headers['X-Precis-Token'];
    zone = headers['X-Precis-Zone'] ?? zone;
    final device = tokens.entries.where((e) => e.value == token).map((e) => e.key).firstOrNull;
    if (device == null) return json({'error': 'This device is not signed in to the helper.'}, 401);
    if (headers['X-Precis-Front'] == '1') inFront.add(device);
    switch ('$method $path') {
      case 'GET /api/changes':
        final since = int.tryParse(uri.queryParameters['since'] ?? '') ?? 0;
        final rows = items.entries.where((e) => e.value.seq > since).toList()..sort((a, b) => a.value.seq.compareTo(b.value.seq));
        final page = rows.take(500).toList();
        return json({
          'items': [
            for (final e in page)
              if (e.value.origin != device) {'kind': e.key.split('\u0000')[0], 'k': e.key.split('\u0000')[1], 'data': e.value.data, 'deleted': e.value.deleted, 'seq': e.value.seq},
          ],
          'next': page.isEmpty ? since : page.last.value.seq,
          'more': rows.length > 500,
          'assistant': assistant['on'] == true && assistant['hasKey'] == true,
          'sending': sendingRev,
          'alerts': alertsApp != null,
        });
      case 'GET /api/account':
        if (mailbox.isEmpty) return json({'error': 'No mailbox is connected to the helper yet.'}, 409);
        return json({'email': mailbox, 'name': mailboxName, 'grants': {'mail': grantsMail, 'calendar': grantsCalendar, 'contacts': grantsContacts}, 'sending': sendingRev});
      case 'GET /api/google/token':
        if (mailbox.isEmpty) return json({'error': 'No mailbox is connected to the helper yet.'}, 409);
        if (!grantsMail) return json({'error': 'Google has not allowed this yet. Open the helper’s page and press Connect Google again.'}, 409);
        final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        return json({'email': mailbox, 'access': 'pass-${++passes}', 'expires': now + passSeconds, 'now': now});
      case 'GET /api/sending':
        return json({'addresses': [for (final e in sending.entries) {'email': e.key, ...e.value}], 'rev': sendingRev});
      case 'POST /api/sending':
        sendingPuts++;
        var changed = 0;
        for (final a in (j['addresses'] as List?) ?? const []) {
          final m = (a as Map).cast<String, Object?>();
          final email = '${m.remove('email')}'.toLowerCase();
          if (m['deleted'] == true) {
            changed += sending.remove(email) == null ? 0 : 1;
          } else if (jsonEncode(sending[email]) != jsonEncode(m)) {
            sending[email] = m;
            changed++;
          }
        }
        if (changed > 0) sendingRev++;
        return json({'changed': changed, 'rev': sendingRev});
      case 'GET /api/alerts':
        return json({'ready': alertsApp != null, 'app': alertsApp});
      case 'POST /api/devices/push':
        pushAddresses[device] = {...?pushAddresses[device], ...j};
        return json({'ok': true, 'alerts': alertsApp != null});
      case 'POST /api/assistant':
        if (j['ceiling'] is int) assistant = {...assistant, 'ceiling': j['ceiling']};
        if (j['on'] is bool) {
          if (j['on'] == true && assistant['hasKey'] != true) return json({'error': 'The assistant has no key or reader yet. Set it on the helper’s page.'}, 409);
          assistant = {...assistant, 'on': j['on']};
        }
        return json({'assistant': assistant});
      case 'POST /api/push':
        final list = [for (final i in (j['items'] as List?) ?? const []) (i as Map).cast<String, Object?>()];
        for (final i in list) {
          if (refuse.contains(i['kind'] ?? i['op'])) return json({'error': 'That kind of change is not one a device may send.'}, 400);
        }
        // With "echo", the device that made a change hears it back too.
        final origin = j['echo'] == true ? null : device;
        for (final i in list) {
          pushed.add(i);
          if (i['op'] == 'unmove') {
            // A move by hand, taken back: the only thing that undoes one.
            final old = item('sender', '${i['k']}');
            if (old != null) put('sender', '${i['k']}', {...old, 'src': 'auto'}, origin: origin);
          }
          if (i['op'] != null) continue;
          if (i['deleted'] == true) {
            remove('${i['kind']}', '${i['k']}', origin: origin);
          } else {
            put('${i['kind']}', '${i['k']}', (i['data'] as Map).cast<String, Object?>(), origin: origin);
          }
        }
        return json({'applied': list.length, 'seq': seq});
      case 'POST /api/seed':
        final senders = [for (final s in (j['senders'] as List?) ?? const []) (s as Map).cast<String, Object?>()];
        if (senders.isNotEmpty) {
          seedCalls++;
          if (failSeedAfter != null && seedCalls > failSeedAfter!) throw const SocketException('closed part-way');
        }
        seedAt = (j['at'] as num?)?.toInt();
        myIds.addAll([for (final m in (j['myIds'] as List?) ?? const []) '$m']);
        for (final s in senders) {
          seeded.add(s);
          put('sender', '${s['k']}', (s['item'] as Map).cast<String, Object?>(), origin: device);
        }
        return json({'senders': senders.length, 'seq': seq});
      case 'GET /api/status':
        return json({
          'version': 'fake',
          'now': DateTime.now().millisecondsSinceEpoch ~/ 1000,
          'seq': seq,
          'device': {'id': device, 'name': names[device], 'kind': 'windows'},
          'accounts': [
            {'email': 'me@example.com', 'lastChecked': DateTime.now().millisecondsSinceEpoch ~/ 1000 - 30, 'firstReadDone': false, 'firstRead': 200, 'notice': false, 'error': null},
          ],
          'timer': DateTime.now().millisecondsSinceEpoch ~/ 1000 - 20,
          'emails': 200,
          'assistant': assistant,
        });
      case 'POST /api/later':
        final id = (j['id'] as String?) ?? 'later-${later.length + 1}-xxxxxxxx';
        final view = (j['view'] as Map?)?.cast<String, Object?>() ?? const {};
        later[id] = {'raw': j['raw'], 'from': j['from'], 'rcpts': j['rcpts'], 'draft': j['draft'], 'at': j['at']};
        put('later', id, {'at': j['at'], 'from': j['from'], 'to': view['to'], 'subject': view['subject'], 'snippet': view['snippet'], 'n': view['n'], 'state': 'waiting'});
        return json({'id': id, 'at': j['at']});
      case 'POST /api/later/time':
        final l = later['${j['id']}'];
        if (l == null) return json({'ok': false});
        l['at'] = j['at'];
        put('later', '${j['id']}', {...?item('later', '${j['id']}'), 'at': j['at'], 'state': 'waiting'});
        return json({'ok': true});
      case 'POST /api/later/cancel':
        final l = later.remove('${j['id']}');
        if (l == null) return json({'gone': true});
        remove('later', '${j['id']}');
        return json({'draft': l['draft'], 'raw': l['raw'], 'at': l['at']});
      case 'GET /api/later/get':
        final l = later[uri.queryParameters['id']];
        if (l == null) return json({'gone': true});
        return json({'draft': l['draft'], 'raw': l['raw'], 'at': l['at']});
      case 'POST /api/later/now':
        final id = '${j['id']}';
        if (laterRefuse != null) {
          put('later', id, {...?item('later', id), 'state': 'failed', 'error': laterRefuse});
          return json({'ok': false, 'error': laterRefuse});
        }
        if (later.remove(id) == null) return json({'ok': false, 'error': 'It is no longer waiting.'});
        laterSent.add(id);
        remove('later', id);
        return json({'ok': true});
      case 'GET /api/devices':
        return json({
          'devices': [for (final e in names.entries) if (tokens.containsKey(e.key)) {'id': e.key, 'name': e.value, 'kind': 'windows', 'created': 1, 'last_seen': DateTime.now().millisecondsSinceEpoch ~/ 1000, 'revoked': 0}],
          'me': device,
        });
      case 'POST /api/devices/code':
        code = 'NEXTCODE';
        return json({'code': code, 'minutes': 10});
      case 'POST /api/devices/signout':
        tokens.remove((j['id'] as num?)?.toInt() ?? device);
        return json({'ok': true});
    }
    return json({'error': 'The helper does not know that address.'}, 404);
  }

  /// Signs a device out from "another device".
  void signOut(int id) => tokens.remove(id);
}
