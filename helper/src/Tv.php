<?php
declare(strict_types=1);

namespace Precis;

/**
 * The Précis page, drawn for a television: what a TV shows as its
 * screensaver.
 *
 * It is a page to look at from across a room, so it has nothing to press:
 * the date and the time, The Lede, what needs the owner, today's "Good to
 * know", today's calendar, travel, bookings and deliveries. Each part
 * follows the same rule as its card on the Précis page (a card with nothing
 * in it is not drawn; only Schedule says so when it is empty). Sign-in
 * codes are never here: the helper keeps no copy of a code. Payments are
 * left off because the owner said so.
 *
 * The page asks for its middle again every minute ({@see part()}), so it
 * changes by itself. The calendar is asked of Google at most every five
 * minutes, and only while a TV is showing the page.
 */
final class Tv
{
    public const NEEDS = 5;
    public const KNOW = 6;
    public const EVENTS = 8;
    public const LEGS = 3;
    public const BOOKINGS = 3;
    public const DELIVERIES = 4;

    /** How long a look at the calendar is good for. */
    private const CALENDAR_EVERY = 300;

    /** The same as the Travel card: a day after the booking, and from five days before. */
    private const CONFIRMED_FOR = 86400;
    private const UPCOMING_FROM = 5 * 86400;

    private const ICONS = [
        'lede' => 'M19 9l1.25-2.75L23 5l-2.75-1.25L19 1l-1.25 2.75L15 5l2.75 1.25L19 9zm-7.5.5L9 4 6.5 9.5 1 12l5.5 2.5L9 20l2.5-5.5L17 12l-5.5-2.5zM19 15l-1.25 2.75L15 19l2.75 1.25L19 23l1.25-2.75L23 19l-2.75-1.25L19 15z',
        'plane' => 'M21 16v-2l-8-5V3.5c0-.83-.67-1.5-1.5-1.5S10 2.67 10 3.5V9l-8 5v2l8-2.5V19l-2 1.5V22l3.5-1 3.5 1v-1.5L13 19v-5.5l8 2.5z',
        'train' => 'M12 2c-4 0-8 .5-8 4v9.5C4 17.43 5.57 19 7.5 19L6 20.5v.5h2.23l2-2H14l2 2h2v-.5L16.5 19c1.93 0 3.5-1.57 3.5-3.5V6c0-3.5-3.58-4-8-4zM7.5 17c-.83 0-1.5-.67-1.5-1.5S6.67 14 7.5 14s1.5.67 1.5 1.5S8.33 17 7.5 17zm3.5-7H6V6h5v4zm2 0V6h5v4h-5zm3.5 7c-.83 0-1.5-.67-1.5-1.5s.67-1.5 1.5-1.5 1.5.67 1.5 1.5-.67 1.5-1.5 1.5z',
        'hotel' => 'M7 13c1.66 0 3-1.34 3-3S8.66 7 7 7s-3 1.34-3 3 1.34 3 3 3zm12-6h-8v7H3V5H1v15h2v-3h18v3h2v-9c0-2.21-1.79-4-4-4z',
        'car' => 'M18.92 6.01C18.72 5.42 18.16 5 17.5 5h-11c-.66 0-1.21.42-1.42 1.01L3 12v8c0 .55.45 1 1 1h1c.55 0 1-.45 1-1v-1h12v1c0 .55.45 1 1 1h1c.55 0 1-.45 1-1v-8l-2.08-5.99zM6.5 16c-.83 0-1.5-.67-1.5-1.5S5.67 13 6.5 13s1.5.67 1.5 1.5S7.33 16 6.5 16zm11 0c-.83 0-1.5-.67-1.5-1.5s.67-1.5 1.5-1.5 1.5.67 1.5 1.5-.67 1.5-1.5 1.5zM5 11l1.5-4.5h11L19 11H5z',
        'food' => 'M11 9H9V2H7v7H5V2H3v7c0 2.12 1.66 3.84 3.75 3.97V22h2.5v-9.03C11.34 12.84 13 11.12 13 9V2h-2v7zm5-3v8h2.5v8H21V2c-2.76 0-5 2.24-5 4z',
        'event' => 'M17 12h-5v5h5v-5zM16 1v2H8V1H6v2H5c-1.11 0-1.99.9-1.99 2L3 19c0 1.1.89 2 2 2h14c1.1 0 2-.9 2-2V5c0-1.1-.9-2-2-2h-1V1h-2zm3 18H5V8h14v11z',
        'truck' => 'M20 8h-3V4H3c-1.1 0-2 .9-2 2v11h2c0 1.66 1.34 3 3 3s3-1.34 3-3h6c0 1.66 1.34 3 3 3s3-1.34 3-3h2v-5l-3-4zM6 18.5c-.83 0-1.5-.67-1.5-1.5s.67-1.5 1.5-1.5 1.5.67 1.5 1.5-.67 1.5-1.5 1.5zm13.5-9l1.96 2.5H17V9.5h2.5zm-1.5 9c-.83 0-1.5-.67-1.5-1.5s.67-1.5 1.5-1.5 1.5.67 1.5 1.5-.67 1.5-1.5 1.5z',
    ];

    /** The circle behind a sender's initials: steady for a name, never loud. */
    private const AVATARS = ['#5b6abf', '#2e7d6b', '#8e5aa8', '#a8643c', '#3b7ea6', '#7a7a2e', '#a34f6c', '#4f6f8f'];

