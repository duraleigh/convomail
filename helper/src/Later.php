<?php
declare(strict_types=1);

namespace Precis;

/**
 * Emails the owner set to go out later. A device hands over the finished
 * email (exactly as it would have sent it), who it goes to, and what it
 * needs to open it again for changes; it is kept sealed here until its
 * time, then sent from the address the owner picked:
 *
 *  - an address with a mail server of its own (and its password kept for
 *    the devices) through that server, with a copy filed in Sent;
 *  - any other address through Gmail, which files its own copy.
 *
 * Every device sees what is waiting (who to, the subject, when), from the
 * 'later' items: never the email itself, which a device asks for only to
 * open it again. An email that cannot be sent is tried again twice, a few
 * minutes apart, then kept and shown as not sent, and the owner's phones
 * are told. One caught halfway (the timer stopped in the middle) is never
 * sent again by itself: it may have gone.
 */
final class Later
{
    /** The largest email kept to send: Gmail's own limit, with room to spare. */
    public const MAX_BYTES = 20_000_000;

    /** What a device keeps to open it again, without the files (those are in the email). */
    private const MAX_DRAFT = 2_000_000;

    public const TRIES = 3;

    /** How long one may stay "being sent" before it counts as caught halfway. */
    private const STUCK = 900;

    /** Seconds to wait before the second and third try. */
    private const AGAIN = [120, 300];

    /** @var \Closure(array, string, list<string>, string): void */
    private \Closure $smtp;

    /** @param null|\Closure(array, string, list<string>, string): void $smtp server, from, to, email */
    public function __construct(
        private readonly Store $store,
        private readonly Google $google,
        private readonly Sending $sending,
        private readonly ?Push $push = null,
        ?\Closure $smtp = null,
    ) {
        $this->smtp = $smtp ?? static function (array $server, string $from, array $rcpts, string $raw): void {
            (new Smtp())->send($server, $from, $rcpts, $raw);
        };
    }

    /**
     * Keeps an email to send at its time, or puts a changed one (same id)
     * in place of the one kept. Returns its id.
     *
     * @param array<string, mixed> $j
     * @return array{id: string, at: int}
     */
    public function put(int $device, array $j): array
    {
        $id = (string) ($j['id'] ?? '');
        if ($id === '') {
            $id = bin2hex(random_bytes(12));
        } elseif (preg_match('~^[A-Za-z0-9-]{8,64}$~', $id) !== 1) {
            throw new \InvalidArgumentException('That is not an email set for later.');
        }
        $at = (int) ($j['at'] ?? 0);
        if ($at <= 0) {
            throw new \InvalidArgumentException('When to send it is missing.');
        }
        $raw = base64_decode((string) ($j['raw'] ?? ''), true);
        if ($raw === false || $raw === '') {
            throw new \InvalidArgumentException('The email itself is missing.');
        }
        if (strlen($raw) > self::MAX_BYTES) {
            throw new \InvalidArgumentException('That email is too large to keep for later (20 MB at most, files included).');
        }
        $from = strtolower(trim((string) ($j['from'] ?? '')));
        if (!str_contains($from, '@') || strlen($from) > 320) {
            throw new \InvalidArgumentException('Who it is from is missing.');
        }
        $rcpts = [];
        foreach (is_array($j['rcpts'] ?? null) ? $j['rcpts'] : [] as $r) {
            $r = trim((string) $r);
            if (str_contains($r, '@') && strlen($r) <= 320) {
                $rcpts[] = $r;
            }
        }
        if ($rcpts === [] || count($rcpts) > 200) {
            throw new \InvalidArgumentException('Who it goes to is missing.');
        }
        $draft = is_array($j['draft'] ?? null) ? $j['draft'] : [];
        if (strlen(Store::json($draft)) > self::MAX_DRAFT) {
            throw new \InvalidArgumentException('That email is too large to keep for later.');
        }
        $view = is_array($j['view'] ?? null) ? $j['view'] : [];
        $account = $this->store->db->val('SELECT id FROM {accounts} ORDER BY id LIMIT 1');
        if ($account === null) {
            throw new \InvalidArgumentException('The live site has no mailbox to send from.');
        }
        $db = $this->store->db;
        $old = $db->one('SELECT state FROM {later} WHERE id = ?', [$id]);
        if ($old !== null && $old['state'] === 'sending') {
            throw new \InvalidArgumentException('That email is being sent right now.');
        }
        $body = $this->store->crypto->seal(Store::json(['raw' => base64_encode($raw), 'from' => $from, 'rcpts' => $rcpts, 'draft' => $draft]));
        $db->upsert('later', ['id' => $id], [
            'account_id' => (int) $account,
            'at' => $at,
            'state' => 'waiting',
            'tries' => 0,
            'after_at' => 0,
            'error' => null,
            'body' => $body,
            'made' => $this->store->now(),
            'device' => $device,
        ]);
        $this->store->put('later', $id, [
            'at' => $at,
            'from' => $from,
            'to' => mb_substr((string) ($view['to'] ?? ''), 0, 300),
            'subject' => mb_substr((string) ($view['subject'] ?? ''), 0, 300),
            'snippet' => mb_substr((string) ($view['snippet'] ?? ''), 0, 200),
            'n' => max(0, (int) ($view['n'] ?? 0)),
            'state' => 'waiting',
        ]);
        return ['id' => $id, 'at' => $at];
    }

