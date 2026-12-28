import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:appflowy_editor/appflowy_editor.dart' show Node;
import 'package:desktop_drop/desktop_drop.dart';
import 'package:drift/drift.dart' show Value;
import 'package:enough_mail/enough_mail.dart' show MediaType;
import 'package:file_selector/file_selector.dart' show XTypeGroup, openFiles;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../../app/account_scope.dart';
import '../../../../app/compose_state.dart';
import '../../../../app/layout.dart';
import '../../../../domain/signature.dart';
import '../../../../mail/mail_transport.dart';
import '../../../../mail/models.dart';
import '../../../../mail/outgoing.dart';
import '../../../../mail/sending_route.dart';
import '../../../../store/compose_queries.dart';
import '../../../../store/database.dart';
import '../../../../store/sync_queries.dart';
import '../../../../sync/send_later.dart';
import '../../../../sync/send_service.dart';
import '../../../../sync/waiting_sends.dart';
import '../../../phone/phone_parts.dart';
import '../../../theme/phone_theme.dart';
import '../../../theme/tokens.dart';
import '../../../widgets/app_icon.dart';
import '../../../widgets/send_later_picker.dart';
import '../../../widgets/wavy_progress.dart';
import '../../settings/sending_setup_dialog.dart';
import 'compose_editor.dart';
import 'recipient_field.dart';

/// Every identity across accounts, for the From selector.
final allIdentitiesProvider = StreamProvider<List<Identity>>((ref) => ref.watch(databaseProvider).watchAllIdentities());

/// Shared composer used by the right-pane new message and the inline reply
/// (spec 4.4). Owns recipients, subject, editor, attachments, autosave, and
/// the send flow with progress and failure feedback.
class ComposeForm extends ConsumerStatefulWidget {
  const ComposeForm({super.key, required this.request, required this.onClose, this.compact = false, this.fill = false, this.existingDraft, this.header, this.onSubject, this.onPopOut});

  /// Told the subject whenever it changes (the PC's writing window shows it
  /// as its title).
  final ValueChanged<String>? onSubject;

  /// The PC's reply box: move what is written to the writing window.
  final VoidCallback? onPopOut;

  final ComposeRequest request;

  /// Called after send, discard, or close.
  final VoidCallback onClose;

  /// Inline reply layout: bounded editor height, tighter padding.
  final bool compact;

  /// With [compact]: the writing area takes all the height there is and
  /// gives it up as the keyboard rises, so the words being typed and the
  /// Send button are never behind the keyboard. Used on a phone, where a
  /// reply has the whole screen.
  final bool fill;

  /// A saved draft to resume instead of starting fresh.
  final Draft? existingDraft;

  /// Optional row above the fields (title + close button).
  final Widget? header;

  @override
  ConsumerState<ComposeForm> createState() => _ComposeFormState();
}

class _ComposeFormState extends ConsumerState<ComposeForm> {
  final _subject = TextEditingController();
  final _toFocus = FocusNode(debugLabel: 'compose-to');

  /// On a phone with the keyboard up, the people a message goes to fold to
  /// one line while the message is written, so there is room to see it.
  /// True while one of the address lines (or the subject) is being typed in.
  bool _peopleOpen = false;
  final _editorFocus = FocusNode(debugLabel: 'compose-editor');
  ComposeEditorController? _editor;

  List<RemoteAddress> _to = [];
  List<RemoteAddress> _cc = [];
  List<RemoteAddress> _bcc = [];
  bool _showCcBcc = false;
  final List<OutgoingAttachment> _attachments = [];
  bool _includeQuote = true;

  /// The formatting bar is out of the way until asked for.
  bool _formatting = false;

  /// Replies keep their subject; it opens for editing on request.
  bool _showSubject = false;
  int? _accountId;
  int? _identityId;
  int? _draftId;
  Message? _original;
  bool _loading = true;
  bool _dragging = false;
  bool _sending = false;
  String? _error;
  Timer? _saveTimer;
  late final String _token = 'compose-$hashCode';
  late final SendProgressNotifier _progress;

  AppDatabase get _db => ref.read(databaseProvider);

  /// A resumed draft keeps its own kind (reply vs forward).
  String get _kind => _kindNow ?? widget.existingDraft?.kind ?? widget.request.kind;

  /// Set when a reply is turned into "Reply all" or "Forward" from its title.
  String? _kindNow;

