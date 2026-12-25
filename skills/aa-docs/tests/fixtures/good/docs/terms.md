# Terms — Shop

The words of the shop codebase.

## Domains

| Domain | Code | Description | Modules | EARS | App flows | Metadata |
| --- | --- | --- | --- | --- | --- | --- |
| Cart | CART | Holds the products a shopper wants to buy. | `src/cart/**` | [ears/cart.md](ears/cart.md) | [app-flows/cart.md](app-flows/cart.md) | owner=team-shop; status=active |
| Checkout | CHK | Turns a cart into a priced, placed order. | `src/checkout/**` | [ears/checkout.md](ears/checkout.md) | [app-flows/checkout.md](app-flows/checkout.md) | owner=team-pay |

## Terms

| Term | Definition | Domain(s) | Aliases / not to be confused with | Code reference |
| --- | --- | --- | --- | --- |
| Line | One product in the cart with a quantity and a unit price. | Cart | item; not an order line | `src/cart/cart.ts::Line` |
| Quote | The priced cart before payment: subtotal, tax and total. | Checkout | estimate | `src/checkout/quote.ts::quote` |
