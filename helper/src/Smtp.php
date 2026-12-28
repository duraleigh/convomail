<?php
declare(strict_types=1);

namespace Precis;

/**
 * Hands one finished email to a mail server of the owner's own (the way
 * their PC or phone sends from an address with its own server): with its
 * password, over a locked line only, to each person it goes to.
 *
 * The line itself is made by [$open], so the checks can stand in for a
 * server.
 */
final class Smtp
{
    /** @var \Closure(string, int, string): SmtpLine */
    private \Closure $open;

    /** @param null|\Closure(string, int, string): SmtpLine $open host, port, 'ssl' or 'starttls' */
    public function __construct(?\Closure $open = null)
    {
        $this->open = $open ?? static fn (string $host, int $port, string $security): SmtpLine => SocketLine::connect($host, $port, $security);
    }

    /**
     * @param array{host: string, port: int, security: string, username: string, password: string} $server
     * @param list<string> $rcpts
     * @throws SmtpError when the server refuses, or cannot be reached
     */
    public function send(array $server, string $from, array $rcpts, string $raw): void
    {
        $security = strtolower($server['security']) === 'starttls' ? 'starttls' : 'ssl';
        $line = ($this->open)($server['host'], $server['port'], $security);
        try {
            $this->expect($line, 220, 'The mail server did not greet');
            $this->hello($line);
            if ($security === 'starttls') {
                $line->write("STARTTLS\r\n");
                $this->expect($line, 220, 'The mail server would not lock the line');
                $line->lock();
                $this->hello($line);
            }
            $line->write('AUTH PLAIN ' . base64_encode("\0" . $server['username'] . "\0" . $server['password']) . "\r\n");
            [$code] = $this->reply($line);
            if ($code !== 235) {
                throw new SmtpError('The mail server refused the password (' . $code . ').', true);
            }
            $line->write('MAIL FROM:<' . self::clean($from) . ">\r\n");
            $this->expect($line, 250, 'The mail server refused the sender');
            foreach ($rcpts as $to) {
                $line->write('RCPT TO:<' . self::clean($to) . ">\r\n");
                [$code, $text] = $this->reply($line);
                if ($code !== 250 && $code !== 251) {
                    throw new SmtpError('The mail server refused ' . $to . ' (' . $code . ($text === '' ? '' : ': ' . mb_substr($text, 0, 160)) . ').', $code >= 500);
                }
            }
            $line->write("DATA\r\n");
            $this->expect($line, 354, 'The mail server would not take the email');
            $line->write(self::dotted($raw) . "\r\n.\r\n");
            $this->expect($line, 250, 'The mail server did not take the email');
            // It has gone. A goodbye that fails changes nothing.
            try {
                $line->write("QUIT\r\n");
            } catch (\Throwable) {
            }
        } finally {
            $line->close();
        }
    }

    private function hello(SmtpLine $line): void
    {
        $line->write("EHLO precis.helper\r\n");
        $this->expect($line, 250, 'The mail server did not answer hello');
    }

    private function expect(SmtpLine $line, int $want, string $what): void
    {
        [$code, $text] = $this->reply($line);
        if ($code !== $want) {
            throw new SmtpError($what . ' (' . $code . ($text === '' ? '' : ': ' . mb_substr($text, 0, 160)) . ').', $code >= 500);
        }
    }

    /** @return array{int, string} the code and the last line's words */
    private function reply(SmtpLine $line): array
    {
        $text = '';
        for ($i = 0; $i < 100; $i++) {
            $l = $line->read();
            if ($l === null) {
                throw new SmtpError('The mail server stopped answering.');
            }
            $text = trim(substr($l, 4));
            // "250-..." goes on; "250 ..." is the last line.
            if (strlen($l) < 4 || $l[3] !== '-') {
                return [(int) substr($l, 0, 3), $text];
            }
        }
        throw new SmtpError('The mail server would not stop answering.');
    }

    /** Line ends as mail servers want them, and a line that starts with a dot doubled. */
    public static function dotted(string $raw): string
    {
        $raw = preg_replace("~\r?\n~", "\r\n", rtrim($raw, "\r\n")) ?? $raw;
        return preg_replace('~^\.~m', '..', $raw) ?? $raw;
    }

    private static function clean(string $address): string
    {
        return str_replace(["\r", "\n", '<', '>'], '', $address);
    }
}
