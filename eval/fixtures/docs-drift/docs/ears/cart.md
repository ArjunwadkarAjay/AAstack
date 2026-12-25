# Cart — requirements (EARS)

The shopper's cart: lines, coupon and subtotal.

Domain code `CART` · use cases: [app-flows/cart.md](../app-flows/cart.md) · words: [terms](../terms.md)

| ID | Pattern | Requirement | Rationale | Source | Verified by | Status |
| --- | --- | --- | --- | --- | --- | --- |
| CART-001 | Event-driven | When the shopper adds a product, the cart service shall add one line with the given quantity. | The subtotal is computed from lines. | UC-CART-01 step 2 | tests/cart.test.ts | Implemented |
| CART-002 | Unwanted behaviour | If the coupon code is unknown, then the cart service shall reject it without changing the subtotal. | Shoppers must not lose or gain money by mistake. | UC-CART-01 step 3 | tests/cart.test.ts | Implemented |
| CART-003 | Ubiquitous | The cart service shall keep the subtotal in whole cents. | Payments are charged in cents. | UC-CART-01 step 4 | tests/cart.test.ts | Implemented |
