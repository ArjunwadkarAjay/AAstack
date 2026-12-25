# Cart — requirements (EARS)

Fixture for the aa-propose tests: copied over the TypeScript fixture of aa-graph.

| ID | Pattern | Requirement | Rationale | Source | Verified by | Status |
| --- | --- | --- | --- | --- | --- | --- |
| CART-001 | Ubiquitous | The shop shall quote the subtotal, the tax and the total of the cart. | Shoppers check the total before paying. | UC-CART-01 step 3 | `src/lib/pricing.test.ts` | Implemented |
| CART-002 | Ubiquitous | The shop shall label the total in the shop currency. | Shoppers read the label, not the cents. | UC-CART-01 step 3 | labels the total | Implemented |
| CART-003 | Unwanted behaviour | If the shopper enters a quantity below one, then the shop shall reject the line. | A line with no quantity cannot be priced. | UC-CART-01 step 2a | `src/lib/cart.test.ts::rejects a quantity below one` | Implemented |
| CART-004 | Event-driven | When the shopper enters a valid coupon code, the shop shall take the coupon's discount off the subtotal before tax. | Marketing runs coupon campaigns. | UC-CART-02 step 2 | TBD | Draft |
| CART-005 | Unwanted behaviour | If the shopper enters an unknown or expired coupon code, then the shop shall reject the code and leave the quote unchanged. | An invalid code must not change the price. | UC-CART-02 step 2a | TBD | Draft |