    /** A new time for one that has not gone; one that could not be sent is tried again then. */
    public function time(string $id, int $at): bool
    {
        if ($at <= 0) {
            throw new \InvalidArgumentException('When to send it is missing.');
        }
        $n = $this->store->db->run("UPDATE {later} SET at = ?, state = 'waiting', tries = 0, after_at = 0, error = NULL WHERE id = ? AND state <> 'sending'", [$at, $id])->rowCount();
        if ($n === 0) {
            return false;
        }
        $this->viewChange($id, ['at' => $at, 'state' => 'waiting', 'error' => null]);
        return true;
    }

    /**
     * Takes one back before it goes: it is no longer kept here. Returns what
     * a device needs to put it among its drafts, or null when it is not here.
     *
     * @return array{draft: array, raw: string, at: int}|null
     */
    public function cancel(string $id): ?array
    {
        $got = $this->get($id);
        if ($got === null) {
            return null;
        }
        $n = $this->store->db->run("DELETE FROM {later} WHERE id = ? AND state <> 'sending'", [$id])->rowCount();
        if ($n === 0) {
            throw new \InvalidArgumentException('That email is being sent right now.');
        }
        $this->store->remove('later', $id);
        return $got;
    }

    /**
     * What a device needs to open one again: what it kept, and the email
     * itself (its files are taken from it).
     *
     * @return array{draft: array, raw: string, at: int}|null
     */
    public function get(string $id): ?array
    {
        $row = $this->store->db->one('SELECT at, body FROM {later} WHERE id = ?', [$id]);
        if ($row === null) {
            return null;
        }
        $b = Store::decode($this->store->crypto->open((string) $row['body']));
        return ['draft' => is_array($b['draft'] ?? null) ? $b['draft'] : [], 'raw' => (string) ($b['raw'] ?? ''), 'at' => (int) $row['at']];
    }

    /**
     * Sends one now, whatever its time. Returns null when it went, or why
     * it did not.
     */
    public function now(string $id): ?string
    {
        $row = $this->store->db->one('SELECT * FROM {later} WHERE id = ?', [$id]);
        if ($row === null) {
            return 'That email is no longer waiting: it may have gone already.';
        }
        if ($row['state'] === 'sending') {
            return 'That email is being sent right now.';
        }
        $this->store->db->run("UPDATE {later} SET at = ?, tries = 0, after_at = 0, state = 'waiting' WHERE id = ?", [$this->store->now(), $id]);
        $row = $this->store->db->one('SELECT * FROM {later} WHERE id = ?', [$id]);
        return $row === null ? null : $this->sendOne($row, true);
    }

