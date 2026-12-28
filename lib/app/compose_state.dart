import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What the user asked to compose. `new` opens the right-pane composer;
/// replies and forwards open the inline composer at the bottom of the
/// conversation (spec 4.4, 5.3).
class ComposeRequest {
  ComposeRequest.newMessage({this.to = const [], this.subject = '', this.body = '', this.attachments = const []})
      : kind = 'new',
        messageId = null,
        rowKey = null,
        draftId = null,
        laterAt = null,
        _nonce = _counter++;

  /// An email taken back off the schedule to be changed: its draft, and the
  /// time it was set for.
  ComposeRequest.fromSchedule({required int this.draftId, required DateTime this.laterAt})
      : kind = 'new',
        messageId = null,
        rowKey = null,
        to = const [],
        subject = '',
        body = '',
        attachments = const [],
        _nonce = _counter++;

  /// With [body], the reply box opens with those words already in it, for
  /// the user to look over (an email the assistant wrote for them).
  ComposeRequest.reply(this.messageId, {required this.rowKey, bool all = false, this.body = ''})
      : kind = all ? 'replyAll' : 'reply',
        to = const [],
        subject = '',
        attachments = const [],
        draftId = null,
        laterAt = null,
        _nonce = _counter++;

  ComposeRequest.forward(this.messageId, {required this.rowKey})
      : kind = 'forward',
        to = const [],
        subject = '',
        body = '',
        attachments = const [],
        draftId = null,
        laterAt = null,
        _nonce = _counter++;

  /// `new`, `reply`, `replyAll`, `forward`.
  final String kind;

  /// The message replied to / forwarded (local id).
  final int? messageId;

  /// The People-list row the request came from.
  final String? rowKey;

  /// Prefill for new messages (mailto: handling in M10 uses these). [body]
  /// also fills a reply.
  final List<String> to;
  final String subject;
  final String body;

  /// Files to go with a new message, by where they are on this device
  /// (something shared to Précis from another app on a phone).
  final List<String> attachments;

  /// The draft to open, when one was named (an email taken back off the
  /// schedule); otherwise the newest new-message draft is picked up.
  final int? draftId;

  /// When the email in [draftId] was set to go out, before it was taken back.
  final DateTime? laterAt;

  /// A new message that comes with something already in it (a clicked
  /// email link, something shared). It starts on its own: an unsent draft
  /// from earlier is not put in its place.
  bool get isPrefilled => to.isNotEmpty || subject.isNotEmpty || body.isNotEmpty || attachments.isNotEmpty;

  bool get isNew => kind == 'new';
  bool get isForward => kind == 'forward';
  bool get isReplyAll => kind == 'replyAll';

  /// Distinguishes requests so re-requesting the same reply re-focuses the
  /// composer instead of being ignored by equality.
  final int _nonce;
  static int _counter = 0;

  @override
  bool operator ==(Object other) => other is ComposeRequest && other._nonce == _nonce;
  @override
  int get hashCode => _nonce;
}

/// `--compose` / `--reply` startup flags (screenshot verification): open
/// the new-message pane, or the inline reply on the auto-opened first row.
final autoComposeProvider = Provider<bool>((ref) => false);

/// A prefilled new-message request from a `mailto:` launch argument.
final autoComposeRequestProvider = Provider<ComposeRequest?>((ref) => null);
final autoReplyProvider = Provider<bool>((ref) => false);

/// `--files` (with `--open-first`): open the Files panel on the first row.
final autoFilesProvider = Provider<bool>((ref) => false);

/// The new-message composer occupying the right pane, or null.
final composeProvider = NotifierProvider<ComposeNotifier, ComposeRequest?>(ComposeNotifier.new);

class ComposeNotifier extends Notifier<ComposeRequest?> {
  @override
  ComposeRequest? build() => null;
  void open([ComposeRequest? r]) => state = r ?? ComposeRequest.newMessage();
  void close() => state = null;
}

/// The inline reply/forward composer request for the open conversation,
/// or null when the reply bar is collapsed.
final replyRequestProvider = NotifierProvider<ReplyRequestNotifier, ComposeRequest?>(ReplyRequestNotifier.new);

class ReplyRequestNotifier extends Notifier<ComposeRequest?> {
  @override
  ComposeRequest? build() => null;
  void open(ComposeRequest r) => state = r;
  void close() => state = null;

  /// Closes the reply box only if it is still [r]'s (the view that showed
  /// it is going away, and nothing else has asked for one since).
  void closeIfStill(ComposeRequest r) {
    // The app itself may be closing by the time this is asked.
    if (ref.mounted && identical(state, r)) state = null;
  }
}
