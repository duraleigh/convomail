<?php
declare(strict_types=1);

namespace Precis;

use RuntimeException;

/**
 * The helper's own sign-in to the owner's Gmail, and the few Gmail calls it
 * makes.
 *
 * It asks Google for the owner's mail (in full), their calendar (read
 * only) and their contacts (read only). Full mail is what lets a phone or a
 * second PC that joined by code do everything the first PC does: the helper
 * hands such a device a pass that lasts about an hour, and the device then
 * talks to Google with the same mail engine. The helper itself still only
 * reads; it changes or sends nothing on its own.
 *
 * The sign-in client (id and secret) comes from the owner's own Google
 * project. The secret and the sign-in itself are kept sealed.
 */
final class Google
{
    public const MAIL = 'https://mail.google.com/';
    public const CALENDAR = 'https://www.googleapis.com/auth/calendar.readonly';
    public const CONTACTS = 'https://www.googleapis.com/auth/contacts.readonly';
    public const SCOPES = [self::MAIL, self::CALENDAR, self::CONTACTS];

    /** What an earlier sign-in asked for: reading only. Enough for the helper's own reading. */
    private const READING = 'https://www.googleapis.com/auth/gmail.readonly';

    private const AUTH = 'https://accounts.google.com/o/oauth2/v2/auth';
    private const TOKEN = 'https://oauth2.googleapis.com/token';
    private const REVOKE = 'https://oauth2.googleapis.com/revoke';
    private const GMAIL = 'https://gmail.googleapis.com/gmail/v1/users/me/';

    /** Headers asked for with each email when it is filed: who, what, when, and the signs of bulk mail. */
    public const HEADERS = ['From', 'To', 'Cc', 'Bcc', 'Subject', 'Date', 'Message-ID', 'In-Reply-To', 'List-Unsubscribe', 'List-Id', 'List-Post', 'Feedback-ID', 'Precedence', 'Auto-Submitted'];

    public function __construct(private readonly Store $store, private readonly Http $http)
    {
    }

    // ---- the sign-in client -------------------------------------------------------------

    public function hasClient(): bool
    {
        return ($this->store->get('google.client_id') ?? '') !== '' && $this->store->get('google.client_secret') !== null;
    }

    public function setClient(string $id, string $secret): void
    {
        $this->store->set('google.client_id', trim($id));
        $this->store->setSecret('google.client_secret', trim($secret));
    }

    public function clientId(): string
    {
        return (string) $this->store->get('google.client_id', '');
    }

    // ---- signing in -----------------------------------------------------------------------

    /** Where to send the owner's browser to give the helper access. */
    public function signInUrl(string $redirect, string $state): string
    {
        return self::AUTH . '?' . http_build_query([
            'client_id' => $this->clientId(),
            'redirect_uri' => $redirect,
            'response_type' => 'code',
            'scope' => implode(' ', self::SCOPES),
            'access_type' => 'offline',
            'prompt' => 'consent',
            'state' => $state,
        ]);
    }

    /**
     * Finishes a sign-in: trades the code Google sent back for the lasting
     * sign-in, finds out whose mailbox it is, and stores it sealed.
     * Returns the account id.
     */
    public function finishSignIn(string $code, string $redirect): int
    {
        $t = $this->token(['grant_type' => 'authorization_code', 'code' => $code, 'redirect_uri' => $redirect]);
        if (($t['refresh_token'] ?? '') === '') {
            throw new GoogleError('Google did not give a lasting sign-in. Remove Précis from your Google Account’s connected apps and try again.');
        }
        $granted = explode(' ', (string) ($t['scope'] ?? ''));
        if (!in_array(self::MAIL, $granted, true) && !in_array(self::READING, $granted, true)) {
            throw new GoogleError('Mail was not allowed on Google’s screen, so the helper cannot work. Sign in again and leave the boxes ticked.');
        }
        $tokens = ['refresh' => $t['refresh_token'], 'access' => $t['access_token'], 'exp' => $this->store->now() + (int) ($t['expires_in'] ?? 3000), 'scope' => $t['scope'] ?? ''];
        $profile = $this->call('GET', self::GMAIL . 'profile', (string) $tokens['access']);
        $email = Classifier::lower((string) ($profile['emailAddress'] ?? ''));
        if ($email === '') {
            throw new GoogleError('Google did not say whose mailbox this is.');
        }
        $db = $this->store->db;
        $sealed = $this->store->crypto->seal(Store::json($tokens));
        $existing = $db->val('SELECT id FROM {accounts} WHERE email = ?', [$email]);
        if ($existing !== null) {
            $db->run('UPDATE {accounts} SET tokens = ?, last_error = NULL WHERE id = ?', [$sealed, (int) $existing]);
            return (int) $existing;
        }
        return $db->insert('accounts', ['email' => $email, 'tokens' => $sealed, 'history_id' => (string) ($profile['historyId'] ?? ''), 'created' => $this->store->now()]);
    }

