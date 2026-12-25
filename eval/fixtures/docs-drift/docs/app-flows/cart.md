# Cart — app flows

The shopper's cart: lines, coupon and subtotal.

Domain code `CART` · requirements: [ears/cart.md](../ears/cart.md) · words: [terms](../terms.md)

## UC-CART-01: Buy products with a coupon

- **Goal in context:** The shopper wants to collect products and pay less with a coupon code.
- **Scope:** Shop
- **Level:** User goal
- **Primary actor:** Shopper
- **Stakeholders & interests:**
  - Shopper: pays the right amount.
  - Shop owner: coupons are applied only when valid.
- **Preconditions:** The shopper has opened the shop.
- **Minimal guarantees:** The subtotal is never changed by an invalid coupon.
- **Success guarantees:** The cart holds the products and the discounted subtotal.
- **Trigger:** The shopper adds a first product.

### Main success scenario

1. The shopper opens the cart (`src/cart/cart.ts::Cart`).
2. The shopper adds a product with a quantity (`src/cart/cart.ts::Cart.add`).
3. The shopper enters a coupon code and the system applies it (`src/cart/cart.ts::Cart.applyDiscount`).
4. The system shows the subtotal in whole cents (`src/cart/cart.ts:22`).

### Extensions

- 3a. The coupon code is unknown:
  - 3a1. The system says the code is not valid and keeps the subtotal; the flow continues at step 4.

### Technology & data variations

- None.

### Related information

- **Frequency:** Several times per visit.
- **Requirements:** CART-001, CART-002, CART-003

### Open issues

- None.
