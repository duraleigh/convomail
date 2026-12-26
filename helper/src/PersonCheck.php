<?php
declare(strict_types=1);

namespace Precis;

/**
 * A second look at senders that only Gmail's own label keeps out of Chats.
 *
 * Gmail files some real people under Promotions or Updates: a salesperson
 * writing from their own address, a service adviser, an agent. When that
 * label is the only thing that says a sender is not a person (no mailing
 * headers, not a no-reply or shared address, not a mailing service, no
 * codes, shipping or travel), the assistant reads the sender's newest
 * email once and says whether a real person wrote it to the owner.
 *
 * A sender it finds to be a person goes to Chats (see
 * [Sorter::resort]). The owner's own move always wins: a sender the owner
 * placed is never looked at. One look per sender, kept as a "personcheck"
 * item: {state: waiting|done, person?, why?, mid?, at, held?}. A look that
 * is held (the first pass over senders the owner already had) counts for
 * nothing until the owner has seen the list and it is let go.
 */
final class PersonCheck
{
    public const REASON = 'A person writing to you; the assistant read their email';

    private const GMAIL = 'Gmail files this sender under ';

    /** How much of the email the assistant is shown, links taken out. */
    private const CHARS = 4000;

    private const MAX_TRIES = 3;

    public const INSTRUCTIONS = <<<'TXT'
        You look at one email for the owner of a mailbox and answer one question: did a real person write this email to the owner themselves?

        Gmail filed the email under Promotions or Updates, so it may be a mailing. Decide from the email itself.

        A person (true): one named individual writing from their own address to this owner, who expects the owner to answer them personally. For example a salesperson, dealer, agent, adviser, service writer, teacher or neighbour following up with the owner: they sign with their own name (often with their own title and direct phone number), and they invite the owner to reply to them, call them, or tell them what the owner wants. This is true even when the note mentions offers, prices or a sale, and even when its links are tracked, as long as it reads as that person's own note to the owner.

        Not a person (false): a newsletter, a mailing or an announcement sent to many people, even when it carries a person's name or signature; an automated notice, receipt, reminder, alert or confirmation; mail from a team, a brand, a shop, a help desk or a "no reply" address; a designed advertisement. Signs of a mailing: an unsubscribe or "manage preferences" line, "view in browser", a layout of banners and buttons, nothing in it that could only be meant for this owner, the owner not named in To.

        When it could go either way, decide by whether the sender is one individual asking the owner to answer them personally.

        Answer with "person" (true or false) and "why": a few plain words, at most 12, saying what decided it, without quoting the email.
        TXT;

    public const SHAPE = [
        'type' => 'object',
        'properties' => [
            'person' => ['type' => 'boolean'],
            'why' => ['type' => 'string'],
        ],
        'required' => ['person', 'why'],
        'additionalProperties' => false,
    ];

    public function __construct(private readonly Store $store, private readonly Google $google, private readonly Sorter $sorter, private readonly Readings $readings)
    {
    }

    /**
     * Whether a decision is one the second look is for: not a person, and
     * only because of Gmail's label, from an address that is not a shared
     * one (info@, sales@, support@...).
     *
     * @param array{bucket: string, category: ?string, reasons: list<string>, source: string} $d
     */
    public static function wanted(array $d, string $address): bool
    {
        if ($d['bucket'] !== 'feeds' || $d['source'] !== 'auto' || count($d['reasons']) !== 1 || !str_starts_with($d['reasons'][0], self::GMAIL)) {
            return false;
        }
        if (!in_array(substr($d['reasons'][0], strlen(self::GMAIL)), ['Promotions', 'Updates'], true)) {
            return false;
        }
        $local = Classifier::localPart($address);
        return $local !== '' && !Classifier::rx('softLocalParts', $local) && !Classifier::rx('bulkLocalParts', $local);
    }

    /** Whether new senders are queued for a look. Off until the first pass is done. */
    public function on(): bool
    {
        return $this->store->get('personcheck.on', '0') === '1';
    }

    public function turn(bool $on): void
    {
        $this->store->set('personcheck.on', $on ? '1' : '0');
    }

