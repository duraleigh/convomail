<?php
declare(strict_types=1);

namespace Precis\Tests;

use Precis\PersonCheck;

/**
 * The second look: a sender only Gmail's label keeps out of Chats is read
 * once by the assistant, and goes to Chats when a person wrote to the owner.
 */
$world = static function (bool $on = true): array {
    $w = new World();
    $w->assistantOn();
    $check = new PersonCheck($w->store, $w->google, $w->sorter, $w->readings);
    $check->turn($on);
    $asked = new \ArrayObject();
    $w->claude->answer = static function (string $email, array $body) use ($asked): array {
        if (str_contains((string) json_encode($body['system'] ?? ''), 'did a real person write this email')) {
            $asked[] = $email;
            return ['person' => str_contains($email, 'let me know which model'), 'why' => 'signed note asking for a reply'];
        }
        return ['line' => 'An offer.', 'thing' => 'Offer', 'needs_owner' => false, 'ask' => '', 'due' => '', 'place' => 'noise', 'know' => false, 'details' => 'none', 'reasons' => ['Nothing is asked of you.']];
    };
    return [$w, $check, $asked];
};
$douglas = ['From' => 'Douglas Ferrell <douglasferrell@cars.example>', 'To' => 'me@example.com', 'Subject' => 'December Offers on the 2027 Air'];
$note = "Hello,\n\nTrade-in link-https://cars.example/trade-in<https://track.sfdc.example/r?target=6b2f&t=V2_eyJwX2l2IjoiZlpu>\n\nI wanted to share the new December programs. If one is still on your radar, let me know which model you're considering and I'll put together numbers.\n\nBest,\nDouglas\n\nDouglas Ferrell\nSales Specialist\nDirect: 240 555 0222";
$mailing = "Our biggest sale of the year is here. Shop now: https://shop.example/sale\n\nUnsubscribe | View in browser";

