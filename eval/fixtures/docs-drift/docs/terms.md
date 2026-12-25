# Terms — Shop

The words this codebase uses, for people and for coding agents.

## Domains

| Domain | Code | Description | Modules | EARS | App flows | Metadata |
| --- | --- | --- | --- | --- | --- | --- |
| Cart | CART | The shopper's cart: lines, coupon and subtotal. | src/cart/** | [ears/cart.md](ears/cart.md) | [app-flows/cart.md](app-flows/cart.md) | owner=team-shop; status=active |

## Terms

| Term | Definition | Domain(s) | Aliases / not to be confused with | Code reference |
| --- | --- | --- | --- | --- |
| Line | One product and its quantity in a cart. | Cart | item; not an order line | `src/cart/cart.ts::Line` |
| Coupon | A code that takes a percentage off the subtotal. | Cart | discount code | `src/cart/cart.ts::Cart.applyDiscount` |
