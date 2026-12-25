<?php

namespace App\Support;

trait HasItems
{
    protected array $items = [];

    public function itemCount(): int
    {
        return \count($this->items);
    }
}
