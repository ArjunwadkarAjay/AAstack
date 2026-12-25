# Terms — Shop

## Domains

| Domain | Code | Description | Modules | EARS | App flows | Metadata |
| --- | --- | --- | --- | --- | --- | --- |
| Cart | CART | Holds the products a shopper wants to buy. | `src/cart/**` | [ears/cart.md](ears/cart.md) | [app-flows/cart.md](app-flows/cart.md) | owner=team-shop |
| Checkout | CHK | Turns a cart into an order. | `src/checkout/**`, `src/nothing/**` | [ears/checkout.md](ears/checkout.md) | [app-flows/checkout.md](app-flows/checkout.md) | owner team-pay |
| Basket | CART | Same code as Cart. | — | [ears/basket.md](ears/basket.md) | [app-flows/basket.md](app-flows/basket.md) | — |
| Billing | bill | Lower-case code. | — | — | — | — |

## Terms

| Term | Definition | Domain(s) | Aliases / not to be confused with | Code reference |
| --- | --- | --- | --- | --- |
| Line | One product in the cart. | Cart | item | `src/cart/cart.ts::Line` |
| Line | Duplicate entry. | Shipping | — | `src/cart/cart.ts::Basket` |
