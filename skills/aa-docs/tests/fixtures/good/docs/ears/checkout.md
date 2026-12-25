# Checkout — requirements (EARS)

| ID | Pattern | Requirement | Rationale | Source | Verified by | Status |
| --- | --- | --- | --- | --- | --- | --- |
| CHK-001 | State-driven | While the cart has at least one line, the shop shall show a quote with the subtotal, the tax at the configured rate and the total. | Shoppers need the price before they pay. | UC-CHK-01 step 1 | — | Implemented |
| CHK-002 | Optional feature | Where express delivery is offered, the shop shall mark the order as express when the shopper chooses it. | Express orders are packed first. | UC-CHK-01 step 2 | `tests/test_checkout.py::test_express_delivery_is_flagged` | Approved |
| CHK-003 | Complex | While a payment is pending, if the shopper submits the order again, then the shop shall keep a single order. | No double charges. | UC-CHK-01 ext 2a | `tests/test_checkout.py:4` | Proposed |