    /** Gives the sign-in back to Google and forgets the mailbox. */
    public function disconnect(int $accountId): void
    {
        $row = $this->store->db->one('SELECT tokens FROM {accounts} WHERE id = ?', [$accountId]);
        if ($row === null) {
            return;
        }
        try {
            $tokens = Store::decode($this->store->crypto->open((string) $row['tokens']));
            try {
                $this->call('POST', self::GMAIL . 'stop', $this->accessToken($accountId), '{}');
            } catch (\Throwable) {
                // No notice was running, or the sign-in is already gone.
            }
            $this->http->request('POST', self::REVOKE, ['Content-Type' => 'application/x-www-form-urlencoded'], http_build_query(['token' => (string) ($tokens['refresh'] ?? '')]));
        } catch (\Throwable) {
            // Forgetting it here still happens.
        }
        $db = $this->store->db;
        $db->run('DELETE FROM {rcpts} WHERE email_id IN (SELECT id FROM {emails} WHERE account_id = ?)', [$accountId]);
        $db->run('DELETE FROM {emails} WHERE account_id = ?', [$accountId]);
        $db->run('DELETE FROM {accounts} WHERE id = ?', [$accountId]);
    }

    /**
     * Whether Google has allowed the helper [$scope] for a mailbox: the
     * owner ticked it on Google's screen at the last sign-in.
     */
    public function grants(int $accountId, string $scope): bool
    {
        $row = $this->store->db->one('SELECT tokens FROM {accounts} WHERE id = ?', [$accountId]);
        if ($row === null) {
            return false;
        }
        $tokens = Store::decode($this->store->crypto->open((string) $row['tokens']));
        return in_array($scope, explode(' ', (string) ($tokens['scope'] ?? '')), true);
    }

    /**
     * A pass for a device that joined by code: the same short-lived pass
     * the helper uses, with when it runs out. Never the lasting sign-in.
     *
     * @return array{email: string, access: string, expires: int}
     */
    public function devicePass(int $accountId): array
    {
        // At least a quarter of an hour of use left in it, so a device is not handed one about to lapse.
        $access = $this->accessToken($accountId, 900);
        $row = $this->store->db->one('SELECT email, tokens FROM {accounts} WHERE id = ?', [$accountId]);
        $tokens = Store::decode($this->store->crypto->open((string) ($row['tokens'] ?? '')));
        return ['email' => (string) ($row['email'] ?? ''), 'access' => $access, 'expires' => (int) ($tokens['exp'] ?? 0)];
    }

    /** A short-lived pass for calls, renewed from the lasting sign-in when it is about to run out. */
    public function accessToken(int $accountId, int $left = 90): string
    {
        $db = $this->store->db;
        $row = $db->one('SELECT tokens FROM {accounts} WHERE id = ?', [$accountId]);
        if ($row === null) {
            throw new GoogleError('That mailbox is not connected.', 0, true);
        }
        $tokens = Store::decode($this->store->crypto->open((string) $row['tokens']));
        if ((int) ($tokens['exp'] ?? 0) - $left > $this->store->now() && ($tokens['access'] ?? '') !== '') {
            return (string) $tokens['access'];
        }
        try {
            $t = $this->token(['grant_type' => 'refresh_token', 'refresh_token' => (string) ($tokens['refresh'] ?? '')]);
        } catch (GoogleError $e) {
            if ($e->needsSignIn) {
                $db->run('UPDATE {accounts} SET last_error = ? WHERE id = ?', ['Google ended the sign-in. Connect Google again on the helper’s page.', $accountId]);
            }
            throw $e;
        }
        $tokens['access'] = $t['access_token'];
        $tokens['exp'] = $this->store->now() + (int) ($t['expires_in'] ?? 3000);
        $db->run('UPDATE {accounts} SET tokens = ? WHERE id = ?', [$this->store->crypto->seal(Store::json($tokens)), $accountId]);
        return (string) $tokens['access'];
    }