    public function __construct(private readonly Store $store, private readonly Readings $readings, private readonly Google $google)
    {
    }

    /**
     * Everything the page shows now, as plain facts.
     *
     * @return array{zone: int, at: int, lede: string, needs: list<array<string, mixed>>, needsMore: int, know: list<array<string, mixed>>, knowMore: int, events: list<array<string, mixed>>, eventsMore: int, legs: list<array<string, mixed>>, legsMore: int, bookings: list<array<string, mixed>>, bookingsMore: int, deliveries: list<array<string, mixed>>, deliveriesMore: int}
     */
    public function day(): array
    {
        $now = $this->store->now();
        $zone = $this->readings->zone();
        $midnight = intdiv($now + $zone * 60, 86400) * 86400 - $zone * 60;

        // With the assistant off, a device hides its sentences; so does the TV.
        $lede = '';
        $needs = [];
        $know = [];
        if ($this->readings->on() && $this->readings->hasKey()) {
            $lines = (new Day($this->store, $this->readings))->lines();
            $shown = $this->store->item('day', 'today') ?? [];
            $dismissed = (int) (($this->store->item('pref', 'day') ?? [])['dismissed'] ?? 0);
            if ((string) ($shown['text'] ?? '') !== '' && (int) ($shown['at'] ?? 0) > $dismissed) {
                $lede = trim((string) $shown['text']);
            }
            foreach ($lines['needs'] as $n) {
                $ask = (string) $n['ask'];
                $line = (string) $n['line'];
                $needs[] = ['key' => self::key('n', (string) $n['name'], (int) $n['at']), 'name' => (string) $n['name'], 'ask' => $ask, 'line' => $line === $ask ? '' : $line, 'when' => self::stamp((int) $n['at'], $now, $zone), 'by' => $n['due'] === null ? '' : self::by((int) $n['due'], $now, $zone), 'late' => $n['due'] !== null && (int) $n['due'] <= $now];
            }
            foreach ($lines['feed'] as $f) {
                $know[] = ['key' => self::key('k', (string) $f['name'], (int) $f['at']), 'name' => (string) $f['name'], 'line' => (string) $f['line'], 'when' => self::stamp((int) $f['at'], $now, $zone)];
            }
        }
        $events = $this->schedule($midnight, $now, $zone);
        $legs = $this->legs($now);
        $bookings = $this->bookings($now);
        $deliveries = $this->deliveries($now, $zone);
        $cut = static fn (array $all, int $max): array => [array_slice($all, 0, $max), max(0, count($all) - $max)];
        [$needs, $needsMore] = $cut($needs, self::NEEDS);
        [$know, $knowMore] = $cut($know, self::KNOW);
        [$events, $eventsMore] = $cut($events, self::EVENTS);
        [$legs, $legsMore] = $cut($legs, self::LEGS);
        [$bookings, $bookingsMore] = $cut($bookings, self::BOOKINGS);
        [$deliveries, $deliveriesMore] = $cut($deliveries, self::DELIVERIES);
        return compact('zone', 'lede', 'needs', 'needsMore', 'know', 'knowMore', 'events', 'eventsMore', 'legs', 'legsMore', 'bookings', 'bookingsMore', 'deliveries', 'deliveriesMore') + ['at' => $now];
    }

    /**
     * The middle of the page, and a mark that changes only when it does.
     *
     * @return array{html: string, mark: string, zone: int, at: int}
     */
    public function part(): array
    {
        $d = $this->day();
        $html = self::draw($d);
        return ['html' => $html, 'mark' => sha1($html), 'zone' => $d['zone'], 'at' => $d['at']];
    }

    // ---- what is on each card -------------------------------------------------------------