  @override
  void initState() {
    super.initState();
    _progress = ref.read(sendProgressProvider.notifier);
    _subject.addListener(_touched);
    _subject.addListener(() => widget.onSubject?.call(_subject.text));
    unawaited(_init());
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    _subject.dispose();
    _toFocus.dispose();
    _editorFocus.dispose();
    _editor?.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    final req = widget.request;
    final draft = widget.existingDraft;
    Identity? identity;
    String? bodyJson;
    String? bodyHtml;

    if (req.messageId != null) {
      _original = await _db.messageById(req.messageId!);
    } else if (draft?.inReplyToMessageId != null) {
      _original = await _db.messageById(draft!.inReplyToMessageId!);
    }

    if (draft != null) {
      _accountId = draft.accountId;
      _identityId = draft.identityId;
      _to = AddressJson.decode(draft.recipientsTo);
      _cc = AddressJson.decode(draft.recipientsCc);
      _bcc = AddressJson.decode(draft.recipientsBcc);
      _showCcBcc = _cc.isNotEmpty || _bcc.isNotEmpty;
      _subject.text = draft.subject;
      _includeQuote = draft.includeQuote;
      _draftId = draft.id;
      bodyJson = draft.bodyJson;
      bodyHtml = draft.bodyHtml;
      try {
        for (final j in (jsonDecode(draft.attachmentsJson) as List)) {
          final a = OutgoingAttachment.fromJson(j as Map<String, dynamic>);
          if (a != null && File(a.path!).existsSync()) _attachments.add(a);
        }
      } catch (_) {}
      if (_identityId != null) identity = await _db.identityById(_identityId!);
    } else {
      final original = _original;
      if (original != null) {
        _accountId = original.accountId;
        identity = await _db.identityForReply(original.accountId, original.id);
        _identityId = identity?.id;
        final parts = await _db.participantsOf(original.id);
        final others = parts.where((p) => !p.isMe);
        RemoteAddress addr(MessageParticipant p) => RemoteAddress(p.address, p.name);
        if (req.isForward) {
          _subject.text = SendService.derivedSubject(original, forward: true);
        } else {
          _subject.text = SendService.derivedSubject(original, forward: false);
          if (original.isFromMe) {
            _to = others.where((p) => p.role == 'to').map(addr).toList();
          } else {
            _to = [RemoteAddress(original.fromAddress, original.fromName)];
          }
          if (req.isReplyAll) {
            final seen = {for (final a in _to) a.address.toLowerCase()};
            final extraTo = others.where((p) => p.role == 'to' && !seen.contains(p.address.toLowerCase())).map(addr);
            _to = [..._to, ...extraTo];
            seen.addAll(_to.map((a) => a.address.toLowerCase()));
            _cc = others.where((p) => p.role == 'cc' && !seen.contains(p.address.toLowerCase())).map(addr).toList();
            _showCcBcc = _cc.isNotEmpty;
          }
        }
      } else {
        final accounts = await _db.allAccounts();
        final scope = ref.read(accountScopeProvider);
        final account = accounts.where((a) => a.id == scope).firstOrNull ?? accounts.where((a) => a.enabled).firstOrNull ?? accounts.firstOrNull;
        _accountId = account?.id;
        if (account != null) {
          identity = (await _db.identitiesForAccount(account.id)).firstOrNull;
          _identityId = identity?.id;
        }
        _to = [for (final t in req.to) ...?parseRecipients(t)];
        _subject.text = req.subject;
        // Words that came with it (a clicked email link, something shared
        // from another app): each of their lines kept.
        if (req.body.trim().isNotEmpty) bodyHtml = _paragraphs(req.body);
        // Files that came with it. One that is no longer there is left out.
        for (final path in req.attachments) {
          if (!File(path).existsSync() || _attachments.any((a) => a.path == path)) continue;
          _attachments.add(OutgoingAttachment(fileName: p.basename(path), mimeType: MimeFactory.imageMimeType(path) ?? MediaType.guessFromFileName(path).text, path: path));
        }
      }
      // A reply that comes with words already written (an email the
      // assistant wrote for the user to look over): each of its lines kept.
      if (_original != null && !req.isForward && req.body.isNotEmpty) bodyHtml = _paragraphs(req.body);
    }

    _editor = ComposeEditorController(bodyJson: bodyJson, html: bodyHtml, signature: identity == null || draft != null ? const <Node>[] : signatureNodes(identity));
    _editor!.addListener(_touched);
    if (!mounted) return;
    setState(() => _loading = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_to.isEmpty) {
        _toFocus.requestFocus();
      } else {
        // A reply: the cursor goes in the message, at its start.
        _editorFocus.requestFocus();
        _editor?.cursorToStart();
      }
    });
  }

  /// Plain words as the message's paragraphs: a blank line starts a new
  /// one, and a line break inside one is kept.
  static String _paragraphs(String words) => [
        for (final para in words.replaceAll('\r\n', '\n').split(RegExp(r'\n\s*\n')))
          if (para.trim().isNotEmpty) '<p>${const HtmlEscape().convert(para.trim()).replaceAll('\n', '<br>')}</p>',
      ].join();

  // ---- drafts ----------------------------------------------------------------

  void _touched() {
    if (_loading) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 1500), () => unawaited(_saveDraft()));
  }

  bool get _hasContent => _to.isNotEmpty || _cc.isNotEmpty || _bcc.isNotEmpty || _subject.text.trim().isNotEmpty || !(_editor?.isEmpty ?? true) || _attachments.isNotEmpty;

  Future<void> _saveDraft() async {
    if (!mounted || _accountId == null || _editor == null) return;
    if (!_hasContent) {
      if (_draftId != null) {
        await _db.deleteDraft(_draftId!);
        _draftId = null;
      }
      return;
    }
    final id = await _db.saveDraft(
      DraftsCompanion(
        id: _draftId == null ? const Value.absent() : Value(_draftId!),
        accountId: Value(_accountId!),
        identityId: Value(_identityId),
        kind: Value(_kind),
        rowKey: Value(widget.request.rowKey ?? widget.existingDraft?.rowKey),
        inReplyToMessageId: Value(_original?.id),
        recipientsTo: Value(AddressJson.encode(_to)),
        recipientsCc: Value(AddressJson.encode(_cc)),
        recipientsBcc: Value(AddressJson.encode(_bcc)),
        subject: Value(_subject.text),
        bodyJson: Value(_editor!.toJson()),
        bodyHtml: Value(_editor!.toHtml()),
        attachmentsJson: Value(jsonEncode([for (final a in _attachments) a.toJson()])),
        includeQuote: Value(_includeQuote),
      ),
    );
    if (mounted) _draftId = id;
  }

  Future<void> _discard() async {
    _saveTimer?.cancel();
    if (_draftId != null) await _db.deleteDraft(_draftId!);
    _draftId = null;
    widget.onClose();
  }

  Future<void> _close() async {
    _saveTimer?.cancel();
    await _saveDraft();
    widget.onClose();
  }

  // ---- attachments -----------------------------------------------------------

  void _addFiles(List<String> paths) {
    setState(() {
      for (final path in paths) {
        if (_attachments.any((a) => a.path == path)) continue;
        _attachments.add(OutgoingAttachment(fileName: p.basename(path), mimeType: MimeFactory.imageMimeType(path) ?? MediaType.guessFromFileName(path).text, path: path));
      }
    });
    _touched();
  }

  Future<void> _pickFiles() async {
    final files = await openFiles();
    if (files.isNotEmpty) _addFiles([for (final f in files) f.path]);
  }

  Future<void> _pickPictures() async {
    final files = await openFiles(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Images', extensions: ['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp']),
      ],
    );
    for (final f in files) {
      await _editor!.insertImage(f.path);
    }
  }

  /// A reply becomes "Reply all" or "Forward" (or back) with what is written
  /// kept: only who it goes to and its subject change.
  Future<void> _switchKind(String kind) async {
    final original = _original;
    if (original == null || kind == _kind) return;
    final parts = await _db.participantsOf(original.id);
    if (!mounted) return;
    final others = parts.where((p) => !p.isMe);
    RemoteAddress addr(MessageParticipant p) => RemoteAddress(p.address, p.name);
    var to = <RemoteAddress>[];
    var cc = <RemoteAddress>[];
    if (kind != 'forward') {
      to = original.isFromMe ? others.where((p) => p.role == 'to').map(addr).toList() : [RemoteAddress(original.fromAddress, original.fromName)];
      if (kind == 'replyAll') {
        final seen = {for (final a in to) a.address.toLowerCase()};
        to = [...to, ...others.where((p) => p.role == 'to' && !seen.contains(p.address.toLowerCase())).map(addr)];
        seen.addAll(to.map((a) => a.address.toLowerCase()));
        cc = others.where((p) => p.role == 'cc' && !seen.contains(p.address.toLowerCase())).map(addr).toList();
      }
    }
    setState(() {
      _kindNow = kind;
      _to = to;
      _cc = cc;
      _showCcBcc = cc.isNotEmpty || _bcc.isNotEmpty;
      _subject.text = SendService.derivedSubject(original, forward: kind == 'forward');
    });
    _touched();
    if (to.isEmpty) _toFocus.requestFocus();
  }

  // ---- send ------------------------------------------------------------------

  Future<void> _send() async {
    if (_sending || _editor == null) return;
    if (_to.isEmpty && _cc.isEmpty && _bcc.isEmpty) {
      setState(() => _error = 'Add at least one recipient.');
      _toFocus.requestFocus();
      return;
    }
    if (_accountId == null) {
      setState(() => _error = 'Add an account in Settings before sending.');
      return;
    }
    _saveTimer?.cancel();
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() {
      _sending = true;
      _error = null;
    });
    await _saveDraft();
    final submission = ComposeSubmission(
      accountId: _accountId!,
      identityId: _identityId,
      to: _to,
      cc: _cc,
      bcc: _bcc,
      subject: _subject.text.trim(),
      bodyHtml: _editor!.toHtml(),
      attachments: _attachments,
      inReplyToMessageId: _original?.id,
      kind: _kind,
      includeQuote: _includeQuote,
      draftId: _draftId,
    );
    final recipientsLabel = _to.isNotEmpty ? (_to.first.name.isEmpty ? _to.first.address : _to.first.name) + (_to.length > 1 ? ' +${_to.length - 1}' : '') : '${_cc.length + _bcc.length} recipients';
    try {
      // An address that cannot send yet says so here, before anything is handed over.
      final identity = _identityId == null ? null : await _db.identityById(_identityId!);
      final account = await _db.accountById(_accountId!);
      if (identity != null && account != null && needsSendingSetup(identity, account)) {
        throw MailTransportException("Mail from ${identity.email} can't be sent until its password is added. Settings → Accounts → ${identity.email} → Set up sending.", isAuthFailure: true);
      }
      // The message is handed over and this box closes at once: sending
      // carries on behind it, and says "Sent" (with its sound) when it has gone.
      await ref.read(waitingSendsProvider).submit(submission, to: recipientsLabel);
      if (!mounted) return;
      _draftId = null;
      _progress.clear(_token);
      widget.onClose();
    } on MailTransportException catch (e) {
      if (e.offline) {
        // No signal: the message waits, and goes out by itself when the
        // signal returns. Nothing more to press.
        await ref.read(waitingSendsProvider).keep(submission);
        if (!mounted) return;
        _draftId = null;
        _progress.clear(_token);
        messenger?.showSnackBar(SnackBar(
          persist: false,
          duration: const Duration(seconds: 8),
          content: Text('No signal. Your message to $recipientsLabel is waiting, and will be sent when the signal returns.'),
          behavior: SnackBarBehavior.floating,
        ));
        widget.onClose();
        return;
      }
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e.message;
      });
    }
  }

  // ---- send later ------------------------------------------------------------

  /// Asks when, then hands the finished email to the live site, which sends
  /// it at that time whether or not this device is on.
  Future<void> _sendLater() async {
    if (_sending || _editor == null) return;
    if (_to.isEmpty && _cc.isEmpty && _bcc.isEmpty) {
      setState(() => _error = 'Add at least one recipient.');
      _toFocus.requestFocus();
      return;
    }
    if (_accountId == null) {
      setState(() => _error = 'Add an account in Settings before sending.');
      return;
    }
    final later = ref.read(sendLaterProvider);
    if (!later.available) {
      setState(() => _error = 'Send later needs the live site, and this device is not joined to it.');
      return;
    }
    final at = await pickSendLaterTime(context, before: widget.request.laterAt);
    if (at == null || !mounted) return;
    _saveTimer?.cancel();
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() {
      _sending = true;
      _error = null;
    });
    await _saveDraft();
    final submission = ComposeSubmission(
      accountId: _accountId!,
      identityId: _identityId,
      to: _to,
      cc: _cc,
      bcc: _bcc,
      subject: _subject.text.trim(),
      bodyHtml: _editor!.toHtml(),
      attachments: _attachments,
      inReplyToMessageId: _original?.id,
      kind: _kind,
      includeQuote: _includeQuote,
      draftId: _draftId,
    );
    final label = _to.isNotEmpty ? (_to.first.name.isEmpty ? _to.first.address : _to.first.name) + (_to.length > 1 ? ' +${_to.length - 1}' : '') : '${_cc.length + _bcc.length} recipients';
    try {
      await later.schedule(submission, at, label: label, bodyJson: _editor!.toJson(), rowKey: widget.request.rowKey ?? widget.existingDraft?.rowKey);
      if (!mounted) return;
      _draftId = null;
      messenger?.showSnackBar(SnackBar(
        key: const ValueKey('later-set'),
        persist: false,
        duration: const Duration(seconds: 6),
        content: Text('Set to send ${laterWhen(at)}. It is in Scheduled.'),
        behavior: SnackBarBehavior.floating,
      ));
      widget.onClose();
    } on MailTransportException catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = 'It was not set for later: $e';
      });
    }
  }

  // ---- build -----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final phone = isCompactLayout(context, ref);
    // The phone's look: Gmail's compose page.
    final look = PhoneLook.of(context);
    final gmail = look != null;
    // The PC in a wide window: no top bar of its own (it sits in the
    // writing window, or in a box under an email); Send and the rest are
    // along the bottom.
    final pcWide = look != null && look.pc && !phone;
    final touch = ref.watch(isTouchDeviceProvider);
    // On a phone the words in the form are a size larger.
    final theme = Theme.of(context);
    final text = phone ? theme.textTheme.copyWith(bodyMedium: theme.textTheme.bodyLarge) : theme.textTheme;
    if (_loading || _editor == null) {
      return const SizedBox(height: 160, child: Center(child: CircularProgressIndicator()));
    }
    final identities = ref.watch(allIdentitiesProvider).value ?? const <Identity>[];
    final progress = ref.watch(sendProgressProvider)[_token];
    final inFlight = _sending && (progress?.inFlight ?? true);
    final showQuoteToggle = _original != null && _kind != 'forward';
    final subjectVisible = (gmail && !pcWide) || !_kind.startsWith('reply') || _showSubject || !widget.compact;

    final people = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RecipientField(
          label: 'To',
          recipients: _to,
          focusNode: _toFocus,
          onChanged: (v) {
            setState(() => _to = v);
            _touched();
          },
          // On a phone there is no room for two word links beside a name:
          // one small arrow opens Cc, Bcc and the subject together.
          trailing: pcWide
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!_showCcBcc) _fieldLink('Cc Bcc', () => setState(() => _showCcBcc = true), scheme, text, key: const ValueKey('compose-show-more')),
                    if (!subjectVisible) _fieldLink('Subject', () => setState(() => _showSubject = true), scheme, text, key: const ValueKey('compose-show-subject')),
                  ],
                )
              : phone
              ? (_showCcBcc && subjectVisible
                  ? null
                  : IconButton(
                      key: const ValueKey('compose-show-more'),
                      tooltip: 'Cc, Bcc and subject',
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: BoxConstraints.tightFor(width: gmail ? 40 : 36, height: 40),
                      icon: AppIcon(Icons.expand_more_rounded, color: scheme.onSurfaceVariant),
                      onPressed: () => setState(() {
                        _showCcBcc = true;
                        _showSubject = true;
                      }),
                    ))
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!_showCcBcc) _fieldLink('Cc/Bcc', () => setState(() => _showCcBcc = true), scheme, text),
                    if (!subjectVisible) _fieldLink('Subject', () => setState(() => _showSubject = true), scheme, text, key: const ValueKey('compose-show-subject')),
                  ],
                ),
        ),
        if (_showCcBcc) ...[
          _line(scheme),
          RecipientField(
            label: 'Cc',
            recipients: _cc,
            onChanged: (v) {
              setState(() => _cc = v);
              _touched();
            },
          ),
          _line(scheme),
          RecipientField(
            label: 'Bcc',
            recipients: _bcc,
            onChanged: (v) {
              setState(() => _bcc = v);
              _touched();
            },
          ),
        ],
        if (subjectVisible && gmail) ...[
          _line(scheme),
          // Gmail's subject line: no label, the word waits in the line itself.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Center(
                child: TextField(
                  key: const ValueKey('compose-subject'),
                  controller: _subject,
                  decoration: InputDecoration(
                    isDense: true,
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    hintText: 'Subject',
                    hintStyle: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
                    contentPadding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  style: text.bodyMedium,
                  textCapitalization: TextCapitalization.sentences,
                  textInputAction: TextInputAction.next,
                  onSubmitted: (_) => _editorFocus.requestFocus(),
                ),
              ),
            ),
          ),
        ] else if (subjectVisible) ...[
          _line(scheme),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                SizedBox(
                  width: fieldLabelWidth,
                  child: Text('Subject', style: fieldLabelStyle(context)),
                ),
                Expanded(
                  child: TextField(
                    key: const ValueKey('compose-subject'),
                    controller: _subject,
                    decoration: const InputDecoration(
                      isDense: true,
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      hintText: 'Subject',
                      contentPadding: EdgeInsets.symmetric(vertical: 12),
                    ),
                    style: text.bodyMedium,
                    textInputAction: TextInputAction.next,
                    onSubmitted: (_) => _editorFocus.requestFocus(),
                  ),
                ),
              ],
            ),
          ),
        ],
        _line(scheme),
      ],
    );

    final editor = ComposeEditor(controller: _editor!, showToolbar: _formatting, focusNode: _editorFocus, onAttachFiles: _addFiles, onSend: _send, onEscape: _close, touch: touch, onCloseToolbar: () => setState(() => _formatting = false));

    // Laid out to the room there is: on a phone that is the screen above the keyboard.
    Widget layout(BuildContext context, BoxConstraints? box) {
    final roomKnown = phone && widget.fill && box != null && box.hasBoundedHeight;
    final keyboardUp = roomKnown && View.of(context).viewInsets.bottom > 0;
    final folded = keyboardUp && !_peopleOpen;
    Widget fields = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if ((gmail && !(pcWide && widget.compact)) || identities.length > 1 || !widget.compact) _fromRow(identities, scheme, text),
        if (folded) ...[
          _foldedPeople(scheme, text),
          _line(scheme),
        ] else
          Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onFocusChange: (inside) {
              if (mounted && _peopleOpen != inside) setState(() => _peopleOpen = inside);
            },
            child: people,
          ),
      ],
    );
    if (phone) fields = Theme(data: theme.copyWith(textTheme: text), child: fields);
    if (roomKnown) {
      // The address lines never take the writing area's room: past what can
      // be spared they scroll in their own space.
      fields = ConstrainedBox(
        constraints: BoxConstraints(maxHeight: math.max(96, box.maxHeight - _roomKeptForWriting)),
        child: SingleChildScrollView(key: const ValueKey('compose-fields-scroll'), child: fields),
      );
    }
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (pcWide) ...[
          ?widget.header,
          // A reply: the arrow switches between Reply, Reply all and Forward.
          if (widget.compact && _original != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 4, 0),
              child: Row(
                children: [
                  PopupMenuButton<String>(
                    key: const ValueKey('compose-kind'),
                    tooltip: 'Reply, Reply all or Forward',
                    onSelected: _switchKind,
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'reply', child: MenuLine(Icons.reply_rounded, 'Reply')),
                      PopupMenuItem(value: 'replyAll', child: MenuLine(Icons.reply_all_rounded, 'Reply all')),
                      PopupMenuItem(value: 'forward', child: MenuLine(Icons.forward_rounded, 'Forward')),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(8, 6, 2, 6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AppIcon(switch (_kind) { 'forward' => Icons.forward_rounded, 'replyAll' => Icons.reply_all_rounded, _ => Icons.reply_rounded }, size: 20, color: scheme.onSurfaceVariant),
                          const SizedBox(width: 8),
                          Text(switch (_kind) { 'forward' => 'Forward', 'replyAll' => 'Reply all', _ => 'Reply' }, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: scheme.onSurface)),
                          AppIcon(Icons.arrow_drop_down_rounded, size: 20, color: scheme.onSurfaceVariant),
                        ],
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (widget.onPopOut != null) IconButton(key: const ValueKey('compose-pop-out'), tooltip: 'Open in the writing window', visualDensity: VisualDensity.compact, icon: AppIcon(Icons.open_in_new_rounded, size: 18, color: scheme.onSurfaceVariant), onPressed: widget.onPopOut),
                  IconButton(key: const ValueKey('compose-close'), tooltip: 'Close (Esc)', visualDensity: VisualDensity.compact, icon: AppIcon(Icons.close_rounded, size: 18, color: scheme.onSurfaceVariant), onPressed: _close),
                ],
              ),
            ),
        ] else if (gmail) ...[
          // Gmail's top bar: back, then attach, send and the three dots.
          PhoneAppBar(
            onBack: _close,
            backKey: phoneBackKey,
            titleWidget: _original == null
                ? null
                : Align(
                    alignment: Alignment.centerLeft,
                    child: PopupMenuButton<String>(
                      key: const ValueKey('compose-kind'),
                      tooltip: 'Reply, Reply all or Forward',
                      onSelected: _switchKind,
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'reply', child: MenuLine(Icons.reply_rounded, 'Reply')),
                        PopupMenuItem(value: 'replyAll', child: MenuLine(Icons.reply_all_rounded, 'Reply all')),
                        PopupMenuItem(value: 'forward', child: MenuLine(Icons.forward_rounded, 'Forward')),
                      ],
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(4, 8, 0, 8),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(child: Text(switch (_kind) { 'forward' => 'Forward', 'replyAll' => 'Reply all', _ => 'Reply' }, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 22, color: scheme.onSurface))),
                            AppIcon(Icons.arrow_drop_down_rounded, color: scheme.onSurfaceVariant),
                          ],
                        ),
                      ),
                    ),
                  ),
            actions: [
              IconButton(key: const ValueKey('compose-attach'), tooltip: 'Attach files', onPressed: _pickFiles, icon: const AppIcon(Icons.attach_file_rounded)),
              IconButton(key: const ValueKey('compose-send'), tooltip: 'Send', onPressed: inFlight ? null : _send, icon: const AppIcon(Icons.send_rounded)),
              PopupMenuButton<String>(
                key: const ValueKey('compose-more'),
                tooltip: 'More',
                icon: const AppIcon(Icons.more_vert_rounded),
                onSelected: (v) {
                  switch (v) {
                    case 'format':
                      setState(() => _formatting = !_formatting);
                    case 'picture':
                      unawaited(_pickPictures());
                    case 'quote':
                      setState(() => _includeQuote = !_includeQuote);
                      _touched();
                    case 'discard':
                      unawaited(_discard());
                    case 'later':
                      unawaited(_sendLater());
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(key: ValueKey('compose-send-later'), value: 'later', child: MenuLine(Icons.schedule_send_rounded, 'Send later')),
                  PopupMenuItem(key: const ValueKey('compose-formatting'), value: 'format', child: MenuLine(Icons.text_format_rounded, _formatting ? 'Hide format bar' : 'Format')),
                  const PopupMenuItem(key: ValueKey('compose-image'), value: 'picture', child: MenuLine(Icons.image_outlined, 'Insert picture')),
                  if (showQuoteToggle)
                    PopupMenuItem(
                      key: const ValueKey('compose-quote'),
                      value: 'quote',
                      child: Row(
                        children: [
                          const Expanded(child: MenuLine(Icons.notes_rounded, 'Include earlier mail')),
                          if (_includeQuote) AppIcon(Icons.check_rounded, size: 20, color: scheme.primary),
                        ],
                      ),
                    ),
                  const PopupMenuItem(key: ValueKey('compose-discard'), value: 'discard', child: MenuLine(Icons.delete_outline_rounded, 'Discard draft')),
                ],
              ),
            ],
          ),
          if (inFlight)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  Expanded(child: WavyLinearProgress(semanticsLabel: progress?.label ?? 'Sending')),
                  const SizedBox(width: 12),
                  Text(progress?.label ?? 'Sending…', style: text.labelLarge!.copyWith(color: scheme.primary)),
                ],
              ),
            ),
        ] else if (widget.header != null)
          widget.header!,
        Padding(
          padding: gmail ? EdgeInsets.zero : EdgeInsets.fromLTRB(widget.compact ? 8 : 12, 0, widget.compact ? 8 : 12, 0),
          child: fields,
        ),
        if (widget.compact && !widget.fill)
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 150, maxHeight: 340),
            child: SizedBox(height: pcWide ? 170 : 260, child: editor),
          )
        else
          Expanded(child: editor),
        if (_attachments.isNotEmpty && gmail)
          // Gmail's attachment lines, under what is written.
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 132),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final a in _attachments)
                    Container(
                      margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                      padding: const EdgeInsets.fromLTRB(10, 6, 0, 6),
                      decoration: BoxDecoration(border: Border.all(color: scheme.outlineVariant), borderRadius: BorderRadius.circular(12)),
                      child: Row(
                        children: [
                          FileKindBox(a.mimeType, name: a.fileName),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(a.fileName, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: scheme.onSurface)),
                                Text(formatSize(a.sizeHint), style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Remove',
                            icon: AppIcon(Icons.close_rounded, color: scheme.onSurfaceVariant),
                            onPressed: inFlight
                                ? null
                                : () {
                                    setState(() => _attachments.remove(a));
                                    _touched();
                                  },
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          )
        else if (_attachments.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final a in _attachments)
                  InputChip(
                    avatar: AppIcon(_iconFor(a.mimeType), size: 18),
                    label: Text('${a.fileName} · ${formatSize(a.sizeHint)}'),
                    onDeleted: inFlight
                        ? null
                        : () {
                            setState(() => _attachments.remove(a));
                            _touched();
                          },
                  ),
              ],
            ),
          ),
        // Taken back off the schedule: it waits for Send or Send later.
        if (widget.request.laterAt != null)
          Padding(
            key: const ValueKey('compose-was-later'),
            padding: gmail ? const EdgeInsets.fromLTRB(16, 8, 16, 0) : const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              decoration: BoxDecoration(color: scheme.secondaryContainer, borderRadius: BorderRadius.circular(gmail ? 16 : AppShapes.md)),
              child: Row(
                children: [
                  AppIcon(Icons.schedule_send_rounded, color: scheme.onSecondaryContainer, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'This email was set to send ${laterWhen(widget.request.laterAt!)}. It is off the schedule while you change it: it goes only when you press Send or Send later.',
                      style: text.bodyMedium!.copyWith(color: scheme.onSecondaryContainer),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (_error != null)
          Padding(
            padding: gmail ? const EdgeInsets.fromLTRB(16, 8, 16, 8) : const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
              decoration: BoxDecoration(color: scheme.errorContainer, borderRadius: BorderRadius.circular(gmail ? 16 : AppShapes.md)),
              child: Row(
                children: [
                  AppIcon(Icons.error_outline_rounded, color: scheme.onErrorContainer, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(_error!, style: text.bodyMedium!.copyWith(color: scheme.onErrorContainer)),
                  ),
                  TextButton(onPressed: () => setState(() => _error = null), child: const Text('Dismiss')),
                ],
              ),
            ),
          ),
        // On the phone Send and the rest are in the top bar.
        if (!gmail || pcWide)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: inFlight
              ? Row(
                  children: [
                    Expanded(child: WavyLinearProgress(semanticsLabel: progress?.label ?? 'Sending')),
                    const SizedBox(width: 12),
                    Text(progress?.label ?? 'Sending…', style: text.labelLarge!.copyWith(color: scheme.primary)),
                  ],
                )
              : Row(
                  children: [
                    Tooltip(
                      message: 'Send (Ctrl+Enter)',
                      child: FilledButton.icon(key: const ValueKey('compose-send'), onPressed: _send, icon: const AppIcon(Icons.send_rounded, size: 18), label: const Text('Send')),
                    ),
                    const SizedBox(width: 4),
                    IconButton(key: const ValueKey('compose-send-later'), tooltip: 'Send later', onPressed: _sendLater, icon: const AppIcon(Icons.schedule_send_rounded, size: 20)),
                    const SizedBox(width: 4),
                    // The middle buttons give way first on a narrow screen
                    // (they slide sideways); Send and Discard always show.
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                    // On the PC the letter A comes after the paperclip and the picture.
                    if (!pcWide)
                    _barButton(
                      key: const ValueKey('compose-formatting'),
                      icon: Icons.text_format_rounded,
                      tooltip: _formatting ? 'Hide formatting' : 'Formatting',
                      selected: _formatting,
                      onPressed: () => setState(() => _formatting = !_formatting),
                    ),
                    _barButton(
                      key: const ValueKey('compose-attach'),
                      icon: Icons.attach_file_rounded,
                      tooltip: 'Attach files',
                      onPressed: () async {
                        final files = await openFiles();
                        if (files.isNotEmpty) _addFiles([for (final f in files) f.path]);
                      },
                    ),
                    _barButton(
                      key: const ValueKey('compose-image'),
                      icon: Icons.image_outlined,
                      tooltip: 'Insert picture',
                      onPressed: () async {
                        final files = await openFiles(
                          acceptedTypeGroups: const [
                            XTypeGroup(label: 'Images', extensions: ['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp']),
                          ],
                        );
                        for (final f in files) {
                          await _editor!.insertImage(f.path);
                        }
                      },
                    ),
                    if (pcWide)
                    _barButton(
                      key: const ValueKey('compose-formatting'),
                      icon: Icons.text_format_rounded,
                      tooltip: _formatting ? 'Hide formatting' : 'Formatting',
                      selected: _formatting,
                      onPressed: () => setState(() => _formatting = !_formatting),
                    ),
                    if (showQuoteToggle && !pcWide)
                      _barButton(
                        key: const ValueKey('compose-quote'),
                        icon: Icons.notes_rounded,
                        tooltip: _includeQuote ? 'Original message is included below your reply' : 'Original message is left out',
                        selected: _includeQuote,
                        onPressed: () {
                          setState(() => _includeQuote = !_includeQuote);
                          _touched();
                        },
                      ),
                          ],
                        ),
                      ),
                    ),
                    // The PC's three dots hold what does not fit along the row.
                    if (pcWide)
                      PopupMenuButton<String>(
                        key: const ValueKey('compose-more'),
                        tooltip: 'More',
                        icon: const AppIcon(Icons.more_vert_rounded),
                        onSelected: (v) {
                          if (v == 'quote') {
                            setState(() => _includeQuote = !_includeQuote);
                            _touched();
                          } else {
                            _discard();
                          }
                        },
                        itemBuilder: (_) => [
                          if (showQuoteToggle)
                            PopupMenuItem(
                              key: const ValueKey('compose-quote'),
                              value: 'quote',
                              child: Row(children: [const Expanded(child: MenuLine(Icons.notes_rounded, 'Include earlier mail')), if (_includeQuote) const AppIcon(Icons.check_rounded, size: 18)]),
                            ),
                          const PopupMenuItem(key: ValueKey('compose-discard-line'), value: 'discard', child: MenuLine(Icons.delete_outline_rounded, 'Discard draft')),
                        ],
                      ),
                    _barButton(key: const ValueKey('compose-discard'), icon: Icons.delete_outline_rounded, tooltip: 'Discard draft', onPressed: _discard),
                  ],
                ),
        ),
      ],
    );

    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close, const SingleActivator(LogicalKeyboardKey.enter, control: true): _send},
      child: FocusTraversalGroup(
        child: DropTarget(
          onDragEntered: (_) => setState(() => _dragging = true),
          onDragExited: (_) => setState(() => _dragging = false),
          onDragDone: (d) {
            setState(() => _dragging = false);
            _addFiles([for (final f in d.files) f.path]);
          },
          child: Stack(
            children: [
              body,
              if (_dragging)
                Positioned.fill(
                  child: IgnorePointer(
                    child: Container(
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer.withValues(alpha: 0.85),
                        borderRadius: BorderRadius.circular(AppShapes.lg),
                        border: Border.all(color: scheme.primary, width: 2),
                      ),
                      alignment: Alignment.center,
                      child: Text('Drop to attach', style: text.titleMedium!.copyWith(color: scheme.onPrimaryContainer)),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    }

    return phone ? LayoutBuilder(builder: layout) : layout(context, null);
  }

  /// The title line, the row with Send, and enough of the writing area to
  /// see a few lines of what is typed.
  static const double _roomKeptForWriting = 270;

  /// Everyone the message goes to, on one line. A tap opens the address lines again.
  Widget _foldedPeople(ColorScheme scheme, TextTheme text) {
    final all = [..._to, ..._cc, ..._bcc];
    return InkWell(
      key: const ValueKey('compose-people-folded'),
      onTap: () {
        setState(() => _peopleOpen = true);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _toFocus.requestFocus();
        });
      },
      child: Container(
        constraints: BoxConstraints(minHeight: PhoneLook.of(context) != null ? 56 : 0),
        padding: PhoneLook.of(context) != null ? const EdgeInsets.fromLTRB(16, 10, 4, 10) : const EdgeInsets.fromLTRB(4, 10, 0, 10),
        child: Row(
          children: [
            if (PhoneLook.of(context) != null) ...[Text('To', style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)), const SizedBox(width: 12)] else
            SizedBox(width: fieldLabelWidth, child: Text('To', style: fieldLabelStyle(context))),
            Expanded(
              child: Text(
                all.isEmpty ? 'No one yet' : [for (final a in all) a.name.trim().isEmpty ? a.address : a.name.trim()].join(', '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.bodyMedium,
              ),
            ),
            if (all.length > 1)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Text('${all.length}', key: const ValueKey('compose-people-count'), style: text.labelLarge!.copyWith(color: scheme.onSurfaceVariant)),
              ),
            SizedBox(width: 36, child: AppIcon(Icons.expand_more_rounded, color: scheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }

  Widget _fromRow(List<Identity> identities, ColorScheme scheme, TextTheme text) {
    final current = identities.where((i) => i.id == _identityId).firstOrNull ?? identities.firstOrNull;
    final account = current == null ? null : (ref.watch(accountsProvider).value ?? const <Account>[]).where((a) => a.id == current.accountId).firstOrNull;
    final blocked = current != null && account != null && needsSendingSetup(current, account);
    void pick(int? id) {
      final i = identities.where((x) => x.id == id).firstOrNull;
      if (i == null) return;
      if (i.id != _identityId) unawaited(_editor?.replaceSignature(signatureNodes(i)));
      setState(() {
        _identityId = i.id;
        _accountId = i.accountId;
      });
      _touched();
    }

    if (PhoneLook.of(context) != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 12, 0),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Row(
                children: [
                  Text('From', style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: identities.isEmpty
                        ? Text('No account', style: text.bodyMedium)
                        : DropdownButtonHideUnderline(
                            child: DropdownButton<int>(
                              key: const ValueKey('compose-from'),
                              isExpanded: true,
                              icon: AppIcon(Icons.expand_more_rounded, color: scheme.onSurfaceVariant),
                              value: current?.id ?? identities.first.id,
                              selectedItemBuilder: (_) => [
                                for (final i in identities) Align(alignment: Alignment.centerLeft, child: Text(i.email, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodyMedium)),
                              ],
                              items: [
                                for (final i in identities) DropdownMenuItem(value: i.id, child: Text(i.name.isEmpty ? i.email : '${i.name} <${i.email}>', overflow: TextOverflow.ellipsis, style: text.bodyMedium)),
                              ],
                              onChanged: pick,
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
          // Said before writing, not after a bounce.
          if (blocked)
            Container(
              key: const ValueKey('compose-from-blocked'),
              margin: const EdgeInsets.fromLTRB(16, 2, 16, 10),
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(16)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: "${current.email} can't send yet.", style: TextStyle(color: scheme.error, fontWeight: FontWeight.w500)),
                        const TextSpan(text: ' Add its password once and it will.'),
                      ],
                    ),
                    style: TextStyle(fontSize: 14, height: 1.4, color: scheme.onSurface),
                  ),
                  const SizedBox(height: 8),
                  FilledButton.tonal(key: const ValueKey('compose-from-setup'), onPressed: () => showSendingSetupDialog(context, current), child: const Text('Set up sending')),
                ],
              ),
            ),
          _line(scheme),
        ],
      );
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              SizedBox(
                width: fieldLabelWidth,
                child: Text('From', style: fieldLabelStyle(context)),
              ),
              Expanded(
                child: identities.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text('No account', style: text.bodyLarge),
                      )
                    : DropdownButtonHideUnderline(
                        child: DropdownButton<int>(
                          key: const ValueKey('compose-from'),
                          isDense: true,
                          isExpanded: true,
                          value: current?.id ?? identities.first.id,
                          items: [
                            for (final i in identities)
                              DropdownMenuItem(
                                value: i.id,
                                child: Text(i.name.isEmpty ? i.email : '${i.name} <${i.email}>', overflow: TextOverflow.ellipsis, style: text.bodyMedium),
                              ),
                          ],
                          onChanged: (id) {
                            final i = identities.where((x) => x.id == id).firstOrNull;
                            if (i == null) return;
                            if (i.id != _identityId) unawaited(_editor?.replaceSignature(signatureNodes(i)));
                            setState(() {
                              _identityId = i.id;
                              _accountId = i.accountId;
                            });
                            _touched();
                          },
                        ),
                      ),
              ),
            ],
          ),
        ),
        // Said before writing, not after a bounce.
        if (blocked)
          Padding(
            key: const ValueKey('compose-from-blocked'),
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Row(
              children: [
                AppIcon(Icons.error_outline_rounded, size: 18, color: scheme.error),
                const SizedBox(width: 8),
                Expanded(
                  child: Text("${current.email} can't send yet. Add its password once and it will.", style: text.bodySmall!.copyWith(color: scheme.error)),
                ),
                TextButton(key: const ValueKey('compose-from-setup'), onPressed: () => showSendingSetupDialog(context, current), child: const Text('Set up sending')),
              ],
            ),
          ),
        _line(scheme),
      ],
    );
  }

  Widget _barButton({required Key key, required IconData icon, required String tooltip, required VoidCallback onPressed, bool selected = false}) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      key: key,
      tooltip: tooltip,
      isSelected: selected,
      onPressed: onPressed,
      iconSize: 20,
      style: IconButton.styleFrom(foregroundColor: selected ? scheme.onSecondaryContainer : scheme.onSurfaceVariant, backgroundColor: selected ? scheme.secondaryContainer : null),
      icon: AppIcon(icon),
    );
  }

  Widget _fieldLink(String label, VoidCallback onPressed, ColorScheme scheme, TextTheme text, {Key? key}) => TextButton(
    key: key,
    onPressed: onPressed,
    style: TextButton.styleFrom(visualDensity: VisualDensity.compact, foregroundColor: scheme.onSurfaceVariant, textStyle: text.labelMedium),
    child: Text(label),
  );

  Widget _line(ColorScheme scheme) => Divider(height: 1, thickness: 1, color: scheme.outlineVariant.withValues(alpha: 0.6));

  static IconData _iconFor(String mime) {
    if (mime.startsWith('image/')) return Icons.image_outlined;
    if (mime == 'application/pdf') return Icons.picture_as_pdf_outlined;
    if (mime.contains('spreadsheet') || mime.contains('excel') || mime == 'text/csv') return Icons.table_chart_outlined;
    if (mime.contains('word') || mime.contains('document')) return Icons.description_outlined;
    if (mime.contains('zip') || mime.contains('compressed')) return Icons.folder_zip_outlined;
    return Icons.insert_drive_file_outlined;
  }
}

/// Labels down the left of the address fields: one width, one quiet style.
const double fieldLabelWidth = 64;
TextStyle fieldLabelStyle(BuildContext context) => Theme.of(context).textTheme.bodyMedium!.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);

String formatSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(bytes < 10 * 1024 ? 1 : 0)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}