return [
    'a salesperson Gmail calls Promotions is read once and goes to Chats' => function () use ($world, $douglas, $note): void {
        [$w, $check, $asked] = $world();
        $mid = $w->arriveWith($douglas, $note, null, ['INBOX', 'UNREAD', 'CATEGORY_PROMOTIONS']);
        same('feeds', $w->sender('douglasferrell@cars.example')['cls'], 'before the look, Gmail\'s label decides');
        same('waiting', $w->store->item('personcheck', 'douglasferrell@cars.example')['state']);

        same(1, $check->work());
        same(1, count($asked), 'one look');
        $s = $w->sender('douglasferrell@cars.example');
        same('people', $s['cls']);
        same(PersonCheck::REASON, $s['reasons']);
        same('auto', $s['src']);
        same('people', $w->sort($mid)['cls'], 'the email itself is in Chats on every device');
        // What the assistant was shown: who, to whom, and the words without the tracked links.
        check(str_contains($asked[0], 'From: Douglas Ferrell <douglasferrell@cars.example>'));
        check(str_contains($asked[0], 'The owner is: in To'));
        check(str_contains($asked[0], 'Gmail filed it under: Promotions'));
        check(str_contains($asked[0], 'Direct: 240 555 0222'));
        check(!str_contains($asked[0], 'track.sfdc.example') && !str_contains($asked[0], 'https://'), 'links are taken out');

        // Sorting the sender again keeps it a person, and asks nothing more.
        $w->sorter->resort('douglasferrell@cars.example');
        same('people', $w->sender('douglasferrell@cars.example')['cls']);
        same(0, $check->work());
        same(1, count($asked));
        // So does its next email.
        $next = $w->arriveWith($douglas + ['Subject' => 'Following up'], 'Any questions? Douglas', null, ['INBOX', 'UNREAD', 'CATEGORY_PROMOTIONS']);
        same('people', $w->sort($next)['cls']);
        same(0, $check->work());
    },

    'a mailing Gmail calls Promotions stays out, and is looked at only once' => function () use ($world, $mailing): void {
        [$w, $check, $asked] = $world();
        $w->arriveWith(['From' => 'Jordan Lee <jordan.lee@shop.example>', 'To' => 'me@example.com', 'Subject' => 'Biggest sale'], $mailing, null, ['INBOX', 'UNREAD', 'CATEGORY_PROMOTIONS']);
        same(1, $check->work());
        same('feeds', $w->sender('jordan.lee@shop.example')['cls']);
        same(false, $w->store->item('personcheck', 'jordan.lee@shop.example')['person']);
        $w->arriveWith(['From' => 'Jordan Lee <jordan.lee@shop.example>', 'To' => 'me@example.com', 'Subject' => 'Last day'], $mailing, null, ['INBOX', 'UNREAD', 'CATEGORY_PROMOTIONS']);
        same(0, $check->work());
        same(1, count($asked), 'one look per sender');
    },

    'no look when something besides Gmail\'s label says it is not a person, or the owner placed it' => function () use ($world, $note): void {
        [$w, $check, $asked] = $world();
        // Mailing-list markings.
        $w->arriveWith(['From' => 'Pat Doe <pat@news.example>', 'To' => 'me@example.com', 'Subject' => 'Offers', 'List-Unsubscribe' => '<mailto:u@news.example>'], $note, null, ['INBOX', 'UNREAD', 'CATEGORY_PROMOTIONS']);
        // A shared address.
        $w->arriveWith(['From' => 'Sam at Shop <sales@shop.example>', 'To' => 'me@example.com', 'Subject' => 'Offers'], $note, null, ['INBOX', 'UNREAD', 'CATEGORY_PROMOTIONS']);
        // Gmail says Primary: a person already.
        $w->arriveWith(['From' => 'Kim Park <kim@park.example>', 'To' => 'me@example.com', 'Subject' => 'Lunch?'], 'Lunch Friday?', null, ['INBOX', 'UNREAD', 'CATEGORY_PERSONAL']);
        check($w->store->item('personcheck', 'pat@news.example') === null);
        check($w->store->item('personcheck', 'sales@shop.example') === null);
        check($w->store->item('personcheck', 'kim@park.example') === null);
        same(0, $check->work());
        same(0, count($asked));

        // The owner's own move: never looked at, never undone.
        $w->arriveWith(['From' => 'Lee Moss <lee.moss@cars.example>', 'To' => 'me@example.com', 'Subject' => 'Offers'], $note, null, ['INBOX', 'UNREAD', 'CATEGORY_PROMOTIONS']);
        $w->store->put('sender', 'lee.moss@cars.example', ['src' => 'override'] + $w->sender('lee.moss@cars.example'));
        same(0, $check->work(), 'a waiting look at a sender the owner placed is dropped');
        check($w->store->item('personcheck', 'lee.moss@cars.example') === null);
        $w->sorter->resort('lee.moss@cars.example');
        same('feeds', $w->sender('lee.moss@cars.example')['cls']);
        same(0, count($asked));
    },

    'switched off, new senders are not queued' => function () use ($world, $douglas, $note): void {
        [$w, $check, $asked] = $world(false);
        $w->arriveWith($douglas, $note, null, ['INBOX', 'UNREAD', 'CATEGORY_PROMOTIONS']);
        check($w->store->item('personcheck', 'douglasferrell@cars.example') === null);
        same(0, $check->work());
    },

    'senders already held: looked at, moved only when let go, and never the ones the owner says no to' => function () use ($world, $douglas, $note): void {
        [$w, $check, $asked] = $world(false);
        $w->arriveWith($douglas, $note, null, ['INBOX', 'UNREAD', 'CATEGORY_PROMOTIONS']);
        $w->arriveWith(['From' => 'Matt Rowe <matt@ev.example>', 'To' => 'me@example.com', 'Subject' => 'Your test drive'], 'Thanks for coming in. Let me know which model you liked best. Matt', null, ['INBOX', 'UNREAD', 'CATEGORY_UPDATES']);
        $w->arriveWith(['From' => 'Jordan Lee <jordan.lee@shop.example>', 'To' => 'me@example.com', 'Subject' => 'Biggest sale'], 'Our biggest sale. Unsubscribe', null, ['INBOX', 'UNREAD', 'CATEGORY_PROMOTIONS']);
        same(3, $check->queueHeld());
        same(0, $check->queueHeld(), 'queued once');
        $check->turn(true);
        same(3, $check->work());
        same(3, count($asked));
        // Looked at, but nothing moves yet.
        same('feeds', $w->sender('douglasferrell@cars.example')['cls']);
        same('feeds', $w->sender('matt@ev.example')['cls']);
        same(true, $w->store->item('personcheck', 'douglasferrell@cars.example')['person']);
        $w->sorter->resort('douglasferrell@cars.example');
        same('feeds', $w->sender('douglasferrell@cars.example')['cls'], 'a held look counts for nothing');

        $moved = $check->release(['matt@ev.example']);
        same(['douglasferrell@cars.example'], $moved);
        same('people', $w->sender('douglasferrell@cars.example')['cls']);
        same('feeds', $w->sender('matt@ev.example')['cls'], 'the owner said no');
        same('feeds', $w->sender('jordan.lee@shop.example')['cls']);
        $w->sorter->resort('matt@ev.example');
        same('feeds', $w->sender('matt@ev.example')['cls']);
        same(0, $check->work());
    },

    'links are taken out of what the assistant is shown' => function (): void {
        same("Trade-in link-\n\nSee [link] now.", PersonCheck::withoutLinks("Trade-in link-<https://track.example/r?t=abc>\n\n\n\nSee https://cars.example/x now."));
        same('Trade-in link-[link]', PersonCheck::withoutLinks('Trade-in link-https://cars.example/trade-in[link: track.sfdc.example]'));
    },
];
