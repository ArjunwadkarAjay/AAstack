from dataclasses import dataclass, field
from enum import Enum

from .money import Cents, round_cents


class Status(Enum):
    OPEN = 1
    PAID = 2


class Base:
    def size(self) -> int:
        raise NotImplementedError


@dataclass
class Line:
    sku: str
    price: Cents
    qty: int = 1


class Cart(Base):
    """A shopping cart."""

    MAX_LINES = 50
    status: Status = Status.OPEN

    class Meta:
        table = "carts"

    def __init__(self):
        self.lines = []

    def add(self, sku: str, price: Cents, qty: int = 1) -> int:
        self.lines.append(Line(sku, price, qty))
        return self.size()

    def size(self) -> int:
        return len(self.lines)

    def subtotal(self) -> Cents:
        return round_cents(sum(l.price * l.qty for l in self.lines))

    def _check(self):
        return self.size() < self.MAX_LINES