    /**
     * Sends what has come due, with the time given. Returns how many went.
     */
    public function work(float $seconds = 20.0): int
    {
        $started = microtime(true);
        $db = $this->store->db;
        $now = $this->store->now();
        // Caught halfway: it may have gone. Never sent twice by itself.
        foreach ($db->all("SELECT id FROM {later} WHERE state = 'sending' AND after_at < ?", [$now - self::STUCK]) as $r) {
            $this->failed((string) $r['id'], 'Précis was stopped while sending it, so it may or may not have gone. Look in Sent before sending it again.');
        }
        $sent = 0;
        foreach ($db->all("SELECT * FROM {later} WHERE state = 'waiting' AND at <= ? AND after_at <= ? ORDER BY at LIMIT 20", [$now, $now]) as $row) {
            if (microtime(true) - $started > $seconds) {
                break;
            }
            $sent += (int) ($this->sendOne($row, false) === null);
        }
        return $sent;
    }

    /** How many are waiting, and how many could not be sent: for the status page. */
    public function counts(): array
    {
        $out = ['waiting' => 0, 'failed' => 0];
        foreach ($this->store->db->all('SELECT state, COUNT(*) AS n FROM {later} GROUP BY state') as $r) {
            $out[(string) $r['state'] === 'failed' ? 'failed' : 'waiting'] += (int) $r['n'];
        }
        return $out;
    }

    /** Sends one. Returns null when it went, or why it did not. */
    private function sendOne(array $row, bool $byHand): ?string
    {
        $db = $this->store->db;
        $id = (string) $row['id'];
        // Taken first, so two ticks never send it twice. While it is being
        // sent, after_at holds when that started.
        $took = $db->run("UPDATE {later} SET state = 'sending', after_at = ? WHERE id = ? AND state = 'waiting'", [$this->store->now(), $id])->rowCount();
        if ($took === 0) {
            return 'That email is being sent right now.';
        }
        try {
            $b = Store::decode($this->store->crypto->open((string) $row['body']));
            $raw = self::dated(base64_decode((string) ($b['raw'] ?? ''), true) ?: '', $this->store->now());
            $from = (string) ($b['from'] ?? '');
            $rcpts = array_values(array_map('strval', is_array($b['rcpts'] ?? null) ? $b['rcpts'] : []));
            if ($raw === '' || $rcpts === []) {
                throw new SmtpError('The email kept for later is damaged and cannot be sent.', true);
            }
            $account = (int) $row['account_id'];
            $thread = $this->threadOf($account, $raw);
            $own = null;
            foreach ($this->sending->all() as $a) {
                if (strtolower((string) $a['email']) === strtolower($from) && ($a['host'] ?? '') !== '' && ($a['password'] ?? '') !== '') {
                    $own = $a;
                    break;
                }
            }
            if ($own !== null) {
                ($this->smtp)([
                    'host' => (string) $own['host'],
                    'port' => (int) ($own['port'] ?? 465),
                    'security' => (string) ($own['security'] ?? 'ssl'),
                    'username' => (string) (($own['username'] ?? '') !== '' ? $own['username'] : $from),
                    'password' => (string) $own['password'],
                ], $from, $rcpts, self::withoutBcc($raw));
            } else {
                $this->google->sendRaw($account, $raw, $thread);
            }
        } catch (\Throwable $e) {
            return $this->tryAgain($id, (int) $row['tries'] + 1, self::why($e), $byHand, $byHand || ($e instanceof SmtpError && $e->final) || ($e instanceof GoogleError && ($e->needsSignIn || ($e->status >= 400 && $e->status < 500 && $e->status !== 429))));
        }
        // It has gone.
        $db->run('DELETE FROM {later} WHERE id = ?', [$id]);
        $this->store->remove('later', $id);
        $this->store->log('info', 'An email set for later was sent.');
        if ($own !== null) {
            // A copy in Sent, in its conversation, as the owner's devices file one.
            try {
                $this->google->insertSent($account, $raw, $thread);
            } catch (\Throwable $e) {
                $this->store->log('warn', 'An email set for later was sent, but its copy could not be put in Sent: ' . self::why($e));
            }
        }
        return null;
    }

    private function tryAgain(string $id, int $tries, string $why, bool $byHand, bool $stop): string
    {
        if ($stop || $tries >= self::TRIES) {
            // Sent by hand: the owner is looking, and is told there.
            $this->failed($id, $why, !$byHand);
            return $why;
        }
        $this->store->db->run("UPDATE {later} SET state = 'waiting', tries = ?, after_at = ?, error = ? WHERE id = ?", [$tries, $this->store->now() + self::AGAIN[$tries - 1], $why, $id]);
        $this->store->log('warn', 'An email set for later could not be sent yet; it will be tried again: ' . $why);
        return $why;
    }

