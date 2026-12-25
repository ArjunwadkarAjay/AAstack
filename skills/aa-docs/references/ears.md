# EARS requirements: `docs/ears/<domain>.md`

EARS (Easy Approach to Requirements Syntax; Mavin, Wilkinson, Harwood & Novak, IEEE RE 2009) is a small set of sentence patterns from Rolls-Royce. It makes each requirement unambiguous and testable. Each domain has one EARS file, which is a single table:

| ID | Pattern | Requirement | Rationale | Source | Verified by | Status |
| --- | --- | --- | --- | --- | --- | --- |
| CART-003 | Unwanted behaviour | If the shopper enters a quantity below one, then the shop shall reject the line and leave the cart unchanged. | A line with no quantity cannot be priced. | UC-CART-01 step 2a | `tests/cart.test.ts::rejects a quantity below one` | Approved |

## Columns

| Column | Content |
| --- | --- |
| **ID** | `<CODE>-NNN`: the domain code from `terms.md`, a dash and three or more digits. Ids are never reused or renumbered. To retire a requirement, set its Status to `Withdrawn` and keep the row. |
| **Pattern** | One of `Ubiquitous`, `Event-driven`, `State-driven`, `Unwanted behaviour`, `Optional feature` or `Complex`. Case does not matter. `Event driven`, `Event`, `State`, `Unwanted`, `Optional` and the spelling `behavior` are also accepted. |
| **Requirement** | One sentence in the pattern's template, with exactly one `shall`. |
| **Rationale** | Why the requirement exists. The rationale is what lets a later reader delete a requirement safely. |
| **Source** | The use case step it comes from, such as `UC-CART-01 step 2` or `UC-CART-01 ext 2a`. It may also name a regulation, a ticket or a person. |
| **Verified by** | How it is tested; see `traceability.md`. Write `TBD` until a test exists. |
| **Status** | `Draft`, `Proposed`, `Approved`, `Implemented`, `Verified`, `Deprecated` or `Withdrawn` (`Rejected` is also accepted). |

## The patterns

| Pattern | Template | Example |
| --- | --- | --- |
| Ubiquitous | The `<system>` shall `<response>`. | The shop shall show prices in the shopper's currency. |
| Event-driven | When `<trigger>`, the `<system>` shall `<response>`. | When the shopper adds a product, the shop shall store it as a line of the cart. |
| State-driven | While `<state>`, the `<system>` shall `<response>`. | While a payment is pending, the shop shall disable the Pay button. |
| Unwanted behaviour | If `<condition>`, then the `<system>` shall `<response>`. | If the payment provider times out, then the shop shall keep the order unpaid and tell the shopper. |
| Optional feature | Where `<feature is included>`, the `<system>` shall `<response>`. | Where express delivery is offered, the shop shall show the express fee. |
| Complex | A combination, such as While `<state>`, when `<trigger>`, the `<system>` shall `<response>`. | While the cart is locked, when the shopper adds a product, the shop shall reject it. |

Use **Unwanted behaviour** for failures, abuse and out-of-range input: it keeps the happy path and the error handling in separate rows. Use **Complex** only when the requirement really needs two conditions.

## Anti-patterns

| Instead of | Write | Why |
| --- | --- | --- |
| The shop shall store the line and update the subtotal. | Two rows, each with one `shall`. | Each row is tested and traced on its own. |
| The shop should respond quickly. | The shop shall show the quote within 1 s for carts of up to 50 lines. | *Should* and *quickly* cannot be tested. |
| Users can remove lines. | When the shopper removes a line, the shop shall drop it from the cart. | Say who acts and what the system does. |
| The shop shall use Redis for the cart. | Put it in an ADR, and reference the ADR from `techstack.md`. | That is a design decision, not a requirement. |
| When X, the shop shall Y, unless Z. | Two rows: one Event-driven row, and one Unwanted behaviour row for Z. | Hidden exceptions get lost. |
| If X the shop shall Y. | If X, then the shop shall Y. | EARS puts a comma and *then* after the condition. |

## The exact checks (`lib/ears-check.awk`)

The checks run on the requirement text after it is lower-cased, its backticks and asterisks are removed, and its runs of white space are collapsed. Rows whose requirement still contains `TODO` get only the id checks. Rows that are Withdrawn, Deprecated or Rejected get only the id, pattern, empty-text and status checks.

| Rule | Severity | Test |
| --- | --- | --- |
| `ears-id` | error | id matches `^[A-Z][A-Z0-9]*-[0-9][0-9][0-9][0-9]*$` |
| `ears-id-code` | error | id starts with `<CODE>-`, where CODE is the code of the domain whose row links this file |
| `ears-id-dup` | error | id is unique across all EARS files |
| `ears-pattern` | error | Pattern is one of the six patterns, after synonyms are mapped |
| `ears-text` | error | the requirement is not empty |
| `ears-shall` | error | the word `shall` occurs exactly once, counted as a whole word |
| `ears-shape` | error | the pattern detected from the text equals the declared pattern, and the text fits the pattern's regex (both shown below) |
| `ears-then` | warning | Unwanted behaviour (and Complex with an `if` clause) contains `, then ` |
| `ears-weak` | warning | none of these vague words occur: should, may, might, could, etc, and/or, as appropriate, if possible, as needed, user-friendly, easy, easily, quick, quickly, fast, efficient(ly), robust, flexible, adequate, sufficient, normally, usually, typically, seamless(ly), intuitive |
| `ears-source` | warning | Source contains a use case id `UC-<CODE>-<digits>` |
| `ears-status` | warning | Status is present and one of the values above |

The pattern is **detected** from the text as follows:

1. **Complex**, when two or more different keywords from *while*, *when*, *where* and *if* open a clause before the first `shall`. A keyword opens a clause when it starts the text or follows `, ` or `; `.
2. Otherwise, by the first word:
   - `when ` → Event-driven;
   - `while ` → State-driven;
   - `if ` → Unwanted behaviour;
   - `where ` → Optional feature;
   - `the ` → Ubiquitous.
3. Otherwise nothing is detected, and only the regex below applies.

**Fit** regexes, applied to the lower-cased text:

```text
Ubiquitous          ^the [^ ].* shall [^ ]
Event-driven        ^when [^ ].*, .*shall [^ ]
State-driven        ^while [^ ].*, .*shall [^ ]
Unwanted behaviour  ^if [^ ].*, .*shall [^ ]
Optional feature    ^where [^ ].*, .*shall [^ ]
Complex             ^(while|when|where|if) [^ ].*, .*shall [^ ]   and two or more distinct keywords
```

Two consequences of these regexes:

- A ubiquitous requirement starts with "The": write "The shop shall ...", not "Shop shall ...".
- Every conditional pattern needs the comma after its condition.

`docs-check` also checks two kinds of reference:

- every `<CODE>-NNN` mentioned anywhere in `docs/` must be defined in some EARS file (`ref-unknown`);
- every `UC-…` mentioned anywhere in `docs/` must name an existing use case, and the step if one is given (`ref-unknown`, `ref-step`).