    /**
     * Queues every sender the helper holds now that the look is for and
     * that has not had one, held. Returns how many were queued.
     */
    public function queueHeld(): int
    {
        $n = 0;
        foreach ($this->store->itemsOf('sender') as $skey => $s) {
            if ($this->store->item('personcheck', (string) $skey) !== null) {
                continue;
            }
            if (!$this->isCandidate((string) $skey, $s)) {
                continue;
            }
            $this->store->put('personcheck', (string) $skey, ['state' => 'waiting', 'at' => $this->store->now(), 'held' => true]);
            $n++;
        }
        return $n;
    }

    /**
     * Whether a sender, as the helper now holds it, is one the look is for.
     *
     * @param array<string, mixed> $s a sender item
     */
    private function isCandidate(string $skey, array $s): bool
    {
        if (($s['cls'] ?? '') !== 'feeds' || ($s['src'] ?? '') !== 'auto' || !$this->sorter->hasEmailsFrom($skey)) {
            return false;
        }
        $reasons = (string) ($s['reasons'] ?? '');
        $d = ['bucket' => 'feeds', 'category' => null, 'reasons' => $reasons === '' ? [] : explode(' · ', $reasons), 'source' => 'auto'];
        return self::wanted($d, (string) $this->sorter->facts($skey)['address']);
    }

    /**
     * Takes looks that are waiting, for at most [$seconds]. Returns how many
     * were made.
     */
    public function work(float $seconds = 20.0, int $max = 20): int
    {
        if (!$this->readings->ready()) {
            return 0;
        }
        $started = microtime(true);
        $waiting = [];
        foreach ($this->store->itemsOf('personcheck') as $skey => $c) {
            if (($c['state'] ?? '') === 'waiting' && (int) ($c['after'] ?? 0) <= $this->store->now()) {
                $waiting[(string) $skey] = $c;
            }
        }
        if ($waiting === []) {
            return 0;
        }
        $assistant = $this->readings->assistant();
        $model = $this->readings->model();
        $done = 0;
        foreach (array_slice($waiting, 0, $max, true) as $skey => $c) {
            if (microtime(true) - $started > $seconds) {
                break;
            }
            try {
                $done += (int) $this->look($skey, $c, $assistant, $model);
            } catch (AssistantError $err) {
                if (in_array($err->kind, ['key', 'credit', 'busy'], true)) {
                    break;
                }
                $this->failed($skey, $c);
            } catch (GoogleError) {
                break;
            }
            if (!$this->readings->ready()) {
                break;
            }
        }
        return $done;
    }

    /**
     * One sender: its newest email still in Gmail, read and answered.
     *
     * @param array<string, mixed> $c the sender's personcheck item
     */
    public function look(string $skey, array $c, Assistant $assistant, string $model): bool
    {
        $sender = $this->store->item('sender', $skey);
        // The owner placed it, or it is a person now for another reason: nothing to look at.
        if ($sender === null || ($sender['src'] ?? '') === 'override' || ($sender['cls'] ?? '') !== 'feeds') {
            $this->store->remove('personcheck', $skey);
            return false;
        }
        $db = $this->store->db;
        foreach ($db->all('SELECT * FROM {emails} WHERE from_key = ? AND is_from_me = 0 AND gone = 0 ORDER BY at DESC, id DESC LIMIT 3', [$skey]) as $e) {
            $full = $this->google->full((int) $e['account_id'], (string) $e['gmail_id']);
            if ($full === null) {
                $db->run('UPDATE {emails} SET gone = 1 WHERE id = ?', [(int) $e['id']]);
                continue;
            }
            $answer = $assistant->read($model, self::INSTRUCTIONS, $this->prompt($e, $full), self::SHAPE);
            $this->readings->count($model, 'person', $answer);
            if ($answer['refused'] || !is_array($answer['data']) || !is_bool($answer['data']['person'] ?? null)) {
                $this->failed($skey, $c);
                return false;
            }
            $why = trim((string) preg_replace('~\s+~u', ' ', (string) ($answer['data']['why'] ?? '')));
            $kept = ['state' => 'done', 'person' => $answer['data']['person'], 'why' => mb_substr($why, 0, 120), 'mid' => (string) $e['message_id'], 'at' => $this->store->now()];
            if (!empty($c['held'])) {
                $kept['held'] = true;
            }
            $this->store->put('personcheck', $skey, $kept);
            if ($kept['person'] && empty($kept['held'])) {
                $this->sorter->resort($skey);
            }
            return true;
        }
        // Gmail no longer has anything from it: nothing to look at.
        $this->store->put('personcheck', $skey, ['state' => 'done', 'person' => false, 'why' => 'no email left to read', 'at' => $this->store->now()] + (empty($c['held']) ? [] : ['held' => true]));
        return false;
    }

