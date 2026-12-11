<?php
declare(strict_types=1);

namespace Precis;

/**
 * What rings a phone, and what takes an alert away again.
 *
 *  - An email that newly needs the owner: one alert of its own, at once,
 *    with who wrote and the sentence the assistant wrote about it. "Who" is
 *    the name the owner gave that chat, when they gave one.
 *  - One notice an hour before a "by" time.
 *  - "Good to know" never rings by itself. It is every email from a real
 *    person, and whatever else the assistant says is worth knowing. At the
 *    top of each hour from 06:00 to 20:00, by the owner's clock, the ones
 *    that came since the last count and are still unopened are counted, and
 *    one alert says how many: "Good To Know", "You have 3 new emails". None
 *    new means no alert that hour. Mail from after 20:00 is counted at 06:00.
 *  - A sign-in code, with the code itself.
 *  - A reminder the owner set, at its time.
 *  - A new delivery, or a new flight or train, each with an alert of its
 *    own: only on a phone where the owner turned that kind on.
 *  - Nothing else. Feed and Noise never ring, and a new email from a person
 *    does not ring by itself any more.
 *
 * Each phone says which kinds it wants (Needs you, Good to know, OTP,
 * Deliveries, Travel, FYI). A phone that has not said gets the first three.
 *
 * One alert, not three: when Précis is open and in front on a PC, phones
 * stay silent for that email. When something is finished on any device
 * (Done, Not Focus, Later, or answered), its alert is taken off the others.
 * During quiet hours an alert still arrives, but makes no sound.
 *
 * Each thing is alerted once, however many times the timer looks.
 *
 * An alert that is still out is drawn again, without a sound, when the
 * owner gives its chat a name (or another name), so that it never shows a
 * name the owner has replaced.
 */
final class Alerts
{
    /** A PC counts as "in front of the owner" for this long after it last said so. */
    private const FRONT = 90;

    /** How long before a "by" time its notice goes out. */
    private const SOON = 3600;

    /** The hours, by the owner's clock, at whose start "Good to know" is counted: 06:00 to 20:00. */
    private const KNOW_FROM = 6;
    private const KNOW_TO = 20;

    /** How far back the hourly count looks for an email it has not counted yet. */
    private const KNOW_BACK = 3 * 86400;

    /** The kinds of alert a phone can turn on or off. The last three are off until it turns them on. */
    public const KINDS = ['needs', 'know', 'code', 'delivery', 'travel', 'fyi'];

    /** @var array<int, ?array<string, bool>> what each phone said it wants, read once a look */
    private array $on = [];

    public function __construct(private readonly Store $store, private readonly Readings $readings, private readonly Push $push)
    {
    }

    /** @return list<array{id: int, push_token: string, ring: int}> phones that can be alerted */
    private function phones(): array
    {
        return $this->store->db->all("SELECT id, push_token, ring FROM {devices} WHERE revoked = 0 AND push_token IS NOT NULL AND push_token <> ''");
    }

    private function pcInFront(): bool
    {
        return $this->store->db->val("SELECT 1 FROM {devices} WHERE revoked = 0 AND kind = 'windows' AND front_at > ? LIMIT 1", [$this->store->now() - self::FRONT]) !== null;
    }

    /** Whether it is quiet hours where the owner is. */
    public function quiet(): bool
    {
        $q = $this->store->item('pref', 'quiet');
        if ($q === null || ($q['on'] ?? false) !== true) {
            return false;
        }
        $from = self::minutes((string) ($q['from'] ?? '22:00'));
        $to = self::minutes((string) ($q['to'] ?? '07:00'));
        $now = intdiv(($this->store->now() + $this->readings->zone() * 60) % 86400, 60);
        return $from === $to ? false : ($from < $to ? ($now >= $from && $now < $to) : ($now >= $from || $now < $to));
    }

    private static function minutes(string $clock): int
    {
        return preg_match('~^(\d{1,2}):(\d{2})$~', $clock, $m) === 1 ? ((int) $m[1] % 24) * 60 + (int) $m[2] % 60 : 0;
    }