    /** @return array<string, mixed> */
    private function token(array $fields): array
    {
        $fields += ['client_id' => $this->clientId(), 'client_secret' => (string) $this->store->getSecret('google.client_secret')];
        $r = $this->http->request('POST', self::TOKEN, ['Content-Type' => 'application/x-www-form-urlencoded'], http_build_query($fields));
        $json = Store::decode($r['body']);
        if ($r['status'] !== 200 || !isset($json['access_token'])) {
            $error = (string) ($json['error'] ?? '');
            throw new GoogleError('Google refused the sign-in' . ($error === '' ? '.' : " ($error)."), $r['status'], in_array($error, ['invalid_grant', 'invalid_client', 'unauthorized_client'], true));
        }
        return $json;
    }

    // ---- Gmail ------------------------------------------------------------------------------

    /** @return array<string, mixed> */
    public function profile(int $accountId): array
    {
        return $this->call('GET', self::GMAIL . 'profile', $this->accessToken($accountId));
    }

    /**
     * Asks Google to tell the helper about new mail. Lasts seven days, so it
     * is asked again daily.
     *
     * @return array{historyId: string, expires: int}
     */
    public function watch(int $accountId, string $topic): array
    {
        $r = $this->call('POST', self::GMAIL . 'watch', $this->accessToken($accountId), Store::json(['topicName' => $topic]));
        return ['historyId' => (string) ($r['historyId'] ?? ''), 'expires' => intdiv((int) ($r['expiration'] ?? 0), 1000)];
    }

    public function stopWatch(int $accountId): void
    {
        $this->call('POST', self::GMAIL . 'stop', $this->accessToken($accountId), '{}');
    }

    /**
     * What happened in the mailbox since [$startHistoryId].
     *
     * @return array{changed: list<string>, historyId: string, tooOld: bool} Gmail ids of emails that are new or whose labels changed
     */
    public function history(int $accountId, string $startHistoryId): array
    {
        $changed = [];
        $latest = $startHistoryId;
        $page = null;
        $token = $this->accessToken($accountId);
        for ($i = 0; $i < 20; $i++) {
            $q = 'startHistoryId=' . rawurlencode($startHistoryId) . '&maxResults=500&historyTypes=messageAdded&historyTypes=labelAdded&historyTypes=labelRemoved' . ($page === null ? '' : '&pageToken=' . rawurlencode($page));
            try {
                $r = $this->call('GET', self::GMAIL . 'history?' . $q, $token);
            } catch (GoogleError $e) {
                if ($e->status === 404) {
                    return ['changed' => [], 'historyId' => $startHistoryId, 'tooOld' => true];
                }
                throw $e;
            }
            foreach ($r['history'] ?? [] as $h) {
                foreach (['messagesAdded', 'labelsAdded', 'labelsRemoved'] as $kind) {
                    foreach ($h[$kind] ?? [] as $entry) {
                        $id = (string) ($entry['message']['id'] ?? '');
                        if ($id !== '') {
                            $changed[$id] = true;
                        }
                    }
                }
            }
            $latest = (string) ($r['historyId'] ?? $latest);
            $page = $r['nextPageToken'] ?? null;
            if ($page === null) {
                break;
            }
        }
        return ['changed' => array_map('strval', array_keys($changed)), 'historyId' => $latest, 'tooOld' => false];
    }

    /**
     * One page of Gmail ids matching [$query], newest first.
     *
     * @return array{ids: list<string>, next: ?string}
     */
    public function listIds(int $accountId, string $query, ?string $page = null, int $max = 100): array
    {
        $q = 'maxResults=' . $max . '&q=' . rawurlencode($query) . ($page === null ? '' : '&pageToken=' . rawurlencode($page));
        $r = $this->call('GET', self::GMAIL . 'messages?' . $q, $this->accessToken($accountId));
        $ids = [];
        foreach ($r['messages'] ?? [] as $m) {
            $ids[] = (string) $m['id'];
        }
        return ['ids' => $ids, 'next' => isset($r['nextPageToken']) ? (string) $r['nextPageToken'] : null];
    }

    /**
     * The header facts of several emails. An id Gmail no longer has comes
     * back as null.
     *
     * @param list<string> $ids
     * @return array<string, array<string, mixed>|null>
     */
    public function metadata(int $accountId, array $ids): array
    {
        if ($ids === []) {
            return [];
        }
        $fields = implode('', array_map(static fn (string $h): string => '&metadataHeaders=' . rawurlencode($h), self::HEADERS));
        $urls = array_map(static fn (string $id): string => self::GMAIL . 'messages/' . rawurlencode($id) . '?format=metadata' . $fields, $ids);
        $answers = $this->http->getMany($urls, ['Authorization' => 'Bearer ' . $this->accessToken($accountId)]);
        $out = [];
        foreach ($ids as $i => $id) {
            $a = $answers[$i] ?? ['status' => 599, 'body' => ''];
            if ($a['status'] === 404) {
                $out[$id] = null;
                continue;
            }
            if ($a['status'] !== 200) {
                throw new GoogleError('Gmail did not answer for an email (' . $a['status'] . ').', $a['status'], $a['status'] === 401);
            }
            $out[$id] = Store::decode($a['body']);
        }
        return $out;
    }

