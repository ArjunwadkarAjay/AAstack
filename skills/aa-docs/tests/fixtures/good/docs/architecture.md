# Architecture — Shop

## Module map

| Module | Path | Responsibility | May depend on | Domain(s) |
| --- | --- | --- | --- | --- |
| Cart | `src/cart/` | Lines and subtotal; entry `src/cart/cart.ts::Cart.add`. | — | Cart |
| Checkout | `src/checkout/` | Quote and order; tax is computed at `src/checkout/quote.ts:3`. | Cart | Checkout |

Requirements that shape the design: CART-001 (adding is synchronous) and CHK-001 (tax on the subtotal); the flow is UC-CHK-01 step 2.