    /**
     * Today's calendar, all-day first and then by the clock.
     *
     * @return list<array{title: string, start: int, end: ?int, allDay: bool, where: string, over: bool}>
     */
    private function schedule(int $midnight, int $now, int $zone): array
    {
        $kept = Store::decode((string) $this->store->get('tv.schedule', ''));
        $sameDay = (int) ($kept['day'] ?? -1) === $midnight && is_array($kept['events'] ?? null);
        $events = $sameDay ? $kept['events'] : [];
        if (!$sameDay || $now - (int) ($kept['at'] ?? 0) >= self::CALENDAR_EVERY) {
            try {
                $found = [];
                foreach ($this->store->db->all('SELECT id FROM {accounts} ORDER BY id') as $a) {
                    if ($this->google->grants((int) $a['id'], Google::CALENDAR)) {
                        foreach ($this->google->calendarDay((int) $a['id'], $midnight, $midnight + 86400) as $e) {
                            // One event on two calendars is one event: the first found is kept.
                            $found[$e['uid'] . '|' . $e['start']] ??= $e;
                        }
                    }
                }
                $events = array_values($found);
            } catch (\Throwable $e) {
                // Google could not be asked: what was known stays, and it is asked again later.
                $this->store->log('warn', 'The calendar could not be read for the TV page.');
            }
            $this->store->set('tv.schedule', (string) json_encode(['day' => $midnight, 'at' => $now, 'events' => $events], JSON_UNESCAPED_UNICODE | JSON_INVALID_UTF8_SUBSTITUTE));
        }
        // Only what falls on today, whatever Google sent: it answers loosely,
        // and the day before can come back with today's. An all-day event goes
        // by its dates, read as the owner's own days (never as world time).
        $today = gmdate('Y-m-d', $midnight + $zone * 60);
        $out = [];
        foreach ($events as $e) {
            if (!is_array($e)) {
                continue;
            }
            $allDay = ($e['allDay'] ?? false) === true;
            $end = isset($e['end']) ? (int) $e['end'] : null;
            $start = (int) ($e['start'] ?? 0);
            if ($allDay) {
                // Kept from before the dates were: the moment is that date's midnight in world time.
                $day = is_string($e['day'] ?? null) ? $e['day'] : gmdate('Y-m-d', $start);
                $until = is_string($e['until'] ?? null) ? $e['until'] : ($end !== null && $end > $start ? gmdate('Y-m-d', $end) : gmdate('Y-m-d', $start + 86400));
                if (!($day <= $today && $today < $until)) {
                    continue;
                }
            } elseif ($start >= $midnight + 86400 || max($end ?? $start, $start + 1) <= $midnight) {
                continue;
            }
            $out[] = ['title' => (string) ($e['title'] ?? ''), 'start' => (int) ($e['start'] ?? 0), 'end' => $end, 'allDay' => $allDay, 'where' => (string) ($e['where'] ?? ''), 'over' => !$allDay && ($end ?? (int) ($e['start'] ?? 0)) <= $now];
        }
        usort($out, static fn (array $a, array $b): int => [$a['allDay'] ? 0 : 1, $a['start'], $a['title']] <=> [$b['allDay'] ? 0 : 1, $b['start'], $b['title']]);
        return $out;
    }

    /** @return list<array<string, mixed>> */
    private function legs(int $now): array
    {
        $legs = $this->store->itemsOf('leg');
        uasort($legs, static fn (array $a, array $b): int => (int) ($a['dep_at'] ?? PHP_INT_MAX) <=> (int) ($b['dep_at'] ?? PHP_INT_MAX));
        $out = [];
        foreach ($legs as $l) {
            $dep = isset($l['dep_at']) ? (int) $l['dep_at'] : null;
            $arr = isset($l['arr_at']) ? (int) $l['arr_at'] : null;
            $over = $arr ?? ($dep === null ? null : $dep + 6 * 3600);
            if ($over !== null && $over <= $now) {
                continue;
            }
            $state = (string) ($l['state'] ?? '');
            $soon = $dep !== null && $dep - self::UPCOMING_FROM <= $now;
            $news = (int) ($l['news_at'] ?? 0);
            if (!($state === 'delayed' || $state === 'cancelled' || ($news > 0 && $now - $news < self::CONFIRMED_FOR) || $soon)) {
                continue;
            }
            $out[] = [
                'heading' => match (true) {
                    $state === 'cancelled' => 'Cancelled',
                    $state === 'delayed' => 'Delayed',
                    $state === 'checked' => 'Checked in',
                    $soon => 'Upcoming',
                    $state === 'changed' => 'Changed',
                    default => 'Confirmed',
                },
                'state' => $state,
                'train' => ($l['mode'] ?? '') === 'train',
                'day' => self::dayOf((string) ($l['dep'] ?? '')),
                'from' => (string) ($l['fc'] ?? ''),
                'to' => (string) ($l['tc'] ?? ''),
                'fromCity' => (string) ($l['fcity'] ?? ''),
                'toCity' => (string) ($l['tcity'] ?? ''),
                'dep' => self::clockOf((string) ($l['dep'] ?? '')),
                'arr' => self::clockOf((string) ($l['arr'] ?? '')),
                'wasDep' => $state === 'delayed' ? self::clockOf((string) ($l['was_dep'] ?? '')) : '',
                'wasArr' => $state === 'delayed' ? self::clockOf((string) ($l['was_arr'] ?? '')) : '',
                'took' => $dep !== null && $arr !== null && $arr > $dep ? self::span($arr - $dep) : '',
                'carrier' => (string) ($l['carrier'] ?? ''),
                'number' => trim((string) ($l['number'] ?? '')),
                'loc' => (string) ($l['loc'] ?? ''),
            ];
        }
        return $out;
    }