    /** Kept, shown as not sent, and (unless [$tell] is false) the owner's phones are told. */
    private function failed(string $id, string $why, bool $tell = true): void
    {
        $this->store->db->run("UPDATE {later} SET state = 'failed', after_at = 0, error = ? WHERE id = ?", [$why, $id]);
        $view = $this->viewChange($id, ['state' => 'failed', 'error' => $why]);
        $this->store->log('warn', 'An email set for later could not be sent: ' . $why);
        if (!$tell || $this->push === null || !$this->push->hasKey()) {
            return;
        }
        $to = trim((string) ($view['to'] ?? ''));
        $subject = trim((string) ($view['subject'] ?? ''));
        $text = ($subject === '' ? 'Your email' : '“' . $subject . '”') . ($to === '' ? '' : ' to ' . $to) . ' was not sent. ' . $why . ' It is in Scheduled.';
        foreach ($this->store->db->all("SELECT push_token FROM {devices} WHERE revoked = 0 AND push_token IS NOT NULL AND push_token <> ''") as $p) {
            $this->push->send((string) $p['push_token'], ['t' => 'test', 'id' => 700000000 + (crc32($id) % 100000000), 'who' => 'Couldn’t send your email', 'ask' => $text, 'page' => 'scheduled']);
        }
    }

    /** @return array<string, mixed> the item as it now stands */
    private function viewChange(string $id, array $change): array
    {
        $view = $this->store->item('later', $id);
        if ($view === null) {
            return [];
        }
        foreach ($change as $k => $v) {
            if ($v === null) {
                unset($view[$k]);
            } else {
                $view[$k] = $v;
            }
        }
        $this->store->put('later', $id, $view);
        return $view;
    }

    /** The Gmail conversation of the email this one answers, when the helper holds it. */
    private function threadOf(int $account, string $raw): string
    {
        $head = substr($raw, 0, (int) (strpos($raw, "\r\n\r\n") ?: strpos($raw, "\n\n") ?: min(strlen($raw), 65536)));
        if (preg_match('~^In-Reply-To:\s*(<[^>\r\n]+>)~mi', $head, $m) !== 1) {
            return '';
        }
        return (string) ($this->store->db->val("SELECT thread_id FROM {emails} WHERE account_id = ? AND message_id = ? AND thread_id <> '' LIMIT 1", [$account, $m[1]]) ?? '');
    }

    /** The email with its Date line set to the moment it goes. */
    public static function dated(string $raw, int $now): string
    {
        $end = strpos($raw, "\r\n\r\n");
        $nl = "\r\n";
        if ($end === false) {
            $end = strpos($raw, "\n\n");
            $nl = "\n";
        }
        if ($end === false) {
            return $raw;
        }
        $head = substr($raw, 0, $end);
        $date = 'Date: ' . gmdate('D, d M Y H:i:s', $now) . ' +0000';
        $new = preg_replace('~^Date:[^\r\n]*(?:\r?\n[ \t][^\r\n]*)*~mi', $date, $head, 1, $count);
        if ($new === null) {
            return $raw;
        }
        if ($count === 0) {
            $new = $date . $nl . $head;
        }
        return $new . substr($raw, $end);
    }

    /**
     * The email without its Bcc line, for a mail server of the owner's own:
     * the people copied without a word are sent it, but no one sees who
     * they are. (Gmail takes the line off by itself; the copy in Sent keeps it.)
     */
    public static function withoutBcc(string $raw): string
    {
        $end = strpos($raw, "\r\n\r\n");
        if ($end === false) {
            $end = strpos($raw, "\n\n");
        }
        if ($end === false) {
            return $raw;
        }
        $head = preg_replace('~^Bcc:[^\r\n]*(?:\r?\n[ \t][^\r\n]*)*\r?\n~mi', '', substr($raw, 0, $end) . "\r\n");
        return $head === null ? $raw : rtrim($head, "\r\n") . substr($raw, $end);
    }

    private static function why(\Throwable $e): string
    {
        $m = trim($e->getMessage());
        return $m === '' ? 'It could not be sent.' : mb_substr($m, 0, 300);
    }
}
