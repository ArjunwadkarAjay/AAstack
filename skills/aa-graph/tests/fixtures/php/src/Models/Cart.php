<?php

namespace App\Models;

use App\Support\{HasItems, Formatter as Fmt};
use function App\Support\format_money;
use Monolog\Logger;

require_once __DIR__ . '/../Support/helpers.php';

interface Priced
{
    public function total(): Money;
}

abstract class Entity
{
    protected string $id = '';
}

/**
 * A shopping cart.
 */
class Cart extends Entity implements Priced, \Countable
{
    use HasItems;

    public const MAX_LINES = 50;

    private array $lines = [];

    public function add(string $sku, int $qty, Money $price): void
    {
        $this->lines[] = ['sku' => $sku, 'qty' => $qty, 'price' => $price];
        $this->touch();
    }

    public function total(): Money
    {
        $sum = new Money(0);
        foreach ($this->lines as $line) {
            $sum = $sum->plus($line['price']);
        }
        return $sum;
    }

    public function count(): int
    {
        return count($this->lines);
    }

    public function describe(Logger $log): string
    {
        $text = format_money($this->total());
        $log->info($text);
        return Fmt::upper($text);
    }

    private function touch(): void
    {
        $this->id = (string) $this->count();
    }
}
