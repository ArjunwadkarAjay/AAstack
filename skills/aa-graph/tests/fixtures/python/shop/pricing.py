import os.path

import requests
import yaml

from . import money
from .cart import Cart as ShopCart

TAX_RATE = 0.2


def compute_tax(c: money.Cents) -> money.Cents:
    return money.round_cents(c * TAX_RATE)


def quote(cart: ShopCart) -> dict:
    sub = cart.subtotal()
    tax = compute_tax(sub)
    return {"sub": sub, "tax": tax, "label": money.format_cents(sub + tax)}


def demo() -> dict:
    c = ShopCart()
    c.add("a", 100)
    return quote(c)


def fetch_rates(url: str) -> dict:
    resp = requests.get(url, timeout=5)
    return resp.json()


def load_config(path: str) -> dict:
    with open(os.path.join(path, "shop.yaml")) as fh:
        return yaml.safe_load(fh)