    /**
     * One whole email, words included, for the assistant to read. It is
     * handed on and let go; the helper does not keep it. Null when Gmail no
     * longer has it.
     *
     * @return array<string, mixed>|null
     */
    public function full(int $accountId, string $id): ?array
    {
        try {
            return $this->call('GET', self::GMAIL . 'messages/' . rawurlencode($id) . '?format=full', $this->accessToken($accountId));
        } catch (GoogleError $e) {
            if ($e->status === 404) {
                return null;
            }
            throw $e;
        }
    }

    /**
     * One file attached to an email, as its bytes. Read and let go like the
     * email itself. Null when Gmail no longer has it.
     */
    public function attachment(int $accountId, string $id, string $attachmentId): ?string
    {
        try {
            $r = $this->call('GET', self::GMAIL . 'messages/' . rawurlencode($id) . '/attachments/' . rawurlencode($attachmentId), $this->accessToken($accountId));
        } catch (GoogleError $e) {
            if ($e->status === 404) {
                return null;
            }
            throw $e;
        }
        $bytes = base64_decode(strtr((string) ($r['data'] ?? ''), '-_', '+/'), true);
        return is_string($bytes) ? $bytes : null;
    }

    /**
     * Every email of one thread, words included, oldest first as Gmail
     * gives them. Handed on and let go like [full]. Empty when Gmail no
     * longer has the thread.
     *
     * @return list<array<string, mixed>>
     */
    public function thread(int $accountId, string $threadId): array
    {
        try {
            $r = $this->call('GET', self::GMAIL . 'threads/' . rawurlencode($threadId) . '?format=full', $this->accessToken($accountId));
        } catch (GoogleError $e) {
            if ($e->status === 404) {
                return [];
            }
            throw $e;
        }
        return array_values(array_filter($r['messages'] ?? [], 'is_array'));
    }

    /** The addresses the owner sends from, lower-cased. */
    public function sendingAddresses(int $accountId): array
    {
        $r = $this->call('GET', self::GMAIL . 'settings/sendAs', $this->accessToken($accountId));
        $out = [];
        foreach ($r['sendAs'] ?? [] as $s) {
            $out[] = ['email' => Classifier::lower((string) ($s['sendAsEmail'] ?? '')), 'name' => (string) ($s['displayName'] ?? '')];
        }
        return $out;
    }

    /**
     * What is on the owner's calendar between two moments: every calendar
     * they have ticked in Google Calendar, as the Schedule card reads them.
     * A cancelled event is left out.
     *
     * An all-day event also carries its dates as Google gives them ('day',
     * and 'until', the day after the last): they belong to no time zone, so
     * the moments beside them are only rough.
     *
     * \return list<array{uid: string, title: string, start: int, end: ?int, allDay: bool, where: string, day?: string, until?: string}>
     */
    public function calendarDay(int $accountId, int $from, int $to): array
    {
        $token = $this->accessToken($accountId);
        $base = 'https://www.googleapis.com/calendar/v3';
        $calendars = [];
        $page = null;
        do {
            $list = $this->call('GET', $base . '/users/me/calendarList?' . http_build_query(['minAccessRole' => 'reader', 'maxResults' => 250] + ($page === null ? [] : ['pageToken' => $page])), $token);
            foreach (is_array($list['items'] ?? null) ? $list['items'] : [] as $c) {
                if (is_array($c) && ($c['selected'] ?? false) === true && ($c['deleted'] ?? false) !== true && is_string($c['id'] ?? null)) {
                    $calendars[] = $c['id'];
                }
            }
            $page = is_string($list['nextPageToken'] ?? null) ? $list['nextPageToken'] : null;
        } while ($page !== null && count($calendars) < 250);
        $moment = static function (mixed $m): ?int {
            if (!is_array($m)) {
                return null;
            }
            $t = strtotime((string) ($m['dateTime'] ?? ($m['date'] ?? '')));
            return $t === false ? null : $t;
        };
        $out = [];
        foreach ($calendars as $id) {
            $page = null;
            do {
                $got = $this->call('GET', $base . '/calendars/' . rawurlencode($id) . '/events?' . http_build_query(['timeMin' => gmdate('Y-m-d\TH:i:s\Z', $from), 'timeMax' => gmdate('Y-m-d\TH:i:s\Z', $to), 'singleEvents' => 'true', 'showDeleted' => 'false', 'orderBy' => 'startTime', 'maxResults' => 250] + ($page === null ? [] : ['pageToken' => $page])), $token);
                foreach (is_array($got['items'] ?? null) ? $got['items'] : [] as $e) {
                    if (!is_array($e) || ($e['status'] ?? '') === 'cancelled' || !is_array($e['start'] ?? null)) {
                        continue;
                    }
                    $start = $moment($e['start']);
                    if ($start === null) {
                        continue;
                    }
                    $title = trim((string) ($e['summary'] ?? ''));
                    $dates = [];
                    if (is_string($e['start']['date'] ?? null)) {
                        $dates['day'] = $e['start']['date'];
                        $dates['until'] = is_string($e['end']['date'] ?? null) ? $e['end']['date'] : gmdate('Y-m-d', strtotime($e['start']['date'] . ' +1 day') ?: 0);
                    }
                    $out[] = $dates + [
                        'uid' => (string) ($e['iCalUID'] ?? ($e['id'] ?? '')),
                        'title' => $title === '' ? '(No title)' : mb_substr($title, 0, 200),
                        'start' => $start,
                        'end' => $moment($e['end'] ?? null),
                        'allDay' => isset($e['start']['date']),
                        'where' => mb_substr(trim((string) preg_replace('~\s+~', ' ', (string) ($e['location'] ?? ''))), 0, 120),
                    ];
                }
                $page = is_string($got['nextPageToken'] ?? null) ? $got['nextPageToken'] : null;
            } while ($page !== null && count($out) < 500);
        }
        return $out;
    }

