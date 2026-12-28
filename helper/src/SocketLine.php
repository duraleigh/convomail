<?php
declare(strict_types=1);

namespace Precis;

/** The real line: a socket, locked from the start ('ssl') or after STARTTLS. */
final class SocketLine implements SmtpLine
{
    /** @param resource $socket */
    private function __construct(private $socket)
    {
    }

    public static function connect(string $host, int $port, string $security): self
    {
        $context = stream_context_create(['ssl' => ['verify_peer' => true, 'verify_peer_name' => true, 'peer_name' => $host, 'SNI_enabled' => true]]);
        $socket = @stream_socket_client(($security === 'ssl' ? 'ssl://' : 'tcp://') . $host . ':' . $port, $errno, $error, 30, STREAM_CLIENT_CONNECT, $context);
        if ($socket === false) {
            throw new SmtpError('The mail server ' . $host . ' could not be reached (' . ($error === '' ? $errno : $error) . ').');
        }
        stream_set_timeout($socket, 60);
        return new self($socket);
    }

    public function write(string $text): void
    {
        $left = $text;
        while ($left !== '') {
            $n = @fwrite($this->socket, $left);
            if ($n === false || $n === 0) {
                throw new SmtpError('The line to the mail server broke.');
            }
            $left = (string) substr($left, $n);
        }
    }

    public function read(): ?string
    {
        $l = fgets($this->socket, 4096);
        return $l === false ? null : rtrim($l, "\r\n");
    }

    public function lock(): void
    {
        if (@stream_socket_enable_crypto($this->socket, true, STREAM_CRYPTO_METHOD_TLSv1_2_CLIENT | STREAM_CRYPTO_METHOD_TLSv1_3_CLIENT) !== true) {
            throw new SmtpError('The line to the mail server could not be locked.');
        }
    }

    public function close(): void
    {
        @fclose($this->socket);
    }
}
