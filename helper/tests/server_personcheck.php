<?php
declare(strict_types=1);

/**
 * The first pass of the second look over the senders the live helper
 * already holds:  php server_personcheck.php MODE [sender ...]
 *
 *   queue            queues every sender only Gmail's label keeps out of
 *                    Chats, held, and switches the look on for new ones
 *   status           how many looks are waiting and done, in counts only
 *   list             the held looks that are done: who, and what was found
 *                    (shown to the owner before anything moves)
 *   release [keys]   lets the held looks count; the senders named are the
 *                    ones the owner said no to, and stay where they are
 *
 * Nothing moves until "release". The looks themselves are made by the
 * every-minute timer.
 */


if (PHP_SAPI !== 'cli') {
    http_response_code(404);
    exit;
}
require __DIR__ . '/src/bootstrap.php';

$app = new Precis\App(PRECIS_HOME, new Precis\CurlHttp(), new Precis\Session());
$store = $app->store();
$check = $app->personCheck();
$mode = $argv[1] ?? 'status';

$looks = static function () use ($store): array {
    $held = ['waiting' => 0, 'person' => 0, 'not' => 0];
    $new = ['waiting' => 0, 'person' => 0, 'not' => 0];
    foreach ($store->itemsOf('personcheck') as $c) {
        $k = ($c['state'] ?? '') === 'waiting' ? 'waiting' : (($c['person'] ?? false) === true ? 'person' : 'not');
        if (!empty($c['held'])) {
            $held[$k]++;
        } else {
            $new[$k]++;
        }
    }
    return [$held, $new];
};

switch ($mode) {
    case 'queue':
        $n = $check->queueHeld();
        $check->turn(true);
        echo "queued, held: $n | the look is on for new senders\n";
        break;
    case 'status':
        [$held, $new] = $looks();
        echo 'held: waiting ' . $held['waiting'] . ', a person ' . $held['person'] . ', not ' . $held['not']
            . ' | new: waiting ' . $new['waiting'] . ', a person ' . $new['person'] . ', not ' . $new['not']
            . ' | on: ' . ($check->on() ? 'yes' : 'no') . "\n";
        break;
    case 'list':
        $rows = [];
        foreach ($store->itemsOf('personcheck') as $skey => $c) {
            if (empty($c['held']) || ($c['state'] ?? '') !== 'done') {
                continue;
            }
            $s = $store->item('sender', (string) $skey) ?? [];
            $rows[] = [($c['person'] ?? false) === true ? 'PERSON' : 'not', (string) ($s['name'] ?? ''), (string) $skey, (string) ($c['why'] ?? '')];
        }
        usort($rows, static fn (array $a, array $b): int => [$a[0], strtolower($a[1])] <=> [$b[0], strtolower($b[1])]);
        foreach ($rows as $r) {
            echo implode(' | ', $r), "\n";
        }
        echo count($rows) . " done\n";
        break;
    case 'release':
        $moved = $check->release(array_slice($argv, 2));
        echo 'moved to Chats: ' . count($moved) . "\n";
        foreach ($moved as $k) {
            echo $k, "\n";
        }
        break;
    default:
        fwrite(STDERR, "unknown mode\n");
        exit(2);
}
