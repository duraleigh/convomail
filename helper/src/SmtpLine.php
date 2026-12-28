<?php
declare(strict_types=1);

namespace Precis;

/** One conversation with a mail server, a line at a time. */
interface SmtpLine
{
    public function write(string $text): void;

    /** The next line, without its line end; null when the server has gone. */
    public function read(): ?string;

    /** Locks the line (after STARTTLS). */
    public function lock(): void;

    public function close(): void;
}