    /**
     * What the assistant is shown: who wrote, to whom, and the words, with
     * the links taken out (a tracked link is long and says nothing).
     *
     * @param array<string, mixed> $e a row of emails
     * @param array<string, mixed> $full the message as Gmail gives it
     */
    public function prompt(array $e, array $full): string
    {
        $h = Body::headers($full);
        $role = 'not named in To or Cc';
        foreach (['to' => 'in To', 'cc' => 'only copied (Cc)'] as $field => $says) {
            foreach (Addr::parseList($h[$field] ?? null) as $r) {
                if ($this->sorter->resolve($r['address']) === 'me') {
                    $role = $says;
                    break 2;
                }
            }
        }
        $others = max(0, count(Addr::parseList($h['to'] ?? null)) + count(Addr::parseList($h['cc'] ?? null)) - ($role === 'not named in To or Cc' ? 0 : 1));
        $text = self::withoutLinks(Body::text($full));
        $text = Body::clip($text !== '' ? $text : (string) $e['snippet'], self::CHARS);
        return implode("\n", [
            'From: ' . trim(trim((string) $e['from_name']) . ' <' . (string) $e['from_addr'] . '>'),
            'The owner is: ' . $role . ($others > 0 ? ' (with ' . $others . ' other address' . ($others === 1 ? '' : 'es') . ')' : ''),
            'Gmail filed it under: ' . ucfirst((string) ($e['provider_category'] ?? '')),
            'Subject: ' . (string) $e['subject'],
            'Text (links taken out):',
            '"""',
            $text,
            '"""',
        ]);
    }

    /** The words of an email without its web addresses. */
    public static function withoutLinks(string $text): string
    {
        $text = (string) preg_replace('~<\s*(?:https?://|mailto:)[^>\s]*>~iu', '', $text);
        // A long link is already shortened to "[link: host]".
        $text = (string) preg_replace('~\[link: [^\]\s]*\]~u', '', $text);
        $text = (string) preg_replace('~(?:https?://|www\.)[^\s<>\[\]]+~iu', '[link]', $text);
        $text = (string) preg_replace('~[ \t]+\n~u', "\n", $text);
        return trim((string) preg_replace('~\n{3,}~u', "\n\n", $text));
    }

    /** @param array<string, mixed> $c */
    private function failed(string $skey, array $c): void
    {
        $tries = (int) ($c['tries'] ?? 0) + 1;
        if ($tries >= self::MAX_TRIES) {
            $this->store->put('personcheck', $skey, ['state' => 'done', 'person' => false, 'why' => 'could not be read', 'at' => $this->store->now()] + (empty($c['held']) ? [] : ['held' => true]));
            return;
        }
        $this->store->put('personcheck', $skey, ['tries' => $tries, 'after' => $this->store->now() + 300 * $tries] + $c);
    }

    /**
     * Lets the held looks count: each sender found to be a person goes to
     * Chats, except those in [$keep] (the owner said no), which are kept
     * out for good. Returns the senders that moved.
     *
     * @param list<string> $keep sender keys the owner does not want moved
     * @return list<string>
     */
    public function release(array $keep = []): array
    {
        $moved = [];
        foreach ($this->store->itemsOf('personcheck') as $skey => $c) {
            if (empty($c['held'])) {
                continue;
            }
            unset($c['held']);
            if (in_array((string) $skey, $keep, true)) {
                $c = ['state' => 'done', 'person' => false, 'why' => 'the owner said not a person', 'at' => $this->store->now()];
            }
            $this->store->put('personcheck', (string) $skey, $c);
            if (($c['person'] ?? false) === true && $this->sorter->resort((string) $skey)) {
                $moved[] = (string) $skey;
            }
        }
        return $moved;
    }
}