    /** @return list<array<string, mixed>> */
    private function bookings(int $now): array
    {
        $all = $this->store->itemsOf('booking');
        uasort($all, static fn (array $a, array $b): int => (int) ($a['start_at'] ?? PHP_INT_MAX) <=> (int) ($b['start_at'] ?? PHP_INT_MAX));
        $names = ['hotel' => 'Hotel', 'car_rental' => 'Rental car', 'car_service' => 'Car service', 'restaurant' => 'Restaurant', 'appointment' => 'Appointment', 'event' => 'Event'];
        $icons = ['hotel' => 'hotel', 'car_rental' => 'car', 'car_service' => 'car', 'restaurant' => 'food'];
        $out = [];
        foreach ($all as $k => $b) {
            $fix = $this->store->item('cardfix', 'booking:' . $k) ?? [];
            if (($fix['off'] ?? null) === true || ($fix['no'] ?? null) === true || (int) ($fix['later'] ?? 0) > $now) {
                continue;
            }
            $type = (string) ($b['type'] ?? '');
            $start = isset($b['start_at']) ? (int) $b['start_at'] : null;
            $over = isset($b['end_at']) ? (int) $b['end_at'] : ($start === null ? null : $start + match ($type) {
                'hotel', 'car_rental' => 86400,
                'restaurant', 'appointment' => 2 * 3600,
                default => 4 * 3600,
            });
            if ($over !== null && $over <= $now) {
                continue;
            }
            $soon = $start !== null && $start - self::UPCOMING_FROM <= $now;
            $news = (int) ($b['news_at'] ?? 0);
            if (!(($news > 0 && $now - $news < self::CONFIRMED_FOR) || $soon)) {
                continue;
            }
            $state = (string) ($b['state'] ?? '');
            $place = (string) ($b['place'] ?? '');
            $to = (string) ($b['to'] ?? '');
            $out[] = [
                'heading' => $state === 'cancelled' ? 'Cancelled' : ($soon ? 'Upcoming' : ($state === 'changed' ? 'Changed' : 'Confirmed')),
                'state' => $state,
                'icon' => $icons[$type] ?? 'event',
                'type' => $names[$type] ?? 'Booking',
                'name' => (string) ($b['name'] ?? ''),
                'day' => self::dayOf((string) ($b['starts'] ?? '')),
                'clock' => self::clockOf((string) ($b['starts'] ?? '')),
                'what' => $type === 'hotel' ? 'Check-in' : ($type === 'car_rental' || $type === 'car_service' ? 'Pick-up' : ''),
                'place' => $place . ($place !== '' && $to !== '' ? ' → ' : '') . $to,
                'conf' => (string) ($b['conf'] ?? ''),
            ];
        }
        return $out;
    }

    /** @return list<array<string, mixed>> */
    private function deliveries(int $now, int $zone): array
    {
        $all = array_filter($this->store->itemsOf('timely'), static fn (array $t): bool => ($t['type'] ?? '') === 'delivery');
        uasort($all, static fn (array $a, array $b): int => (int) ($a['starts'] ?? $a['until'] ?? PHP_INT_MAX) <=> (int) ($b['starts'] ?? $b['until'] ?? PHP_INT_MAX));
        $out = [];
        foreach ($all as $k => $t) {
            $fix = $this->store->item('cardfix', 'timely:' . $k) ?? [];
            $status = (string) ($t['status'] ?? '');
            if (($fix['off'] ?? null) === true || (int) ($fix['later'] ?? 0) > $now || $status === 'cancelled') {
                continue;
            }
            $mat = (int) ($t['mat'] ?? 0);
            $until = (int) ($t['until'] ?? 0);
            if ($status === 'delivered' && $mat > 0) {
                // A delivered package stays until the end of the day it came.
                $until = max($until, intdiv($mat + $zone * 60, 86400) * 86400 - $zone * 60 + 86400);
            }
            if ($until <= $now) {
                continue;
            }
            $mid = (string) ($t['mid'] ?? '');
            $thing = $mid === '' ? '' : trim((string) ($this->store->db->val('SELECT r.thing FROM {emails} e JOIN {readings} r ON r.email_id = e.id WHERE e.message_id = ? LIMIT 1', [$mid]) ?? ''));
            $who = (string) ($t['title'] ?? '');
            $detail = (string) ($t['detail'] ?? '');
            $out[] = [
                'title' => $thing !== '' ? $thing : ($who !== '' ? $who : 'A delivery'),
                'under' => implode(' · ', array_filter([$status === 'out-for-delivery' ? 'Out for delivery' : '', $thing !== '' ? $who : '', $detail], static fn (string $s): bool => $s !== '')),
                'top' => match (true) {
                    $status === 'delivered' => 'Delivered',
                    $status === 'out-for-delivery' => 'Today',
                    isset($t['starts']) => self::dayWord((int) $t['starts'], $now, $zone),
                    default => '',
                },
                'done' => $status === 'delivered',
                'bottom' => $status === 'delivered' && $mat > 0 ? gmdate('H:i', $mat + $zone * 60) : '',
            ];
        }
        return $out;
    }

    // ---- words for times ------------------------------------------------------------------

    /** When an email came: the clock today, else the weekday, else the date. */
    private static function stamp(int $at, int $now, int $zone): string
    {
        $day = static fn (int $t): int => intdiv($t + $zone * 60, 86400);
        return match (true) {
            $day($at) === $day($now) => gmdate('H:i', $at + $zone * 60),
            $day($now) - $day($at) < 7 => gmdate('D', $at + $zone * 60),
            default => gmdate('M j', $at + $zone * 60),
        };
    }

    /** "Today", "Tomorrow", else "Mon, Dec 14". */
    private static function dayWord(int $at, int $now, int $zone): string
    {
        $days = intdiv($at + $zone * 60, 86400) - intdiv($now + $zone * 60, 86400);
        return match ($days) {
            0 => 'Today',
            1 => 'Tomorrow',
            -1 => 'Yesterday',
            default => gmdate('D, M j', $at + $zone * 60),
        };
    }

    /** "By 15:00", "By tomorrow", "By Mon, Dec 14"; "Was due …" once it has passed. */
    private static function by(int $due, int $now, int $zone): string
    {
        $word = self::dayWord($due, $now, $zone);
        $when = $word === 'Today' ? gmdate('H:i', $due + $zone * 60) : ($word === 'Tomorrow' || $word === 'Yesterday' ? strtolower($word) : $word);
        return ($due <= $now ? 'Was due ' : 'By ') . $when;
    }

