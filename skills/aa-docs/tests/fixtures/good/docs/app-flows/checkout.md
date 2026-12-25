# Checkout — app flows

## UC-CHK-01: Place an order

- **Primary actor:** Shopper · **Scope:** Shop · **Level:** User goal
- **Goal in context:** The shopper pays for the cart and gets an order.
- **Stakeholders & interests:** Shopper: pays the right amount once. Business: no double orders.
- **Preconditions:** The cart has at least one line.
- **Minimal guarantees:** No order exists unless the shopper confirmed it.
- **Success guarantees:** An order exists for the cart (`src/checkout/quote.ts::placeOrder`).
- **Trigger:** The shopper presses "Checkout".

**Main success scenario**

1. The shop shows the quote (`src/checkout/quote.ts::quote`).
2. The shopper confirms; the shop places the order.

**Extensions**

- 2a. The shopper submits twice while the payment is pending:
  - 2a1. The shop keeps one order.

**Technology & data variations**

- None.

- **Frequency:** Once per purchase.
- **Open issues:** Partial payments.