    /**
     * Who an alert says an email is from: the name the owner gave that chat,
     * when they gave one; otherwise the name the email came with, or its address.
     */
    private function who(string $fromKey, string $name, string $addr = ''): string
    {
        // The chat the email was filed under; and, should the address have
        // been joined to another chat since, that one.
        $keys = [$fromKey, $addr === '' ? '' : (string) (($this->store->item('addr', $addr) ?? [])['key'] ?? '')];
        foreach ($keys as $key) {
            $given = $key === '' ? '' : trim((string) (($this->store->item('sender', $key) ?? [])['label'] ?? ''));
            if ($given !== '') {
                return $given;
            }
        }
        return trim($name) !== '' ? trim($name) : $addr;
    }

    private function seen(string $k): bool
    {
        return $this->store->db->val('SELECT 1 FROM {alerts} WHERE k = ?', [Store::key($k)]) !== null;
    }

    /** When an alert was noted, or null when it never was. */
    private function notedAt(string $k): ?int
    {
        $at = $this->store->db->val('SELECT at FROM {alerts} WHERE k = ? AND cleared = 0', [Store::key($k)]);
        return $at === null ? null : (int) $at;
    }

    /** The name an alert was last shown with on a phone: kept so it can be drawn again when the name changes. */
    private static function shownKey(string $k): string
    {
        return 'push.who.' . self::number(Store::key($k));
    }

    /**
     * Whether an alert that is still out shows another name than the chat
     * has now. [$plain] is the name the email itself came with: an alert
     * from before names were kept is taken to show that.
     */
    private function showsOldName(string $k, string $who, string $plain, int $since, int $namesFrom): bool
    {
        $was = $this->store->get(self::shownKey($k));
        if ($was !== null) {
            return $was !== $who;
        }
        if ($who === $plain) {
            return false;
        }
        $at = $this->notedAt($k);
        return $at !== null && $at >= $since && $at < $namesFrom;
    }

    private function note(string $k): void
    {
        $this->store->db->upsert('alerts', ['k' => Store::key($k)], ['at' => $this->store->now(), 'cleared' => 0]);
    }

    /** Notes something as dealt with that has no alert of its own to take away later. */
    private function noteQuiet(string $k): void
    {
        $this->store->db->upsert('alerts', ['k' => Store::key($k)], ['at' => $this->store->now(), 'cleared' => 1]);
    }

    /**
     * Whether a phone wants a kind of alert. A phone that never said gets
     * Needs you, Good to know and OTP, as before; Deliveries, Travel and FYI
     * go only to a phone that turned them on.
     */
    private function wants(int $phone, string $kind): bool
    {
        if (!array_key_exists($phone, $this->on)) {
            $raw = $this->store->get('push.on.' . $phone);
            $map = $raw === null ? null : Store::decode($raw);
            $this->on[$phone] = is_array($map) ? array_map(static fn (mixed $v): bool => $v === true, $map) : null;
        }
        $map = $this->on[$phone];
        if (in_array($kind, ['delivery', 'travel', 'fyi'], true)) {
            return ($map[$kind] ?? false) === true;
        }
        return ($map[$kind] ?? true) !== false;
    }

    /** A number an alert keeps for its whole life, so it can be replaced or taken away. */
    public static function number(string $k): int
    {
        return (int) (hexdec(substr(sha1($k), 0, 7)));
    }