    /** @return array<string, mixed> */
    /**
     * Sends a finished email through Gmail, from the mailbox or one of the
     * addresses Gmail sends as. Gmail files its own copy in Sent. Returns
     * the new email's Gmail id.
     */
    public function sendRaw(int $accountId, string $raw, string $threadId = ''): string
    {
        $r = $this->upload($accountId, 'messages/send', $raw, $threadId === '' ? [] : ['threadId' => $threadId]);
        return (string) ($r['id'] ?? '');
    }

    /** Files a copy of an email the owner sent some other way in Sent, in its conversation. */
    public function insertSent(int $accountId, string $raw, string $threadId = ''): void
    {
        $this->upload($accountId, 'messages?internalDateSource=dateHeader', $raw, ['labelIds' => ['SENT']] + ($threadId === '' ? [] : ['threadId' => $threadId]));
    }

    /** A whole email to Gmail with what goes with it, as one upload (no 5 MB limit). */
    private function upload(int $accountId, string $path, string $raw, array $meta): array
    {
        $boundary = 'precis' . bin2hex(random_bytes(12));
        $body = "--$boundary\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n" . ($meta === [] ? '{}' : Store::json($meta))
            . "\r\n--$boundary\r\nContent-Type: message/rfc822\r\n\r\n" . $raw . "\r\n--$boundary--";
        $url = 'https://gmail.googleapis.com/upload/gmail/v1/users/me/' . $path . (str_contains($path, '?') ? '&' : '?') . 'uploadType=multipart';
        $r = $this->http->request('POST', $url, ['Authorization' => 'Bearer ' . $this->accessToken($accountId), 'Accept' => 'application/json', 'Content-Type' => 'multipart/related; boundary=' . $boundary], $body);
        if ($r['status'] < 200 || $r['status'] >= 300) {
            $json = Store::decode($r['body']);
            $why = (string) ($json['error']['message'] ?? '');
            throw new GoogleError('Gmail said no (' . $r['status'] . ($why === '' ? '' : ': ' . mb_substr($why, 0, 200)) . ').', $r['status'], $r['status'] === 401);
        }
        return Store::decode($r['body']);
    }

    private function call(string $method, string $url, string $accessToken, ?string $body = null): array
    {
        $headers = ['Authorization' => 'Bearer ' . $accessToken, 'Accept' => 'application/json'];
        if ($body !== null) {
            $headers['Content-Type'] = 'application/json';
        }
        $r = $this->http->request($method, $url, $headers, $body);
        if ($r['status'] < 200 || $r['status'] >= 300) {
            $json = Store::decode($r['body']);
            $why = (string) ($json['error']['message'] ?? '');
            throw new GoogleError('Gmail said no (' . $r['status'] . ($why === '' ? '' : ': ' . mb_substr($why, 0, 200)) . ').', $r['status'], $r['status'] === 401);
        }
        return Store::decode($r['body']);
    }
}
