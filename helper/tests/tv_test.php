<?php
declare(strict_types=1);

namespace Precis\Tests;

use Precis\Tv;

/** The page for a helper as it stands. */
$tv = static fn (World $w): Tv => new Tv($w->store, $w->readings, $w->google);

/** The owner is five hours behind; the assistant is on; one email needs them and one is good to know. */
$busy = static function (): World {
    $w = new World();
    $w->arrive(['From' => 'me@example.com', 'To' => 'renee@booking.example', 'Subject' => 'Hello'], ['SENT'], '', $w->clock->now - 86400);
    $w->arrive(['From' => 'me@example.com', 'To' => 'sam@venue.example', 'Subject' => 'Hello'], ['SENT'], '', $w->clock->now - 86400);
    $w->store->db->run('UPDATE {emails} SET read_state = ? WHERE is_from_me = 1', [\Precis\Readings::SKIPPED]);
    $w->readings->setZone(-300);
    $w->assistantOn();
    $w->later(60);
    $w->claude->answer = static fn (): array => ['line' => 'Renee needs a yes or no on Charlotte.', 'needs_owner' => true, 'ask' => 'Say yes or no to Charlotte.', 'due' => '', 'place' => 'none', 'reasons' => ['It asks you a question.']];
    $w->arriveWith(['From' => 'Renee Calloway <renee@booking.example>', 'To' => 'me@example.com', 'Subject' => 'Re: Spring dates'], 'Yes or no?');
    $w->readings->plan();
    same(1, $w->readings->work());
    $w->later(60);
    $w->claude->answer = static fn (): array => ['line' => 'Sam says the load-in moved to 3 PM.', 'needs_owner' => false, 'ask' => '', 'due' => '', 'place' => 'know', 'reasons' => ['It tells you something.']];
    $w->arriveWith(['From' => 'Sam <Ortiz> <sam@venue.example>', 'To' => 'me@example.com', 'Subject' => 'Load-in'], 'Moved to 3.');
    $w->readings->plan();
    same(1, $w->readings->work());
    return $w;
};

