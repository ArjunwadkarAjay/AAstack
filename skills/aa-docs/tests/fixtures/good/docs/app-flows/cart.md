# Cart — app flows

Requirements: [ears/cart.md](../ears/cart.md)

## UC-CART-01: Put a product in the cart

- **Goal in context:** The shopper keeps a product in the cart to buy it later in the session.
- **Scope:** Shop (web app)
- **Level:** User goal
- **Primary actor:** Shopper
- **Stakeholders & interests:**
  - Shopper: sees the right quantity and price.
  - Business: no lines that cannot be priced.
- **Preconditions:** The product is listed.
- **Minimal guarantees:** The cart is unchanged when adding fails.
- **Success guarantees:** The cart holds the line and the subtotal includes it.
- **Trigger:** The shopper presses "Add to cart".

### Main success scenario

1. The shopper chooses a quantity and adds the product.
2. The shop stores the line in the cart.
   - App logic: `src/cart/cart.ts::Cart.add`
3. The shop shows the new subtotal.
   - App logic: `src/cart/cart.ts:9`, `src/cart/cart.ts::Cart.subtotal`

### Extensions

- 2a. The quantity is below one:
  - 2a1. The shop rejects the line and leaves the cart unchanged; the use case ends.

### Technology & data variations

- 1a. The quantity is typed or chosen from a list.

### Related information

- **Frequency:** Many times per session.
- **Requirements:** CART-001, CART-002, CART-003

### Open issues

- None.
