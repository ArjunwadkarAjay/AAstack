# Cart — requirements (EARS)

| ID | Pattern | Requirement | Rationale | Source | Verified by | Status |
| --- | --- | --- | --- | --- | --- | --- |
| CART-001 | Event-driven | When the shopper adds a product, the shop shall store it as a line of the cart. | The cart is the basis of the quote. | UC-CART-01 step 2 | `tests/cart.test.ts` | Approved |
| CART-002 | Ubiquitous | The shop shall show the cart subtotal as the sum of quantity times unit price of every line. | Shoppers check the total before paying. | UC-CART-01 step 3 | keeps the subtotal | Implemented |
| CART-003 | Unwanted behaviour | If the shopper enters a quantity below one, then the shop shall reject the line and leave the cart unchanged. | A line with no quantity cannot be priced. | UC-CART-01 step 2a | `tests/cart.test.ts::rejects a quantity below one` | Approved |
| CART-004 | Event-driven | When the shopper removes a line, the shop shall drop it from the cart. | Superseded by the remove flow of the new cart. | UC-CART-01 step 2 | TBD | Withdrawn |
