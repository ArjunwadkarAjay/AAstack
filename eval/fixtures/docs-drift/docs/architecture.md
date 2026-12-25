# Architecture — Shop

The structure and the decisions that the code does not make obvious. Pictures: [C4 level 1](c4-l1-context.md), [C4 level 2](c4-l2-containers.md). Words: [terms](terms.md).

## Key decisions

| Decision | Why | Status | ADR |
| --- | --- | --- | --- |
| Money is kept in whole cents | Floating-point amounts drift when rounded at payment | Accepted | — |

## Module map

| Module | Path | Responsibility | May depend on | Domain(s) |
| --- | --- | --- | --- | --- |
| Cart | `src/cart/` | Lines, coupon and subtotal | nothing | Cart |

## Quality attributes

| Attribute | Scenario (source, stimulus, response, measure) | How the design meets it |
| --- | --- | --- |
| Correctness | A shopper applies a coupon; the subtotal is in whole cents in 100% of cases | Integer arithmetic in `src/cart/cart.ts::Cart.subtotalCents` |

## Constraints

- Payments are charged in cents.

## Cross-cutting concerns

| Concern | Approach | Where in code |
| --- | --- | --- |
| Errors and logging | An unknown coupon returns false | `src/cart/cart.ts::Cart.applyDiscount` |

## Risks and technical debt

- None.
