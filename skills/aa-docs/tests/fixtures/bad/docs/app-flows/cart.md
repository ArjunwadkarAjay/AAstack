# Cart — app flows

See [the requirements](../ears/nope.md) and CART-099.

## UC-CART-01: Put a product in the cart

- **Goal in context:** The shopper keeps a product in the cart.
- **Scope:** Shop
- **Level:** Sea of tranquillity
- **Primary actor:** Shopper
- **Stakeholders & interests:** Shopper: right price.
- **Preconditions:** The product is listed.
- **Success guarantees:** The cart holds the line.
- **Trigger:** The shopper presses "Add to cart".

### Main success scenario

1. The shopper adds the product (`src/cart/cart.ts::Cart.remove`).
2. The shop stores the line (`src/cart/cart.ts:999`).
3. The shop shows the subtotal (`src/cart/missing.ts`).

### Extensions

- 5a. The product is gone:
  - 5a1. The shop says so.

### Technology & data variations

- None.

- **Frequency:** Often.
- **Open issues:** None.

## UC-CART-01: Duplicate id

- **Goal in context:** Duplicate.
- **Scope:** Shop
- **Level:** User goal
- **Primary actor:** Shopper
- **Stakeholders & interests:** None.
- **Preconditions:** None.
- **Minimal guarantees:** None.
- **Success guarantees:** None.
- **Trigger:** None.

### Main success scenario

### Extensions

- None.

## UC-CHK-05: Wrong code for this file

- **Goal in context:** Wrong code.
