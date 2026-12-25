"""Command line entry point."""
from typing import Protocol

import shop.money
from shop.pricing import demo, quote


class Command(Protocol):
    def run(self) -> int: ...


class QuoteCommand:
    """Print a demo quote."""

    def run(self) -> int:
        result = demo()
        print(shop.money.format_cents(result["sub"]))
        return 0


def main() -> int:
    def banner():
        return "shop"
    banner()
    return QuoteCommand().run()
