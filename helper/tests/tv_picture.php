<?php
declare(strict_types=1);

/**
 * Writes the TV page as one file with made-up mail, to look at in a browser
 * or to draw to a picture:  php helper/tests/tv_picture.php OUT.html [FONT.ttf] [full|quiet]
 */

namespace Precis\Tests;

use Precis\Tv;

require __DIR__ . '/../src/bootstrap.php';

$out = $argv[1] ?? 'tv.html';
$font = $argv[2] ?? '';
$quiet = ($argv[3] ?? 'full') === 'quiet';
$zone = -300;
// Friday, December 11, 2026, 14:07 where the owner is.
$now = gmmktime(19, 7, 0, 12, 11, 2026);
$day = [
    'zone' => $zone,
    'at' => $now,
    'lede' => $quiet ? '' : 'Renee needs your yes or no on Charlotte by tomorrow, and the bank payment failed. Your hard case was delivered today, and you fly to New York on Monday at 19:57.',
    'needs' => $quiet ? [] : [
        ['name' => 'Renee Calloway', 'ask' => 'Say yes or no to the Charlotte date.', 'line' => 'Renee needs your yes or no on Charlotte, March 14.', 'when' => '13:13', 'by' => 'By tomorrow', 'late' => false],
        ['name' => 'First Citizens Bank', 'ask' => 'Update the card on file.', 'line' => 'A payment failed.', 'when' => 'Wed', 'by' => '', 'late' => false],
    ],
    'needsMore' => 0,
    'know' => $quiet ? [] : [
        ['name' => 'Nora Gates', 'line' => 'Nora sent the hotel and car details for New York.', 'when' => '11:42'],
        ['name' => 'Sam Ortiz', 'line' => 'Sam says the load-in moved to 3 PM on Tuesday.', 'when' => '09:05'],
        ['name' => 'Priya Raman', 'line' => 'Priya shared the final set list for you to look over.', 'when' => '08:31'],
    ],
    'knowMore' => 0,
    'events' => $quiet ? [] : [
        ['title' => 'Vocal warm-up', 'start' => gmmktime(14, 30, 0, 12, 11, 2026), 'end' => gmmktime(15, 0, 0, 12, 11, 2026), 'allDay' => false, 'where' => '', 'over' => true],
        ['title' => 'Call with Renee', 'start' => gmmktime(20, 0, 0, 12, 11, 2026), 'end' => gmmktime(20, 30, 0, 12, 11, 2026), 'allDay' => false, 'where' => 'Phone', 'over' => false],
        ['title' => 'Dinner with the band', 'start' => gmmktime(0, 30, 0, 12, 12, 2026), 'end' => gmmktime(2, 0, 0, 12, 12, 2026), 'allDay' => false, 'where' => 'Poole\'s Diner, Raleigh', 'over' => false],
    ],
    'eventsMore' => 0,
    'legs' => $quiet ? [] : [
        ['heading' => 'Upcoming', 'state' => 'confirmed', 'train' => false, 'day' => 'Mon, Dec 14', 'from' => 'RDU', 'to' => 'LGA', 'fromCity' => 'Raleigh/Durham', 'toCity' => 'New York LaGuardia', 'dep' => '19:57', 'arr' => '22:00', 'wasDep' => '', 'wasArr' => '', 'took' => '2h 3m', 'carrier' => 'American Airlines', 'number' => 'AA4704', 'loc' => 'HEYLVT'],
        ['heading' => 'Upcoming', 'state' => 'confirmed', 'train' => false, 'day' => 'Wed, Dec 16', 'from' => 'LGA', 'to' => 'RDU', 'fromCity' => 'New York LaGuardia', 'toCity' => 'Raleigh/Durham', 'dep' => '08:15', 'arr' => '10:04', 'wasDep' => '', 'wasArr' => '', 'took' => '1h 49m', 'carrier' => 'American Airlines', 'number' => 'AA1187', 'loc' => 'HEYLVT'],
    ],
    'legsMore' => 0,
    'bookings' => $quiet ? [] : [
        ['heading' => 'Upcoming', 'state' => 'confirmed', 'icon' => 'car', 'type' => 'Car service', 'name' => 'Carey', 'day' => 'Mon, Dec 14', 'clock' => '23:30', 'what' => 'Pick-up', 'place' => 'LGA Terminal B → The Ludlow', 'conf' => 'CR-5521'],
        ['heading' => 'Upcoming', 'state' => 'confirmed', 'icon' => 'hotel', 'type' => 'Hotel', 'name' => 'The Ludlow', 'day' => 'Mon, Dec 14', 'clock' => '', 'what' => 'Check-in', 'place' => '180 Ludlow St, New York', 'conf' => '88213'],
    ],
    'bookingsMore' => 0,
    'deliveries' => $quiet ? [] : [
        ['title' => 'Hard case for the keyboard', 'under' => 'Sweetwater · UPS', 'top' => 'Delivered', 'done' => true, 'bottom' => '11:20'],
        ['title' => 'Dog collar', 'under' => 'Amazon', 'top' => 'Tomorrow', 'done' => false, 'bottom' => ''],
    ],
    'deliveriesMore' => 0,
];
$html = Tv::shell();
$html = str_replace('<div id="wait"></div>', Tv::draw($day), $html);
// No helper to ask: the clock is set to the made-up moment and the page is fitted once.
$html = str_replace("  tick();\n  load();\n  setInterval(tick, 1000);\n  setInterval(load, 60000);\n  setInterval(move, 60000);\n", "  zone = $zone; Date.now = function () { return {$now}000; }; tick(); fit();\n  if (document.fonts) document.fonts.ready.then(fit);\n", $html, $n);
if ($n !== 1) {
    fwrite(STDERR, "The page's script has changed; this file needs the same change.\n");
    exit(1);
}
if ($font !== '') {
    $html = str_replace('url("/tv/font/GoogleSans.ttf")', 'url("file:///' . str_replace('\\', '/', $font) . '")', $html);
}
file_put_contents($out, $html);
echo "written\n";
