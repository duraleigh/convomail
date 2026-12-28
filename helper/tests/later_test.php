<?php
declare(strict_types=1);

namespace Precis\Tests;

use Precis\Clock as Timer;
use Precis\Devices;
use Precis\Later;
use Precis\Push;
use Precis\Reader;
use Precis\Sending;
use Precis\Smtp;
use Precis\SmtpError;
use Precis\SmtpLine;

/**
 * Send later: an email kept sealed until its time, then sent from the
 * address picked, through its own mail server or through Gmail.
 */

/** A mail server that answers as told and writes down what it was sent. */
final class ScriptedLine implements SmtpLine
{
    /** @var list<string> */
    public array $sent = [];
    public bool $locked = false;
    public bool $closed = false;

    /** @param list<string> $answers */
    public function __construct(private array $answers)
    {
    }

    public function write(string $text): void
    {
        $this->sent[] = $text;
    }

    public function read(): ?string
    {
        return array_shift($this->answers);
    }

    public function lock(): void
    {
        $this->locked = true;
    }

    public function close(): void
    {
        $this->closed = true;
    }
}

$raw = static fn (string $subject = 'Dinner plans', string $extra = ''): string => "From: Clay <clay@own.example>\r\nTo: Marta Quill <marta@friend.example>\r\nBcc: sam@friend.example\r\nSubject: $subject\r\nDate: Mon, 28 Dec 2026 10:00:00 +0000\r\nMessage-ID: <later-1@own.example>\r\n{$extra}MIME-Version: 1.0\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nSee you at eight.\r\n.hidden line\r\n";

/** A helper with an own-server address and a Gmail one, and a stand-in mail server. Returns [world, later, server calls]. */
$world = static function (array $smtpErrors = []): array {
    $w = new World();
    (new Sending($w->store))->put([
        ['email' => 'clay@own.example', 'name' => 'Clay', 'host' => 'smtp.own.example', 'port' => 465, 'security' => 'ssl', 'password' => 'pw-own'],
        ['email' => 'me@example.com', 'name' => 'Clay'],
    ]);
    $calls = new \ArrayObject();
    $later = new Later($w->store, $w->google, new Sending($w->store), null, static function (array $server, string $from, array $rcpts, string $raw) use ($calls, $smtpErrors): void {
        $calls[] = ['server' => $server, 'from' => $from, 'rcpts' => $rcpts, 'raw' => $raw];
        $e = $smtpErrors[count($calls) - 1] ?? null;
        if ($e !== null) {
            throw $e;
        }
    });
    return [$w, $later, $calls];
};

$put = static fn (Later $later, World $w, int $in, string $from = 'clay@own.example', ?string $raw = null, ?string $id = null): string => $later->put(7, [
    'id' => $id,
    'at' => $w->clock->now + $in,
    'raw' => base64_encode($raw ?? "From: x\r\nSubject: Dinner plans\r\n\r\nHi"),
    'from' => $from,
    'rcpts' => ['marta@friend.example', 'sam@friend.example'],
    'draft' => ['subject' => 'Dinner plans', 'bodyHtml' => '<p>See you at eight.</p>'],
    'view' => ['to' => 'Marta Quill', 'subject' => 'Dinner plans', 'snippet' => 'See you at eight.', 'n' => 0],
])['id'];