    /** "Mon, Nov 16" from a local time as kept ("2026-11-16T19:57"). */
    private static function dayOf(string $local): string
    {
        return preg_match('~^(\d{4})-(\d{2})-(\d{2})~', $local, $m) === 1 ? gmdate('D, M j', gmmktime(12, 0, 0, (int) $m[2], (int) $m[3], (int) $m[1])) : '';
    }

    /** "19:57" from a local time as kept; nothing when no clock time is known. */
    private static function clockOf(string $local): string
    {
        return preg_match('~T(\d{2}:\d{2})~', $local, $m) === 1 ? $m[1] : '';
    }

    /** "2h 3m". */
    private static function span(int $seconds): string
    {
        $h = intdiv($seconds, 3600);
        $m = intdiv($seconds % 3600, 60);
        return ($h > 0 ? $h . 'h ' : '') . $m . 'm';
    }

    // ---- drawing --------------------------------------------------------------------------

    /**
     * The same short mark for an email every time the page is drawn, so the
     * TV can tell an email it has not shown before (and play its sound).
     */
    private static function key(string $part, string $name, int $at): string
    {
        return $part . substr(sha1($name . '|' . $at), 0, 12);
    }

    private static function e(string $s): string
    {
        return htmlspecialchars($s, ENT_QUOTES | ENT_SUBSTITUTE, 'UTF-8');
    }

    private static function icon(string $name): string
    {
        return '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="' . self::ICONS[$name] . '"/></svg>';
    }

    private static function avatar(string $name): string
    {
        $words = preg_split('~\s+~', trim((string) preg_replace('~[^\p{L}\p{N}\s]~u', '', $name))) ?: [];
        $words = array_values(array_filter($words, static fn (string $w): bool => $w !== ''));
        $letters = $words === [] ? '?' : mb_strtoupper(mb_substr($words[0], 0, 1) . (count($words) > 1 ? mb_substr($words[count($words) - 1], 0, 1) : ''));
        $color = self::AVATARS[abs(crc32($name)) % count(self::AVATARS)];
        return '<div class="av" style="background:' . $color . '">' . self::e($letters) . '</div>';
    }

    /** @param array<string, mixed> $row */
    private static function mark(array $row): string
    {
        $key = (string) ($row['key'] ?? '');
        return $key === '' ? '' : ' data-new="' . self::e($key) . '"';
    }

    private static function card(string $title, int $count, string $rows, int $more, string $class = ''): string
    {
        return '<section class="card' . ($class === '' ? '' : ' ' . $class) . '"><h3>' . self::e($title) . ($count > 0 ? '<b>' . $count . '</b>' : '') . '</h3><div class="rows">' . $rows
            . ($more > 0 ? '<div class="more">and ' . $more . ' more</div>' : '') . '</div></section>';
    }