return [
    'a TV joins with a code, opens the page with its key, and is given nothing else' => function (): void {
        $s = new Site();
        $token = $s->join('Living room TV', 'tv');
        $cookie = ['cookie' => 'other=1; precis_tv=' . rawurlencode($token)];

        // Without the key there is no page, and nothing about the owner.
        same(403, $s->get('/tv')->status);
        same(403, $s->get('/tv/part')->status);
        same(403, $s->get('/tv', [], ['cookie' => 'precis_tv=1.wrong'])->status);

        $page = $s->get('/tv', [], $cookie);
        same(200, $page->status);
        check(str_contains($page->body, 'id="clock"'), 'the page has its clock');
        same('no-store', $page->headers['Cache-Control']);
        same('noindex', $page->headers['X-Robots-Tag']);

        $part = $s->get('/tv/part', [], $cookie);
        same(200, $part->status);
        check(str_contains((string) $part->data()['html'], 'Nothing on your calendar today.'), 'an empty day still has Schedule');
        same(40, strlen((string) $part->data()['mark']));
        same(404, $s->get('/tv/other', [], $cookie)->status);

        // The same key opens none of what a phone or a PC may ask for.
        same(403, $s->api('GET', '/api/changes', null, $token)->status);
        same(403, $s->api('POST', '/api/push', ['items' => []], $token)->status);
        same(403, $s->api('GET', '/api/status', null, $token)->status);

        // It is on the owner's page by its own name, and signing it out shuts the page.
        check(str_contains($s->get('/')->body, 'TV screensaver'));
        $id = (int) explode('.', $token)[0];
        $s->owner('/devices/signout', ['id' => (string) $id]);
        same(403, $s->get('/tv/part', [], $cookie)->status);
    },

    'the page shows The Lede, what needs the owner and today\'s Good to know; none of it with the assistant off' => function () use ($tv, $busy): void {
        $w = $busy();
        $w->store->put('day', 'today', ['text' => 'Renee needs your yes or no on Charlotte.', 'at' => $w->clock->now, 'after' => 2]);
        $d = $tv($w)->day();
        same('Renee needs your yes or no on Charlotte.', $d['lede']);
        same(['Renee Calloway'], array_column($d['needs'], 'name'));
        same('Say yes or no to Charlotte.', $d['needs'][0]['ask']);
        same('Renee needs a yes or no on Charlotte.', $d['needs'][0]['line']);
        same(['Sam says the load-in moved to 3 PM.'], array_column($d['know'], 'line'));
        same(-300, $d['zone']);

        // Whatever a sender calls themselves is shown as words, never run as a page.
        $html = Tv::draw($d);
        check(str_contains($html, 'Sam &lt;Ortiz&gt;'), 'a name is escaped');
        check(!str_contains($html, '<Ortiz>'));
        check(str_contains($html, 'class="cols n2"'), 'mail and Schedule: two columns');

        // A dismissed sentence stays off the TV as it does everywhere.
        $w->store->put('pref', 'day', ['dismissed' => $w->clock->now]);
        same('', $tv($w)->day()['lede']);

        $w->readings->turn(false);
        $d = $tv($w)->day();
        same([[], [], ''], [$d['needs'], $d['know'], $d['lede']]);
    },

    'travel, bookings and deliveries follow their cards: what is over, far off or taken off is not shown' => function () use ($tv): void {
        $w = new World();
        $w->readings->setZone(-300);
        $now = $w->clock->now;
        $leg = static fn (int $in, array $more = []): array => $more + ['mode' => 'flight', 'carrier' => 'American Airlines', 'number' => 'AA4704', 'fcity' => 'Raleigh/Durham', 'fc' => 'RDU', 'tcity' => 'New York LaGuardia', 'tc' => 'LGA', 'dep' => '2031-01-06T19:57', 'arr' => '2031-01-06T22:00', 'dep_at' => $now + $in, 'arr_at' => $now + $in + 7380, 'state' => 'confirmed', 'news_at' => $now - 10 * 86400, 'loc' => 'HEYLVT', 'mid' => '<trip@x>'];
        $w->store->put('leg', 'soon', $leg(3 * 86400));
        $w->store->put('leg', 'far', $leg(30 * 86400, ['number' => 'AA1']));
        $w->store->put('leg', 'far-new', $leg(40 * 86400, ['number' => 'AA2', 'news_at' => $now - 3600]));
        $w->store->put('leg', 'far-late', $leg(50 * 86400, ['number' => 'AA3', 'state' => 'delayed', 'was_dep' => '2031-01-06T18:30']));
        $w->store->put('leg', 'landed', $leg(-3 * 3600, ['number' => 'AA4']));
        $d = $tv($w)->day();
        same(['AA4704', 'AA2', 'AA3'], array_column($d['legs'], 'number'));
        same(['Upcoming', 'Confirmed', 'Delayed'], array_column($d['legs'], 'heading'));
        same(['19:57', '22:00', '2h 3m', 'Mon, Jan 6'], [$d['legs'][0]['dep'], $d['legs'][0]['arr'], $d['legs'][0]['took'], $d['legs'][0]['day']]);
        same('18:30', $d['legs'][2]['wasDep']);

        $booking = static fn (int $in, array $more = []): array => $more + ['type' => 'car_service', 'name' => 'Carey', 'starts' => '2031-01-06T23:30', 'start_at' => $now + $in, 'place' => 'LGA Terminal B', 'to' => 'The Ludlow', 'conf' => 'CR-5521', 'state' => 'confirmed', 'news_at' => $now - 10 * 86400];
        $w->store->put('booking', 'car', $booking(3 * 86400));
        $w->store->put('booking', 'far', $booking(30 * 86400, ['name' => 'Far']));
        $w->store->put('booking', 'off', $booking(2 * 86400, ['name' => 'Off']));
        $w->store->put('cardfix', 'booking:off', ['off' => true]);
        $w->store->put('booking', 'done', $booking(-5 * 3600, ['name' => 'Done']));
        $d = $tv($w)->day();
        same(['Carey'], array_column($d['bookings'], 'name'));
        same(['Car service', 'Pick-up', '23:30', 'LGA Terminal B → The Ludlow'], [$d['bookings'][0]['type'], $d['bookings'][0]['what'], $d['bookings'][0]['clock'], $d['bookings'][0]['place']]);

        $w->store->put('timely', 'box', ['type' => 'delivery', 'title' => 'Shop', 'detail' => 'UPS', 'status' => 'shipped', 'starts' => $now + 86400, 'until' => $now + 3 * 86400, 'mat' => $now, 'mid' => '']);
        $w->store->put('timely', 'came', ['type' => 'delivery', 'title' => 'Books', 'detail' => '', 'status' => 'delivered', 'until' => $now - 60, 'mat' => $now - 600, 'mid' => '']);
        $w->store->put('timely', 'old', ['type' => 'delivery', 'title' => 'Old', 'detail' => '', 'status' => 'shipped', 'until' => $now - 60, 'mat' => $now - 9 * 86400, 'mid' => '']);
        $w->store->put('timely', 'hidden', ['type' => 'delivery', 'title' => 'Hidden', 'detail' => '', 'status' => 'shipped', 'until' => $now + 86400, 'mat' => $now, 'mid' => '']);
        $w->store->put('cardfix', 'timely:hidden', ['off' => true]);
        $w->store->put('timely', 'bill', ['type' => 'bill', 'title' => 'Power', 'detail' => '$80', 'status' => '', 'until' => $now + 86400, 'mat' => $now, 'mid' => '']);
        $d = $tv($w)->day();
        $byTitle = array_column($d['deliveries'], null, 'title');
        $titles = array_keys($byTitle);
        sort($titles);
        same(['Books', 'Shop'], $titles);
        same(['Delivered', true], [$byTitle['Books']['top'], $byTitle['Books']['done']]);
        same(['Tomorrow', 'UPS'], [$byTitle['Shop']['top'], $byTitle['Shop']['under']]);

        $html = Tv::draw($d);
        foreach (['Travel', 'Bookings', 'Deliveries', 'Schedule', 'HEYLVT', 'Carey'] as $word) {
            check(str_contains($html, $word), "the page should say $word");
        }
        check(!str_contains($html, 'Power'), 'payments are not on the TV');
        check(!str_contains($html, 'Needs you') && !str_contains($html, 'The Lede'), 'a card with nothing in it is not drawn');
    },

    'each email row carries the same short mark every time, so the TV can tell a new one and play its sound' => function () use ($tv, $busy): void {
        $w = $busy();
        $d = $tv($w)->day();
        $keys = array_merge(array_column($d['needs'], 'key'), array_column($d['know'], 'key'));
        same(2, count(array_unique($keys)));
        foreach ($keys as $k) {
            check(preg_match('~^[nk][0-9a-f]{12}$~', $k) === 1, 'a short plain mark: ' . $k);
        }
        $html = Tv::draw($d);
        foreach ($keys as $k) {
            check(str_contains($html, 'data-new="' . $k . '"'));
        }
        // An hour on, the same emails have the same marks.
        $w->later(3600);
        $again = $tv($w)->day();
        same($keys, array_merge(array_column($again['needs'], 'key'), array_column($again['know'], 'key')));
        // The page asks the TV app for its colors and calls it for a new email.
        $shell = Tv::shell();
        check(str_contains($shell, 'tv.look()') && str_contains($shell, 'tv.newMail('));
    },

    'more than fits is counted, not drawn' => function () use ($tv): void {
        $w = new World();
        $now = $w->clock->now;
        for ($i = 1; $i <= Tv::DELIVERIES + 2; $i++) {
            $w->store->put('timely', "box-$i", ['type' => 'delivery', 'title' => "Shop $i", 'detail' => '', 'status' => 'shipped', 'starts' => $now + $i * 3600, 'until' => $now + 86400 * 3, 'mat' => $now, 'mid' => '']);
        }
        $d = $tv($w)->day();
        same([Tv::DELIVERIES, 2], [count($d['deliveries']), $d['deliveriesMore']]);
        check(str_contains(Tv::draw($d), 'and 2 more'));
    },

    'an all-day event shows on its own day only: on New Year\'s Day, New Year\'s Eve is not on the Schedule' => function () use ($tv): void {
        $w = new World();
        $w->readings->setZone(-300);
        // 07:09 in New York on New Year's Day.
        $w->clock->now = gmmktime(12, 9, 0, 1, 1, 2027);
        $w->fake->calendars = ['holidays@example.com' => ['selected' => true, 'events' => [
            ['id' => 'eve', 'iCalUID' => 'eve@g', 'summary' => "New Year's Eve", 'start' => ['date' => '2026-12-31'], 'end' => ['date' => '2027-01-01']],
            ['id' => 'day', 'iCalUID' => 'day@g', 'summary' => "New Year's Day", 'start' => ['date' => '2027-01-01'], 'end' => ['date' => '2027-01-02']],
            ['id' => 'next', 'iCalUID' => 'next@g', 'summary' => 'Back to work', 'start' => ['date' => '2027-01-02'], 'end' => ['date' => '2027-01-03']],
        ]]];
        same(["New Year's Day"], array_column($tv($w)->day()['events'], 'title'));

        // Late in the evening it is still New Year's Day.
        $w->later(15 * 3600);
        same(["New Year's Day"], array_column($tv($w)->day()['events'], 'title'));

        // A list kept from before the fix (no dates, moments as world time) is read the same way.
        $w->store->set('tv.schedule', (string) json_encode(['day' => gmmktime(5, 0, 0, 1, 1, 2027), 'at' => $w->clock->now, 'events' => [
            ['uid' => 'eve@g', 'title' => "New Year's Eve", 'start' => gmmktime(0, 0, 0, 12, 31, 2026), 'end' => gmmktime(0, 0, 0, 1, 1, 2027), 'allDay' => true, 'where' => ''],
            ['uid' => 'day@g', 'title' => "New Year's Day", 'start' => gmmktime(0, 0, 0, 1, 1, 2027), 'end' => gmmktime(0, 0, 0, 1, 2, 2027), 'allDay' => true, 'where' => ''],
        ]]));
        same(["New Year's Day"], array_column($tv($w)->day()['events'], 'title'));
    },

    'Schedule is today on the ticked calendars, asked of Google at most every five minutes' => function () use ($tv): void {
        $w = new World();
        $w->readings->setZone(-300);
        $now = $w->clock->now;
        $midnight = intdiv($now - 18000, 86400) * 86400 + 18000;
        $at = static fn (int $t): string => gmdate('Y-m-d\TH:i:s\Z', $t);
        $w->fake->calendars = [
            'me@example.com' => ['selected' => true, 'events' => [
                ['id' => 'a', 'iCalUID' => 'a@g', 'summary' => 'Sound check', 'location' => "The Ludlow\nNew York", 'start' => ['dateTime' => $at($midnight + 15 * 3600)], 'end' => ['dateTime' => $at($midnight + 16 * 3600)]],
                ['id' => 'b', 'iCalUID' => 'b@g', 'summary' => '', 'start' => ['dateTime' => $at($midnight + 9 * 3600 + 1800)], 'end' => ['dateTime' => $at($midnight + 10 * 3600)]],
                ['id' => 'c', 'iCalUID' => 'c@g', 'summary' => 'Gone', 'status' => 'cancelled', 'start' => ['dateTime' => $at($midnight + 11 * 3600)], 'end' => ['dateTime' => $at($midnight + 12 * 3600)]],
                ['id' => 'd', 'iCalUID' => 'd@g', 'summary' => 'Tomorrow', 'start' => ['dateTime' => $at($midnight + 30 * 3600)], 'end' => ['dateTime' => $at($midnight + 31 * 3600)]],
            ]],
            'shared@example.com' => ['selected' => true, 'events' => [
                ['id' => 'a2', 'iCalUID' => 'a@g', 'summary' => 'Sound check', 'start' => ['dateTime' => $at($midnight + 15 * 3600)], 'end' => ['dateTime' => $at($midnight + 16 * 3600)]],
            ]],
            'unticked@example.com' => ['selected' => false, 'events' => [
                ['id' => 'x', 'iCalUID' => 'x@g', 'summary' => 'Not shown', 'start' => ['dateTime' => $at($midnight + 13 * 3600)], 'end' => ['dateTime' => $at($midnight + 14 * 3600)]],
            ]],
        ];
        $calls = static fn (): int => count(array_filter($w->fake->calls, static fn (string $c): bool => str_contains($c, '/calendar/v3/')));
        $d = $tv($w)->day();
        same(['(No title)', 'Sound check'], array_column($d['events'], 'title'), 'by the clock; one event on two calendars is one event');
        same('The Ludlow New York', $d['events'][1]['where']);
        $html = Tv::draw($d);
        check(str_contains($html, '09:30 – 10:00') && str_contains($html, '15:00 – 16:00'), 'times are the owner\'s, on a 24-hour clock');
        $first = $calls();
        same(3, $first, 'the list of calendars, and the two that are ticked');

        // A minute later the page asks again; Google is not asked.
        $w->later(60);
        $tv($w)->day();
        same($first, $calls());

        // Five minutes on it is; and when Google cannot answer, what was known stays.
        $w->later(300);
        $w->fake->refuseCalendar = true;
        same(['(No title)', 'Sound check'], array_column($tv($w)->day()['events'], 'title'));
        check($calls() > $first);

        // The next day starts empty and says so.
        $w->fake->refuseCalendar = false;
        $w->fake->calendars = [];
        $w->later(86400);
        $d = $tv($w)->day();
        same([], $d['events']);
        check(str_contains(Tv::draw($d), 'Nothing on your calendar today.'));
    },
];
