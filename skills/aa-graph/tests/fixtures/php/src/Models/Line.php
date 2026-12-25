<?php

namespace App\Models;

/**
 * One cart line, with promoted constructor properties.
 */
final class Line
{
    public function __construct(private Money $price, public int $qty = 1)
    {
    }
}
