<?php

namespace App\Support;

use GuzzleHttp\Client;

class Formatter
{
    public static function upper(string $s): string
    {
        return strtoupper($s);
    }

    public static function fetch(string $url): string
    {
        $client = new Client();
        return (string) $client->get($url)->getBody();
    }
}
