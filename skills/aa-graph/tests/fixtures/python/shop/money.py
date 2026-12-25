"""Money helpers."""
from typing import TypeAlias

Cents: TypeAlias = int
CURRENCY = "USD"
counter = 0


def round_cents(x: float) -> Cents:
    """Round to whole cents."""
    return int(round(x))


def format_cents(c: Cents) -> str:
    return "$" + str(round_cents(c) / 100)


def _audit(c):
    return c
