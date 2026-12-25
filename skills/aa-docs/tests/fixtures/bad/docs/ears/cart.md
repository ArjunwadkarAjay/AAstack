# Cart — requirements (EARS)

| ID | Pattern | Requirement | Rationale | Source | Verified by | Status |
| --- | --- | --- | --- | --- | --- | --- |
| CART-001 | Event-driven | When the shopper adds a product, the shop shall store it as a line of the cart. | Basis of the quote. | UC-CART-01 step 2 | `tests/cart.test.ts` | Approved |
| CART-001 | Ubiquitous | The shop shall keep lines in the order they were added. | Duplicate id. | UC-CART-01 step 2 | `tests/cart.test.ts` | Approved |
| CART-2 | Ubiquitous | The shop shall show the subtotal. | Bad id format. | UC-CART-01 step 3 | `tests/cart.test.ts` | Approved |
| CHK-010 | Ubiquitous | The shop shall show the item count. | Wrong prefix for this file. | UC-CART-01 step 3 | `tests/cart.test.ts` | Approved |
| CART-004 | Sometimes | The shop shall show prices in cents. | Unknown pattern. | UC-CART-01 step 3 | `tests/cart.test.ts` | Approved |
| CART-005 | Ubiquitous | When the shopper opens the cart, the shop shall show the lines. | Text is event-driven. | UC-CART-01 step 3 | `tests/cart.test.ts` | Approved |
| CART-006 | Event-driven | When the shopper empties the cart, the shop shall remove every line and the shop shall reset the subtotal. | Two requirements in one row. | UC-CART-01 step 3 | `tests/cart.test.ts` | Approved |
| CART-007 | Event-driven | When the shopper saves the cart, the shop shall keep it for 30 days. | The test file does not exist. | UC-CART-01 step 3 | `tests/gone.test.ts` | Approved |
| CART-008 | Unwanted behaviour | If the price service is down, the shop shall show the last known price. | Missing "then". | UC-CART-01 step 3 | `tests/cart.test.ts` | Approved |
| CART-009 | Ubiquitous | The shop shall update the subtotal quickly. | Vague word. | UC-CART-01 step 3 | `tests/cart.test.ts` | Approved |
| CART-010 | Event-driven | When the shopper changes a quantity, the shop shall update the line. | Step 9 does not exist. | UC-CART-01 step 9 | `tests/cart.test.ts` | Approved |
| CART-011 | Event-driven | When the shopper shares the cart, the shop shall create a link. | Unknown use case. | UC-CART-07 | TBD | Proposed |
| CART-012 | Event-driven | When the shopper prints the cart, the shop shall render a printable page. | No source. | — | manual: print preview in staging | Maybe |