    /** @param array<string, mixed> $d what {@see day()} gives */
    public static function draw(array $d): string
    {
        $e = static fn (mixed $s): string => self::e((string) $s);
        $out = '';
        if ($d['lede'] !== '') {
            $out .= '<section class="lede"><h2>' . self::icon('lede') . 'The Lede</h2><p>' . $e($d['lede']) . '</p></section>';
        }

        $mail = '';
        if ($d['needs'] !== []) {
            $rows = '';
            foreach ($d['needs'] as $n) {
                $rows .= '<div class="row"' . self::mark($n) . '>' . self::avatar((string) $n['name']) . '<div class="txt"><div class="who">' . $e($n['name']) . '<span>' . $e($n['when']) . '</span></div><div class="ask">' . $e($n['ask']) . '</div>'
                    . ($n['line'] === '' ? '' : '<div class="line">' . $e($n['line']) . '</div>')
                    . ($n['by'] === '' ? '' : '<div class="chip' . ($n['late'] ? ' late' : '') . '">' . $e($n['by']) . '</div>') . '</div></div>';
            }
            $mail .= self::card('Needs you', count($d['needs']) + $d['needsMore'], $rows, $d['needsMore']);
        }
        if ($d['know'] !== []) {
            $rows = '';
            foreach ($d['know'] as $k) {
                $rows .= '<div class="row"' . self::mark($k) . '>' . self::avatar((string) $k['name']) . '<div class="txt"><div class="who">' . $e($k['name']) . '<span>' . $e($k['when']) . '</span></div><div class="line">' . $e($k['line']) . '</div></div></div>';
            }
            $mail .= self::card('Good to know', count($d['know']) + $d['knowMore'], $rows, $d['knowMore']);
        }

        // Schedule is the one card that shows when it is empty.
        $middle = '';
        if ($d['events'] === []) {
            $middle .= '<section class="card"><h3>Schedule</h3><div class="none">Nothing on your calendar today.</div></section>';
        } else {
            $rows = '';
            foreach ($d['events'] as $v) {
                $zone = (int) $d['zone'] * 60;
                $when = $v['allDay'] ? 'All day' : gmdate('H:i', (int) $v['start'] + $zone) . ($v['end'] === null || (int) $v['end'] <= (int) $v['start'] ? '' : ' – ' . gmdate('H:i', (int) $v['end'] + $zone));
                $rows .= '<div class="row ev' . ($v['over'] ? ' over' : '') . '"><div class="at">' . $e($when) . '</div><div class="txt"><div class="what">' . $e($v['title']) . '</div>'
                    . ($v['where'] === '' ? '' : '<div class="line">' . $e($v['where']) . '</div>') . '</div></div>';
            }
            $middle .= self::card('Schedule', count($d['events']) + $d['eventsMore'], $rows, $d['eventsMore']);
        }
        if ($d['deliveries'] !== []) {
            $rows = '';
            foreach ($d['deliveries'] as $p) {
                $rows .= '<div class="row"><div class="ic">' . self::icon('truck') . '</div><div class="txt"><div class="what">' . $e($p['title']) . '</div>' . ($p['under'] === '' ? '' : '<div class="line">' . $e($p['under']) . '</div>') . '</div>'
                    . ($p['top'] === '' ? '' : '<div class="side' . ($p['done'] ? ' ok' : '') . '">' . $e($p['top']) . ($p['bottom'] === '' ? '' : '<span>' . $e($p['bottom']) . '</span>') . '</div>') . '</div>';
            }
            $middle .= self::card('Deliveries', count($d['deliveries']) + $d['deliveriesMore'], $rows, $d['deliveriesMore']);
        }

        $trips = '';
        if ($d['legs'] !== []) {
            $rows = '';
            foreach ($d['legs'] as $l) {
                $tone = $l['state'] === 'cancelled' ? ' bad' : ($l['state'] === 'delayed' ? ' warn' : '');
                $time = static fn (string $now, string $was): string => ($was !== '' && $was !== $now ? '<s>' . self::e($was) . '</s> ' : '') . self::e($now);
                $route = ($l['fromCity'] !== '' || $l['toCity'] !== '') ? ($l['fromCity'] === '' ? '?' : $l['fromCity']) . ' to ' . ($l['toCity'] === '' ? '?' : $l['toCity']) : '';
                $rows .= '<div class="leg' . $tone . '"><div class="top"><span><i>' . $e($l['heading']) . '</i>' . ($l['day'] === '' ? '' : ' · ' . $e($l['day'])) . '</span><span>' . $e($l['number']) . '</span></div>'
                    . '<div class="codes"><b>' . $e($l['from'] === '' ? '?' : $l['from']) . '</b><div class="arc">' . ($l['took'] === '' ? '' : '<span>' . $e($l['took']) . '</span>') . '<em>' . self::icon($l['train'] ? 'train' : 'plane') . '</em></div><b>' . $e($l['to'] === '' ? '?' : $l['to']) . '</b></div>'
                    . '<div class="times"><span>' . $time((string) $l['dep'], (string) $l['wasDep']) . '</span><span>' . $time((string) $l['arr'], (string) $l['wasArr']) . '</span></div>'
                    . ($route === '' ? '' : '<div class="route">' . $e($route) . '</div>')
                    . ($l['carrier'] === '' && $l['loc'] === '' ? '' : '<div class="foot"><span>' . $e($l['carrier']) . '</span>' . ($l['loc'] === '' ? '' : '<span>Confirmation <b>' . $e($l['loc']) . '</b></span>') . '</div>') . '</div>';
            }
            $trips .= self::card('Travel', count($d['legs']) + $d['legsMore'], $rows, $d['legsMore']);
        }
        if ($d['bookings'] !== []) {
            $rows = '';
            foreach ($d['bookings'] as $b) {
                $under = implode(' · ', array_filter([trim($b['what'] . ' ' . $b['day']), (string) $b['place'], $b['conf'] === '' ? '' : 'Confirmation ' . $b['conf']], static fn (string $s): bool => $s !== ''));
                $rows .= '<div class="row' . ($b['state'] === 'cancelled' ? ' bad' : '') . '"><div class="ic">' . self::icon((string) $b['icon']) . '</div><div class="txt"><div class="what">' . $e($b['name'] === '' ? $b['type'] : $b['type'] . ' · ' . $b['name']) . '</div>'
                    . ($under === '' ? '' : '<div class="line">' . $e($under) . '</div>') . '</div><div class="side">' . $e($b['clock'] !== '' ? $b['clock'] : $b['day']) . '<span>' . $e($b['state'] === 'cancelled' ? 'Cancelled' : ($b['clock'] !== '' ? $b['day'] : '')) . '</span></div></div>';
            }
            $trips .= self::card('Bookings', count($d['bookings']) + $d['bookingsMore'], $rows, $d['bookingsMore']);
        }

        // Three columns when all three have something; fewer, and wider, when not.
        $cols = array_values(array_filter([$mail, $middle, $trips], static fn (string $c): bool => $c !== ''));
        $out .= '<div class="cols n' . count($cols) . '">';
        foreach ($cols as $c) {
            $out .= '<div class="col">' . $c . '</div>';
        }
        return $out . '</div>';
    }

