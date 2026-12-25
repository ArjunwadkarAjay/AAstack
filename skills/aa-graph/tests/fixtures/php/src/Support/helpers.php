<?php

namespace App\Support;

const CURRENCY = 'EUR';
define('APP_DEBUG', false);

/**
 * Formats money as a price.
 */
function format_money(\App\Models\Money $m): string
{
    return CURRENCY . ' ' . number_format(cents_to_units($m->cents()), 2);
}

function cents_to_units(int $cents): float
{
    return $cents / 100;
}