return [
    'an email set for later waits sealed, then goes through its own mail server with a copy in Sent' => function () use ($world, $put, $raw): void {
        [$w, $later, $calls] = $world();
        $id = $put($later, $w, 3600, 'clay@own.example', $raw());
        $item = $w->store->item('later', $id);
        same(['Marta Quill', 'Dinner plans', 'waiting', $w->clock->now + 3600], [$item['to'], $item['subject'], $item['state'], $item['at']]);
        $kept = (string) $w->store->db->val('SELECT body FROM {later} WHERE id = ?', [$id]);
        check(!str_contains($kept, 'See you at eight') && !str_contains($kept, base64_encode('From: Clay')), 'kept sealed');

        same(0, $later->work(), 'not before its time');
        same(0, count($calls));
        $w->later(3600);
        same(1, $later->work());
        same(1, count($calls));
        same(['smtp.own.example', 465, 'ssl', 'clay@own.example', 'pw-own'], [$calls[0]['server']['host'], $calls[0]['server']['port'], $calls[0]['server']['security'], $calls[0]['server']['username'], $calls[0]['server']['password']]);
        same(['marta@friend.example', 'sam@friend.example'], $calls[0]['rcpts']);
        check(str_contains($calls[0]['raw'], 'Date: ' . gmdate('D, d M Y H:i:s', $w->clock->now) . ' +0000'), 'dated when it goes');
        check(!str_contains($calls[0]['raw'], '28 Dec 2026 10:00:00'), 'the old date is gone');
        // A copy in Sent, through Gmail.
        same(1, count($w->fake->uploads));
        same('messages', $w->fake->uploads[0]['path']);
        same(['SENT'], $w->fake->uploads[0]['meta']['labelIds']);
        check(!str_contains($calls[0]['raw'], 'Bcc:') && !str_contains($calls[0]['raw'], 'sam@friend.example'), 'no one sees who was copied without a word');
        check(str_contains($w->fake->uploads[0]['raw'], "Bcc: sam@friend.example\r\n"), 'the copy in Sent keeps it');
        same(str_replace("Bcc: sam@friend.example\r\n", '', $w->fake->uploads[0]['raw']), $calls[0]['raw']);
        // Gone from the helper, and from every device.
        same(null, $w->store->db->val('SELECT id FROM {later} WHERE id = ?', [$id]));
        same(null, $w->store->item('later', $id));
        same(0, $later->work());
        same(1, count($calls), 'sent once');
    },

    'an address with no mail server of its own goes through Gmail, in its conversation' => function () use ($world, $put, $raw): void {
        [$w, $later, $calls] = $world();
        $mid = $w->arrive(['From' => 'Marta Quill <marta@friend.example>', 'To' => 'me@example.com', 'Subject' => 'Dinner?']);
        $thread = (string) $w->store->db->val('SELECT thread_id FROM {emails} WHERE message_id = ?', [$mid]);
        check($thread !== '', 'the helper holds the conversation');
        $put($later, $w, 60, 'me@example.com', $raw('Re: Dinner?', "In-Reply-To: $mid\r\nReferences: $mid\r\n"));
        $w->later(60);
        same(1, $later->work());
        same(0, count($calls), 'no mail server');
        same(1, count($w->fake->uploads));
        same('messages/send', $w->fake->uploads[0]['path']);
        same($thread, $w->fake->uploads[0]['meta']['threadId'] ?? null);
        check(str_contains($w->fake->uploads[0]['raw'], "Bcc: sam@friend.example\r\n"), 'Gmail reads Bcc from the email and takes it off');
    },

    'a new time, a change, a cancel and send now' => function () use ($world, $put): void {
        [$w, $later, $calls] = $world();
        $id = $put($later, $w, 3600);
        check($later->time($id, $w->clock->now + 7200));
        same($w->clock->now + 7200, $w->store->item('later', $id)['at']);
        $w->later(3600);
        same(0, $later->work(), 'the new time holds');
        // Changed on another device: the same id, a new email.
        same($id, $put($later, $w, 60, 'clay@own.example', "From: x\r\nSubject: Dinner at nine\r\n\r\nNine", $id));
        same(1, (int) $w->store->db->val('SELECT COUNT(*) FROM {later}'));
        same('Dinner plans', $later->get($id)['draft']['subject']);
        same("From: x\r\nSubject: Dinner at nine\r\n\r\nNine", base64_decode($later->get($id)['raw']));
        // Taken back: what a device needs for its drafts, and gone here.
        $back = $later->cancel($id);
        same('<p>See you at eight.</p>', $back['draft']['bodyHtml']);
        same(null, $w->store->item('later', $id));
        same(null, $later->get($id));
        same(null, $later->cancel($id));
        // Send now, whatever its time.
        $id2 = $put($later, $w, 86400);
        same(null, $later->now($id2));
        same(1, count($calls));
        same(null, $w->store->item('later', $id2));
        same('That email is no longer waiting: it may have gone already.', $later->now($id2));
    },

    'a mail server that says no is tried twice more, then the email is kept as not sent and phones are told' => function () use ($put): void {
        $w = new World();
        (new Sending($w->store))->put([['email' => 'clay@own.example', 'host' => 'smtp.own.example', 'port' => 465, 'security' => 'ssl', 'password' => 'pw']]);
        $push = new Push($w->store, $w->fake);
        $cnf = __DIR__ . DIRECTORY_SEPARATOR . 'openssl.cnf';
        $key = openssl_pkey_new(['private_key_bits' => 2048, 'private_key_type' => OPENSSL_KEYTYPE_RSA, 'config' => $cnf]);
        openssl_pkey_export($key, $pem, null, ['config' => $cnf]);
        same(null, $push->setKey((string) json_encode(['type' => 'service_account', 'project_id' => 'precis-alerts', 'private_key_id' => 'abc', 'private_key' => $pem, 'client_email' => 'firebase-adminsdk@precis-alerts.iam.gserviceaccount.com', 'client_id' => '1'])));
        $d = new Devices($w->store);
        $phone = $d->join($d->newCode(), 'Phone', 'android')['id'];
        $d->setPush($phone, 'phone-1', null);
        $tries = new \ArrayObject();
        $later = new Later($w->store, $w->google, new Sending($w->store), $push, static function () use ($tries): void {
            $tries[] = 1;
            throw new SmtpError('The mail server could not be reached.');
        });
        $id = $put($later, $w, 0);
        same(0, $later->work());
        same(['waiting', 1], [$w->store->db->val('SELECT state FROM {later}'), (int) $w->store->db->val('SELECT tries FROM {later}')]);
        same(0, $later->work(), 'not again at once');
        $w->later(120);
        $later->work();
        same(2, count($tries));
        $w->later(300);
        $later->work();
        same(3, count($tries));
        same('failed', $w->store->db->val('SELECT state FROM {later}'));
        $item = $w->store->item('later', $id);
        same(['failed', 'The mail server could not be reached.'], [$item['state'], $item['error']]);
        same(1, count($w->fake->pushed), 'the phone is told once');
        same(['phone-1', 'test', 'Couldn’t send your email', 'scheduled'], [$w->fake->pushed[0]['token'], $w->fake->pushed[0]['data']['t'], $w->fake->pushed[0]['data']['who'], $w->fake->pushed[0]['data']['page']]);
        check(str_contains($w->fake->pushed[0]['data']['ask'], '“Dinner plans” to Marta Quill was not sent.'));
        $w->later(3600);
        same(0, $later->work(), 'a failed one waits for the owner');
        same(3, count($tries));
        // A new time tries it again.
        check($later->time($id, $w->clock->now));
        $later->work();
        same(4, count($tries));
    },

    'a refused password stops at once; one caught halfway is never sent again by itself' => function () use ($world, $put): void {
        [$w, $later, $calls] = $world([new SmtpError('The mail server refused the password (535).', true)]);
        $id = $put($later, $w, 0);
        $later->work();
        same(1, count($calls));
        same('failed', $w->store->item('later', $id)['state']);

        $id2 = $put($later, $w, 0, 'me@example.com');
        // The timer stopped while it was going.
        $w->store->db->run("UPDATE {later} SET state = 'sending', after_at = ? WHERE id = ?", [$w->clock->now, $id2]);
        same(0, $later->work());
        $w->later(1000);
        same(0, $later->work());
        same(0, count($w->fake->uploads), 'not sent twice');
        check(str_contains($w->store->item('later', $id2)['error'], 'may or may not have gone'));
        // Gmail refusing (a 400) also stops at once.
        $w->fake->refuseSend = 400;
        $id3 = $put($later, $w, 0, 'me@example.com');
        $later->work();
        same('failed', $w->store->item('later', $id3)['state']);
    },

    'the timer sends what is due first' => function () use ($world, $put): void {
        [$w, $later, $calls] = $world();
        $put($later, $w, 0);
        $out = (new Timer($w->store, $w->reader, null, null, null, null, $later))->run(48);
        same(1, $out['later']);
        same(1, count($calls));
    },

    'what a device may not hand over' => function () use ($world): void {
        [$w, $later] = $world();
        $bad = ['at' => $w->clock->now, 'raw' => base64_encode('x'), 'from' => 'clay@own.example', 'rcpts' => ['a@b.example']];
        foreach ([
            ['raw' => ''] + $bad,
            ['at' => 0] + $bad,
            ['rcpts' => []] + $bad,
            ['from' => 'nobody'] + $bad,
            ['id' => '../x'] + $bad,
            ['raw' => base64_encode(str_repeat('x', Later::MAX_BYTES + 1))] + $bad,
        ] as $j) {
            try {
                $later->put(1, $j);
                check(false, 'should have been refused');
            } catch (\InvalidArgumentException) {
            }
        }
        // A device cannot put a "later" item of its own.
        try {
            $w->sync->push(1, [['kind' => 'later', 'k' => 'abcdefgh', 'data' => ['at' => 1]]]);
            check(false, 'should have been refused');
        } catch (\InvalidArgumentException) {
        }
        same(null, $w->store->item('later', 'abcdefgh'));
    },

    'the mail server conversation: locked, password, each person, the email with its dots doubled' => function (): void {
        $line = new ScriptedLine(['220 hi', '250-own.example', '250 AUTH PLAIN', '220 go ahead', '250-own.example', '250 AUTH PLAIN', '235 ok', '250 ok', '250 ok', '251 forwarded', '354 go', '250 queued', '221 bye']);
        $opened = [];
        (new Smtp(static function (string $host, int $port, string $security) use ($line, &$opened): SmtpLine {
            $opened = [$host, $port, $security];
            return $line;
        }))->send(['host' => 'smtp.mail.example', 'port' => 587, 'security' => 'starttls', 'username' => 'clay@own.example', 'password' => 'pw'], 'clay@own.example', ['a@b.example', 'c@d.example'], "Subject: x\n\nline\n.dot\n");
        same(['smtp.mail.example', 587, 'starttls'], $opened);
        check($line->locked && $line->closed);
        same("STARTTLS\r\n", $line->sent[1]);
        same('AUTH PLAIN ' . base64_encode("\0clay@own.example\0pw") . "\r\n", $line->sent[3]);
        same(["MAIL FROM:<clay@own.example>\r\n", "RCPT TO:<a@b.example>\r\n", "RCPT TO:<c@d.example>\r\n", "DATA\r\n"], array_slice($line->sent, 4, 4));
        same("Subject: x\r\n\r\nline\r\n..dot\r\n.\r\n", $line->sent[8]);

        $refused = new ScriptedLine(['220 hi', '250 ok', '535 no']);
        try {
            (new Smtp(static fn (): SmtpLine => $refused))->send(['host' => 'h', 'port' => 465, 'security' => 'ssl', 'username' => 'u', 'password' => 'p'], 'u@x.example', ['a@b.example'], 'x');
            check(false, 'should have been refused');
        } catch (SmtpError $e) {
            check($e->final);
            check($refused->closed);
        }
    },

    'the date line is set to when it goes' => function (): void {
        same("Date: Tue, 29 Dec 2026 13:00:00 +0000\r\nSubject: x\r\n\r\nDate: in the body", Later::dated("Date: Mon, 28 Dec 2026\r\n 10:00:00 +0000\r\nSubject: x\r\n\r\nDate: in the body", gmmktime(13, 0, 0, 12, 29, 2026)));
        same("Date: Tue, 29 Dec 2026 13:00:00 +0000\nSubject: x\n\nbody", Later::dated("Subject: x\n\nbody", gmmktime(13, 0, 0, 12, 29, 2026)));
    },
];
