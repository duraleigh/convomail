<?php
declare(strict_types=1);

namespace Precis;

/** Why a mail server would not take an email. [$final]: trying again will not help. */
final class SmtpError extends \RuntimeException
{
    public function __construct(string $message, public readonly bool $final = false)
    {
        parent::__construct($message);
    }
}