    /** The page itself: the frame, the clock, and the script that keeps the middle fresh. */
    public static function shell(): string
    {
        return <<<'HTML'
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>Précis</title>
<style>
@font-face{font-family:"Google Sans";src:url("/tv/font/GoogleSans.ttf") format("truetype");font-weight:100 900;font-display:swap}
:root{--k:1;--page:#1c1c1c;--row:#2b2b2b;--ink:#fff;--soft:#c8c8c8;--line:#444;--accent:#ffa45c;--tint:#55331b;--on-tint:#ffe7d6;--ok:#6dd58c;--warn:#fdd663;--bad:#f28b82}
*{box-sizing:border-box}
html{font-size:calc(1vw * var(--k));background:#000}
body{margin:0;height:100vh;overflow:hidden;background:var(--page);color:var(--ink);font-family:"Google Sans",Roboto,"Segoe UI",system-ui,sans-serif;-webkit-font-smoothing:antialiased;cursor:none;user-select:none}
#stage{position:absolute;top:0;left:0;right:0;bottom:0;padding:2.5rem 3.4rem 2.2rem;display:flex;flex-direction:column;transition:transform 3s ease}
header{display:flex;align-items:flex-end;justify-content:space-between;margin-bottom:1.3rem;flex:none}
#hello{font-size:2.6rem;font-weight:500;letter-spacing:-.01em;line-height:1.1}
#date{font-size:1.3rem;color:var(--soft);margin-top:.35rem}
#clock{font-size:5.4rem;font-weight:500;line-height:.9;font-variant-numeric:tabular-nums;letter-spacing:-.02em}
#content{flex:1;min-height:0;display:flex;flex-direction:column}
svg{width:1em;height:1em;fill:currentColor;flex:none}
.lede{flex:none;background:var(--tint);color:var(--on-tint);border-radius:1.1rem;padding:1rem 1.4rem 1.15rem;margin-bottom:1.3rem}
.lede h2{font-size:1rem;font-weight:600;margin:0 0 .4rem;display:flex;align-items:center;gap:.5rem}
.lede h2 svg{font-size:1.25rem}
.lede p{margin:0;font-size:1.6rem;line-height:1.36}
.cols{flex:1;min-height:0;display:grid;grid-template-columns:1.2fr 1fr 1fr;gap:1.6rem;align-items:start;overflow:hidden}
.cols.n2{grid-template-columns:1.2fr 1fr}
.cols.n1{grid-template-columns:minmax(0,62rem)}
.col{display:flex;flex-direction:column;gap:1.25rem;min-width:0}
.card h3{margin:0 .4rem .5rem;font-size:1.1rem;font-weight:600;color:var(--accent);display:flex;justify-content:space-between}
.card h3 b{font-weight:600}
.rows{border-radius:1.1rem;overflow:hidden;display:flex;flex-direction:column;gap:.14rem}
.row{background:var(--row);padding:.8rem 1.1rem;display:flex;gap:.9rem;align-items:flex-start}
.av,.ic{flex:none;width:2.6rem;height:2.6rem;border-radius:50%;display:flex;align-items:center;justify-content:center;font-size:1.05rem;font-weight:600;color:#fff}
.ic{background:#1f5d57;color:#bfeee6;font-size:1.4rem}
.txt{flex:1;min-width:0}
.who{display:flex;justify-content:space-between;align-items:baseline;gap:1rem;font-size:1.3rem;font-weight:600}
.who span{color:var(--soft);font-size:1rem;font-weight:500;white-space:nowrap}
.ask,.what{font-size:1.25rem;font-weight:600;line-height:1.3}
.ask{margin-top:.12rem}
.line{font-size:1.15rem;color:var(--soft);margin-top:.14rem;line-height:1.34}
.chip{display:inline-block;margin-top:.45rem;padding:.14rem .6rem;border-radius:.4rem;background:var(--warn);color:#2b2100;font-size:.9rem;font-weight:600}
.chip.late{background:var(--bad);color:#3b0a0f}
.more{background:var(--row);color:var(--soft);font-size:1.05rem;padding:.55rem 1.1rem}
.none{color:var(--soft);font-size:1.2rem;padding:.1rem .4rem}
.ev .at{flex:none;width:8.6rem;font-size:1.2rem;font-weight:600;font-variant-numeric:tabular-nums;color:var(--accent);padding-top:.05rem}
.ev.over{opacity:.5}
.side{flex:none;text-align:right;font-size:1.25rem;font-weight:600;white-space:nowrap}
.side span{display:block;font-size:.95rem;font-weight:500;color:var(--soft);margin-top:.1rem}
.side.ok{color:var(--ok)}
.row.bad .what{text-decoration:line-through}
.row.bad .side span{color:var(--bad)}
.leg{background:var(--row);padding:.85rem 1.15rem .9rem}
.leg .top{display:flex;justify-content:space-between;font-size:.9rem;font-weight:600;color:var(--soft)}
.leg .top i{font-style:normal;letter-spacing:.12em;text-transform:uppercase;color:var(--ok)}
.leg.warn .top i{color:var(--warn)}
.leg.bad .top i{color:var(--bad)}
.leg .codes{display:flex;align-items:center;gap:.8rem;margin-top:.2rem}
.leg .codes b{font-size:2.3rem;font-weight:500;line-height:1.1}
.leg .arc{flex:1;height:0;border-top:.14rem dashed var(--ok);position:relative;margin-right:1.3rem}
.leg.warn .arc{border-color:var(--warn)}
.leg.bad .arc{border-color:var(--bad)}
.leg .arc span{position:absolute;top:.3rem;left:50%;transform:translateX(-50%);font-size:.85rem;color:var(--soft);white-space:nowrap}
.leg .arc em{position:absolute;right:-1.4rem;top:-.72rem;font-size:1.3rem;font-style:normal;display:flex}
.leg .arc em svg{transform:rotate(90deg)}
.leg .times{display:flex;justify-content:space-between;font-size:1.3rem;margin-top:.25rem;font-variant-numeric:tabular-nums}
.leg .times s{color:var(--warn);font-size:1.05rem}
.leg.bad .codes b,.leg.bad .times{text-decoration:line-through;color:var(--soft)}
.leg .route{font-size:1rem;color:var(--soft);margin-top:.3rem}
.leg .foot{display:flex;justify-content:space-between;gap:1rem;border-top:.07rem dashed var(--line);margin-top:.6rem;padding-top:.5rem;font-size:1rem;color:var(--soft)}
.leg .foot b{color:var(--ink);font-weight:600}
#note{position:absolute;right:3.4rem;bottom:.7rem;font-size:.9rem;color:var(--soft)}
#wait{color:var(--soft);font-size:1.4rem;margin-top:2rem}
</style>
</head>
<body>
<div id="stage">
<header><div><div id="hello"></div><div id="date"></div></div><div id="clock"></div></header>
<div id="content"><div id="wait"></div></div>
</div>
<div id="note"></div>
<script>
(function () {
  var D = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];
  var M = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
  var zone = null, last = 0, mark = '', step = 0;
  // The TV app's own colors (picked on the TV with the remote), and its
  // sound for a new email. In a plain browser there is neither.
  var tv = window.PrecisTv || null, seen = null;
  function dress() {
    if (!tv) return;
    try { var l = JSON.parse(tv.look()); for (var k in l) document.documentElement.style.setProperty('--' + k, l[k]); } catch (e) {}
  }
  // The first look is what was already there; after that, an email the page
  // has not shown before asks the TV for its sound (the hour is the owner's,
  // for the TV's quiet hours).
  function fresh() {
    var rows = content.querySelectorAll('[data-new]'), added = false, k;
    for (var i = 0; i < rows.length; i++) { k = rows[i].getAttribute('data-new'); if (seen && !seen[k]) added = true; }
    if (!seen) seen = {};
    for (var j = 0; j < rows.length; j++) seen[rows[j].getAttribute('data-new')] = true;
    if (added && tv) { try { tv.newMail(there(Date.now()).getUTCHours()); } catch (e) {} }
  }
  var root = document.documentElement, stage = document.getElementById('stage'), content = document.getElementById('content'), note = document.getElementById('note');
  function two(n) { return n < 10 ? '0' + n : '' + n; }
  // The owner's own time, whatever zone the TV is set to: read with the UTC getters.
  function there(ms) { var t = new Date(ms); return new Date(ms + (zone === null ? -t.getTimezoneOffset() : zone) * 60000); }
  function clock(ms) { var n = there(ms); return two(n.getUTCHours()) + ':' + two(n.getUTCMinutes()); }
  function tick() {
    var n = there(Date.now()), h = n.getUTCHours();
    document.getElementById('clock').textContent = clock(Date.now());
    document.getElementById('date').textContent = D[n.getUTCDay()] + ', ' + M[n.getUTCMonth()] + ' ' + n.getUTCDate();
    document.getElementById('hello').textContent = h >= 5 && h < 12 ? 'Good morning' : (h >= 12 && h < 18 ? 'Good afternoon' : 'Good evening');
  }
  // Everything is sized from one number; when a full day does not fit the
  // screen, that number comes down until it does.
  function fit() {
    var k = 1;
    root.style.setProperty('--k', k);
    var cols = content.querySelector('.cols');
    if (!cols) return;
    for (var i = 0; i < 12; i++) {
      var tall = 0;
      for (var c = 0; c < cols.children.length; c++) tall = Math.max(tall, cols.children[c].scrollHeight);
      if (tall <= cols.clientHeight + 1) break;
      k -= 0.04;
      root.style.setProperty('--k', k);
    }
  }
  function load() {
    fetch('/tv/part', { credentials: 'same-origin', cache: 'no-store' }).then(function (r) {
      if (r.status === 403) { mark = ''; content.innerHTML = '<div id="wait">This TV is not joined to Précis. Open Précis on the TV to join it.</div>'; note.textContent = ''; return null; }
      if (!r.ok) throw new Error('no');
      return r.json();
    }).then(function (j) {
      if (!j) return;
      zone = j.zone;
      last = Date.now();
      note.textContent = '';
      if (j.mark !== mark) { mark = j.mark; content.innerHTML = j.html; fit(); fresh(); }
      tick();
    }).catch(function () {
      note.textContent = last ? 'Not updated since ' + clock(last) : 'Précis cannot reach its helper.';
    });
  }
  // A still picture can mark a screen: the whole page drifts a little each minute.
  var drift = [[0, 0], [0.35, 0.2], [0.7, 0], [0.35, -0.2], [0, 0], [-0.35, 0.2], [-0.7, 0], [-0.35, -0.2]];
  function move() { step = (step + 1) % drift.length; stage.style.transform = 'translate(' + drift[step][0] + 'rem,' + drift[step][1] + 'rem)'; }
  dress();
  tick();
  load();
  setInterval(tick, 1000);
  setInterval(load, 60000);
  setInterval(move, 60000);
  window.addEventListener('resize', fit);
})();
</script>
</body>
</html>
HTML;
    }
}
