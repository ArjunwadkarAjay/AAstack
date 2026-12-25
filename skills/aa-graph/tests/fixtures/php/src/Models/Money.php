<?php

namespace App\Models;

/**
 * An amount of money in cents.
 */
final class Money
{
    public const SCALE = 100;

    private int $cents;

    public function __construct(int $cents)
    {
        $this->cents = $cents;
    }

    public static function of(int $units): self
    {
        return new self($units * self::SCALE);
    }

    public function cents(): int
    {
        return $this->cents;
    }

    public function plus(Money $other): Money
    {
        return new Money($this->cents + $other->cents());
    }
}