    /**
     * Looks at what needs the owner now and sends what is due. Returns how
     * many messages went to phones.
     */
    public function sweep(): int
    {
        if (!$this->push->hasKey()) {
            return 0;
        }
        $db = $this->store->db;
        $now = $this->store->now();
        // Nothing from before alerts were set up rings: no flood on the first day.
        $since = (int) $this->store->get('push.since', (string) $now);
        $focus = $this->readings->focusNow();
        $phones = $this->phones();
        $quiet = $this->quiet();
        $front = $this->pcInFront();
        $sent = 0;
        $count = count($focus);
        $this->on = [];

        // Alerts from before this moment were shown with the name their email came with.
        $namesFrom = (int) $this->store->get('push.names.from', '0');
        if ($namesFrom === 0) {
            $namesFrom = $now;
            $this->store->set('push.names.from', (string) $now);
        }

        // [$want] is the kind the owner can turn off on a phone ('' when it is not one of those).
        $ring = function (array $data, bool $silentIfFront, string $want = '', bool $codeOnly = false, bool $kindsOnly = false) use ($phones, $quiet, $front, &$sent): int {
            $went = 0;
            foreach ($phones as $p) {
                if ((int) $p['ring'] !== 1) {
                    continue;
                }
                if ($want !== '' && !$this->wants((int) $p['id'], $want)) {
                    continue;
                }
                // Only a phone whose app knows how to show a code gets one.
                if ($codeOnly && $this->store->get('push.codes.' . (int) $p['id']) !== '1') {
                    continue;
                }
                // Only a phone whose app has a channel for it gets "Good to know".
                if ($kindsOnly && $this->store->get('push.kinds.' . (int) $p['id']) !== '1') {
                    continue;
                }
                if ($silentIfFront && $front) {
                    continue;
                }
                $r = $this->push->send((string) $p['push_token'], $data + ['quiet' => $quiet]);
                if ($r === 'gone') {
                    $this->store->db->run('UPDATE {devices} SET push_token = NULL WHERE id = ?', [(int) $p['id']]);
                }
                $sent += (int) ($r === 'sent');
                $went += (int) ($r === 'sent');
            }
            return $went;
        };

        $live = [];
        foreach ($focus as $f) {
            $mid = $f['message_id'];
            $live[Store::key('focus:' . $mid)] = true;
            $read = (int) $db->val('SELECT at FROM {readings} WHERE email_id = ?', [$f['id']]);
            $who = $this->who($f['from'], $f['name'], $f['addr']);
            // What the alert says: the sentence the assistant wrote about the email.
            $alert = ['t' => 'focus', 'id' => self::number(Store::key('focus:' . $mid)), 'mid' => $mid, 'who' => $who, 'ask' => $f['line'] !== '' ? $f['line'] : $f['ask'], 'n' => $count];
            if (!$this->seen('focus:' . $mid)) {
                $this->note('focus:' . $mid);
                if (max($read, $f['at']) >= $since && $ring($alert, true, 'needs') > 0) {
                    $this->store->set(self::shownKey('focus:' . $mid), $who);
                }
            } elseif ($this->showsOldName('focus:' . $mid, $who, $f['name'], $since, $namesFrom)) {
                // The chat has another name now: the same alert again, in place, without a sound.
                $this->store->set(self::shownKey('focus:' . $mid), $who);
                $ring(['quiet' => true] + $alert, false, 'needs');
            }
            if ($f['due'] !== null && $f['due'] > $now && $f['due'] - $now <= self::SOON) {
                $live[Store::key('due:' . $mid)] = true;
                if (!$this->seen('due:' . $mid)) {
                    $this->note('due:' . $mid);
                    $ring(['t' => 'due', 'id' => self::number(Store::key('focus:' . $mid)), 'mid' => $mid, 'who' => $this->who($f['from'], $f['name'], $f['addr']), 'ask' => $f['ask'], 'by' => $f['due'], 'n' => $count], false, 'needs');
                }
            }
        }

        // The alerts the older rules sent one by one for "Good to know" and
        // for a new email from a person are no longer followed: they stay
        // where they are on the phones, and nothing is sent to take them off.
        $db->run("UPDATE {alerts} SET cleared = 1 WHERE cleared = 0 AND (k LIKE 'know:%' OR k LIKE 'chat:%')");

        $needs = [];
        foreach ($focus as $f) {
            $needs[$f['message_id']] = true;
        }
        $this->hourly($now, $since, $needs, $count, $ring);
        $this->items($now, $count, $ring);

        // Reminders the owner set, as their time comes.
        foreach ($this->store->itemsOf('reminder') as $uid => $r) {
            if (empty($r['done']) && !empty($r['fired']) && (int) $r['fired'] >= $since) {
                $live[Store::key('rem:' . $uid)] = true;
                if (!$this->seen('rem:' . $uid)) {
                    $this->note('rem:' . $uid);
                    $ring(['t' => 'reminder', 'id' => self::number(Store::key('rem:' . $uid)), 'uid' => (string) $uid, 'ask' => (string) ($r['title'] ?? 'Reminder'), 'mid' => (string) ($r['mid'] ?? ''), 'n' => $count], false);
                }
            }
        }

        // A sign-in code that just came: the code itself goes to the phones,
        // also while Précis is open on a PC, and is taken away again when it
        // is no longer good. The helper keeps no copy of the code.
        foreach ($db->all("SELECT message_id, from_key, from_name, from_addr, subject, snippet, at FROM {emails}
            WHERE is_from_me = 0 AND gone = 0 AND message_id <> '' AND at > ? AND at >= ? ORDER BY at DESC LIMIT 40", [$now - Codes::LIFETIME, $since]) as $e) {
            $mid = (string) $e['message_id'];
            $known = $this->seen('code:' . $mid);
            $code = $known ? null : Codes::find((string) $e['subject'], (string) $e['snippet']);
            if (!$known && $code === null) {
                continue;
            }
            $live[Store::key('code:' . $mid)] = true;
            if (!$known) {
                $this->note('code:' . $mid);
                $who = $this->who((string) $e['from_key'], (string) $e['from_name'], (string) $e['from_addr']);
                $ring(['t' => 'code', 'id' => self::number(Store::key('code:' . $mid)), 'mid' => $mid, 'who' => $who, 'code' => $code, 'until' => (int) $e['at'] + Codes::LIFETIME, 'n' => $count], false, 'code', true);
            }
        }

        // Finished somewhere: take its alert off every phone.
        foreach ($db->all('SELECT k FROM {alerts} WHERE cleared = 0 AND at > ?', [$now - 14 * 86400]) as $a) {
            $k = (string) $a['k'];
            if (isset($live[$k]) || str_starts_with($k, 'due:')) {
                continue;
            }
            $this->store->set('push.who.' . self::number($k), null);
            // Put off until later: forgotten, so it rings again when it comes back.
            $later = str_starts_with($k, 'focus:') ? (int) (($this->store->item('msgfix', substr($k, 6)) ?? [])['later'] ?? 0) : 0;
            if ($later > $now) {
                $db->run('DELETE FROM {alerts} WHERE k = ? OR k = ?', [$k, Store::key('due:' . substr($k, 6))]);
            } else {
                $db->run('UPDATE {alerts} SET cleared = 1 WHERE k = ?', [$k]);
            }
            foreach ($phones as $p) {
                // A phone set not to ring never showed it.
                if ((int) $p['ring'] !== 1) {
                    continue;
                }
                $sent += (int) ($this->push->send((string) $p['push_token'], ['t' => 'clear', 'id' => self::number($k), 'n' => $count]) === 'sent');
            }
        }
        $db->run('DELETE FROM {alerts} WHERE at < ?', [$now - 60 * 86400]);
        return $sent;
    }

    /**
     * "Good to know", once an hour. Good to know is every email from a real
     * person, and whatever else the assistant says is worth knowing, as long
     * as it does not need the owner (that rings by itself). At the first
     * look in each new hour from 06:00 to 20:00 by the owner's clock, the
     * ones not counted before are counted, and one alert says how many are
     * still unopened. Outside those hours nothing is counted, so the
     * evening's and the night's mail is counted at 06:00.
     *
     * @param array<string, true> $needs the emails that need the owner now, by Message-ID
     */
    private function hourly(int $now, int $since, array $needs, int $count, \Closure $ring): void
    {
        $local = $now + $this->readings->zone() * 60;
        $hour = intdiv($local, 3600);
        $from = $this->store->get('push.know.from');
        if ($from === null) {
            // The first look under these rules: nothing from before is counted.
            $this->store->set('push.know.from', (string) $now);
            $this->store->set('push.know.hour', (string) $hour);
            return;
        }
        $clock = intdiv((($local % 86400) + 86400) % 86400, 3600);
        if ($clock < self::KNOW_FROM || $clock > self::KNOW_TO || $hour <= (int) $this->store->get('push.know.hour', '0')) {
            return;
        }
        $this->store->set('push.know.hour', (string) $hour);
        $waits = $this->readings->ready();
        $new = 0;
        foreach ($this->store->db->all("SELECT e.message_id, e.cls, e.pile, e.unread, e.read_state, r.know
            FROM {emails} e LEFT JOIN {readings} r ON r.email_id = e.id
            WHERE e.inbox = 1 AND e.gone = 0 AND e.is_from_me = 0 AND e.message_id <> '' AND e.at >= ? AND (r.know = 1 OR e.cls = 'people')
            ORDER BY e.at DESC LIMIT 500", [max($since, (int) $from, $now - self::KNOW_BACK)]) as $e) {
            $mid = (string) $e['message_id'];
            // What needs the owner rings by itself, and is never counted here.
            if (isset($needs[$mid]) || $this->seen('focus:' . $mid)) {
                continue;
            }
            $read = (int) $e['read_state'];
            if ($waits && ($read === Readings::NEW || $read === Readings::WAITING || $read === Readings::RETRY)) {
                // Not read yet: it may turn out to need the owner. Left for the next hour.
                continue;
            }
            // Counted once, under these rules or the older ones.
            if ($this->seen('know:' . $mid) || $this->seen('chat:' . $mid)) {
                continue;
            }
            $this->noteQuiet('know:' . $mid);
            $fix = $this->store->item('msgfix', $mid) ?? [];
            $person = (string) $e['cls'] === 'people';
            if ((int) $e['unread'] !== 1 || (!$person && (string) $e['pile'] === 'noise') || ($fix['know'] ?? null) === false || ($fix['off'] ?? null) === true
                || $this->store->item('done', $mid) !== null || (isset($fix['later']) && (int) $fix['later'] > $now)) {
                // Opened already, finished, dismissed or put off: nothing new to tell.
                continue;
            }
            $new++;
        }
        if ($new > 0) {
            $ring(['t' => 'know', 'id' => self::number('know:hourly'), 'who' => 'Good To Know', 'ask' => 'You have ' . $new . ' new email' . ($new === 1 ? '' : 's'), 'x' => $new, 'page' => 'today', 'n' => $count], true, 'know', false, true);
        }
    }

    /**
     * A new delivery, and a new flight or train: each gets an alert of its
     * own, at once, on the phones where the owner turned that kind on. What
     * was already there when these rules began is only noted. A later change
     * to something already noted (a delay, "delivered") sends nothing.
     *
     * Nothing lands on the FYI card today (every kind of item has a card of
     * its own), so there is nothing to send as 'fyi' yet; a phone can
     * already say whether it wants that kind.
     */
    private function items(int $now, int $count, \Closure $ring): void
    {
        $db = $this->store->db;
        $first = $this->store->get('push.items.from') === null;
        $noted = [];
        foreach ($db->all("SELECT k, at FROM {alerts} WHERE k LIKE 'ship:%' OR k LIKE 'leg:%'") as $a) {
            $noted[(string) $a['k']] = (int) $a['at'];
        }
        // Whether [$k] is new. One already noted is kept noted for as long as it is there.
        $fresh = function (string $k) use (&$noted, $now): bool {
            $key = Store::key($k);
            $at = $noted[$key] ?? ($key === $k ? null : $this->notedAtAll($k));
            if ($at === null || $now - $at > 30 * 86400) {
                $this->noteQuiet($k);
                $noted[$key] = $now;
            }
            return $at === null;
        };
        $zone = $this->readings->zone();
        foreach ($this->store->itemsOf('timely') as $k => $t) {
            if (($t['type'] ?? '') !== 'delivery' || !$fresh('ship:' . $k) || $first) {
                continue;
            }
            $fix = $this->store->item('cardfix', 'timely:' . $k) ?? [];
            $status = (string) ($t['status'] ?? '');
            if (($fix['off'] ?? null) === true || (int) ($fix['later'] ?? 0) > $now || $status === 'cancelled') {
                continue;
            }
            $state = match (true) {
                $status === 'delivered' => 'Delivered',
                $status === 'out-for-delivery' => 'Out for delivery',
                isset($t['starts']) => 'Expected ' . gmdate('D M j', (int) $t['starts'] + $zone * 60),
                default => 'On its way',
            };
            $mid = (string) ($t['mid'] ?? '');
            // What is in it, when the assistant named it in its reading of that email.
            $thing = $mid === '' ? '' : trim((string) ($db->val('SELECT r.thing FROM {emails} e JOIN {readings} r ON r.email_id = e.id WHERE e.message_id = ? LIMIT 1', [$mid]) ?? ''));
            $who = trim((string) ($t['title'] ?? ''));
            $ring(['t' => 'delivery', 'id' => self::number(Store::key('ship:' . $k)), 'mid' => $mid, 'who' => $who === '' ? 'A delivery' : $who, 'ask' => $thing === '' ? $state : $thing . ': ' . $state, 'page' => 'today', 'n' => $count], true, 'delivery');
        }
        foreach ($this->store->itemsOf('leg') as $k => $l) {
            if (!$fresh('leg:' . $k) || $first) {
                continue;
            }
            $over = $l['arr_at'] ?? (isset($l['dep_at']) ? (int) $l['dep_at'] + 6 * 3600 : null);
            if (($over !== null && (int) $over <= $now) || (string) ($l['state'] ?? '') === 'cancelled') {
                continue;
            }
            $from = (string) ($l['fcity'] ?? '') !== '' ? (string) $l['fcity'] : (string) ($l['fc'] ?? '');
            $to = (string) ($l['tcity'] ?? '') !== '' ? (string) $l['tcity'] : (string) ($l['tc'] ?? '');
            $what = trim((($l['mode'] ?? '') === 'train' ? 'Train ' : 'Flight ') . trim((string) ($l['carrier'] ?? '') . ' ' . (string) ($l['number'] ?? '')));
            $when = Day::at((string) ($l['dep'] ?? ''));
            $parts = [];
            if ($from . $to !== '') {
                $parts[] = ($from === '' ? '?' : $from) . ' to ' . ($to === '' ? '?' : $to);
            }
            if ($when !== '') {
                $parts[] = 'leaves ' . $when;
            }
            $ring(['t' => 'travel', 'id' => self::number(Store::key('leg:' . $k)), 'mid' => (string) ($l['mid'] ?? ''), 'who' => $what, 'ask' => $parts === [] ? 'Added to Travel' : ucfirst(implode(', ', $parts)), 'page' => 'today', 'n' => $count], true, 'travel');
        }
        if ($first) {
            $this->store->set('push.items.from', (string) $now);
        }
    }

    /** When something was noted, taken off since or not; null when it never was. */
    private function notedAtAll(string $k): ?int
    {
        $at = $this->store->db->val('SELECT at FROM {alerts} WHERE k = ?', [Store::key($k)]);
        return $at === null ? null : (int) $at;
    }

    /** A test alert to every phone, from the owner's page. */
    public function test(): int
    {
        $n = 0;
        foreach ($this->phones() as $p) {
            $n += (int) ($this->push->send((string) $p['push_token'], ['t' => 'test', 'id' => 1, 'who' => 'Précis', 'ask' => 'Alerts are working on this phone.', 'n' => count($this->readings->focusNow())]) === 'sent');
        }
        return $n;
    }
}
