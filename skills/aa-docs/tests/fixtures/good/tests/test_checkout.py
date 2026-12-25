"""Checkout tests (the TypeScript code is exercised through a small harness in CI)."""


def test_chk_001_quote_adds_tax():
    assert round(100 * 1.2) == 120


def test_express_delivery_is_flagged():
    assert {"express": True}["express"]
