import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/compose_state.dart';
import '../../helper/helper_sync.dart';
import '../../mail/mail_transport.dart';
import '../../sync/send_later.dart';
import '../phone/phone_parts.dart';
import '../widgets/app_icon.dart';
import '../widgets/send_later_picker.dart';

/// Scheduled: every email set to go out later, soonest first, from any
/// device. Each can be opened to change it, given a new time, sent now or
/// cancelled. One that could not be sent shows in red with why.
class ScheduledPage extends ConsumerWidget {
  const ScheduledPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(scheduledEmailsProvider).value ?? const <ScheduledEmail>[];
    final joined = ref.watch(helperProvider).connected;
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      key: const ValueKey('scheduled-page'),
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        const PhoneBand('Scheduled · Emails set to send later. They go at their time even when this device is off.'),
        if (!joined)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: Text('Send later needs the live site, and this device is not joined to it.', style: TextStyle(color: scheme.onSurfaceVariant)),
          )
        else if (all.isEmpty)
          Padding(
            key: const ValueKey('scheduled-none'),
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
            child: Text('Nothing is set to send later. In the writing window, press the clock next to Send.', style: TextStyle(color: scheme.onSurfaceVariant)),
          ),
        for (final e in all) _ScheduledRow(e),
      ],
    );
  }
}

class _ScheduledRow extends ConsumerWidget {
  const _ScheduledRow(this.e);
  final ScheduledEmail e;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final later = ref.read(sendLaterProvider);
    final messenger = ScaffoldMessenger.maybeOf(context);
    void say(String s) => messenger?.showSnackBar(SnackBar(persist: false, content: Text(s), behavior: SnackBarBehavior.floating, duration: const Duration(seconds: 5)));
    Future<void> run(Future<void> Function() f) async {
      try {
        await f();
      } on MailTransportException catch (x) {
        say(x.message);
      } catch (x) {
        say('That did not work: $x');
      }
    }

    Future<void> open() => run(() async {
          final got = await later.takeBack(e.id);
          if (got == null) {
            say('That email is no longer waiting: it was sent, or taken back on another device.');
            return;
          }
          ref.read(composeProvider.notifier).open(ComposeRequest.fromSchedule(draftId: got.draft.id, laterAt: got.at));
        });

    Future<void> newTime() async {
      final at = await pickSendLaterTime(context, before: null, title: 'Send it when?');
      if (at == null) return;
      await run(() async {
        final ok = await later.changeTime(e.id, at);
        say(ok ? 'Now set to send ${laterWhen(at)}.' : 'That email is no longer waiting.');
      });
    }

    Future<void> now() => run(() async {
          say('Sending it now…');
          final why = await later.sendNow(e.id);
          say(why == null ? 'Sent to ${e.to}.' : 'It was not sent. $why');
        });

    Future<void> cancel() async {
      final sure = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Cancel this email?'),
          content: Text('“${e.subject.isEmpty ? '(no subject)' : e.subject}” to ${e.to} will not be sent, and it is not kept. To keep it, open it instead: it becomes a draft.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep it')),
            FilledButton(key: const ValueKey('scheduled-cancel-yes'), onPressed: () => Navigator.pop(ctx, true), child: const Text('Cancel email')),
          ],
        ),
      );
      if (sure != true) return;
      await run(() async {
        await later.cancel(e.id);
        say('Cancelled. It will not be sent.');
      });
    }

    final when = e.failed ? 'Not sent' : laterWhen(e.at);
    return InkWell(
      key: ValueKey('scheduled-${e.id}'),
      onTap: open,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 4, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2, right: 14),
              child: AppIcon(e.failed ? Icons.error_outline_rounded : Icons.schedule_send_rounded, size: 22, color: e.failed ? scheme.error : scheme.primary),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(e.to.isEmpty ? '(no one)' : e.to, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600))),
                      const SizedBox(width: 8),
                      Text(when, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: e.failed ? scheme.error : scheme.primary)),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [if (e.subject.isNotEmpty) e.subject else '(no subject)', if (e.snippet.isNotEmpty) e.snippet].join(' – '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                  ),
                  if (e.files > 0) Text(e.files == 1 ? '1 file' : '${e.files} files', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                  if (e.failed && e.error.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(e.error, style: TextStyle(fontSize: 13, color: scheme.error))),
                  if (e.failed) Text('It was set for ${laterWhen(e.at)}.', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                ],
              ),
            ),
            PopupMenuButton<String>(
              key: ValueKey('scheduled-more-${e.id}'),
              tooltip: 'More',
              icon: const AppIcon(Icons.more_vert_rounded),
              onSelected: (v) => unawaited(switch (v) {
                'open' => open(),
                'time' => newTime(),
                'now' => now(),
                _ => cancel(),
              }),
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'open', child: MenuLine(Icons.edit_outlined, 'Open to change it')),
                PopupMenuItem(value: 'time', child: MenuLine(Icons.schedule_rounded, e.failed ? 'Try again at a new time' : 'Change time')),
                const PopupMenuItem(value: 'now', child: MenuLine(Icons.send_rounded, 'Send now')),
                const PopupMenuItem(value: 'cancel', child: MenuLine(Icons.cancel_outlined, 'Cancel email')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
