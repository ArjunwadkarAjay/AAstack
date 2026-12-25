# PDL: program design language for proposals

PDL describes how a function or method behaves, at the level a design reviewer judges: the steps, the decisions,
the calls to other parts of the system and the errors. It is structured English, not code. The idea is old (Caine
and Gordon's PDL, 1975; the pseudocode programming process of McConnell's *Code Complete*, from memory) and has fresh evidence behind it:
writing the structure of a program before the program improves generated code (SCoT, self-planning; see
RESEARCH.md §5.4).

PDL lives in `changes[].lld.pdl`, one statement per array item:

```json
"pdl": [
  "SET coupon = CALL src/lib/coupons.ts::findCoupon(code)",
  "IF coupon is missing OR coupon expired before today:",
  "  RAISE InvalidCoupon with the code",
  "SET subtotal = CALL Cart.subtotal()",
  "SET discount = CALL src/lib/money.ts::roundCents(subtotal times coupon.rate)",
  "RETURN the smaller of discount and subtotal"
]
```

## Grammar

```
block      := line+                         each line is one array item
line       := indent (opener | statement)
indent     := ("  ")*                       2 spaces per level; no tabs; the first line is not indented
opener     := "IF " cond ":" | "ELSE IF " cond ":" | "ELSE:" | "FOR EACH " item " IN " collection ":"
            | "WHILE " cond ":" | "TRY:" | "CATCH " error ":" | "FINALLY:"
statement  := "SET " name " = " value
            | "CALL " target "(" args ")"
            | "NEW " target "(" args ")"
            | "RETURN" [" " value]
            | "RAISE " Error [" " detail]
            | "EMIT " Event [" " detail]
            | step                          any other text: a plain-language step
value      := text that may contain "CALL target(args)" and "NEW target(args)"
```

- A line that ends in `:` opens a block. The lines under it are indented by exactly 2 more spaces, and the block is
  not empty.
- `ELSE IF` and `ELSE` follow an `IF` or `ELSE IF` block at the same indentation. `CATCH` and `FINALLY` follow a
  `TRY` or `CATCH` block. A `TRY` has a `CATCH` or a `FINALLY`.
- Keywords are upper case. A lower-case `if` is read as a step and gets a warning.
- `CALL` and `NEW` can appear inside any statement: `SET total = CALL computeTax(sub)`,
  `RETURN NEW Quote(sub, tax)`, `RETURN the label CALL formatCents(total)`.

## Keywords

| Keyword | Meaning | Checked by propose-check |
|---|---|---|
| `SET n = v` | Name an intermediate result. | no |
| `CALL t(args)` | Use another function or method. | a `calls` edge from the change's node to `t` (`instantiates` and `renders` also count) |
| `NEW t(args)` | Create an object of class `t`. | an `instantiates` edge (`calls` also counts) |
| `IF` / `ELSE IF` / `ELSE` | Decide. | no |
| `FOR EACH x IN e`, `WHILE c` | Repeat. | no |
| `TRY` / `CATCH E` / `FINALLY` | Handle failure. | no |
| `RETURN [v]` | Finish with a result. | no |
| `RAISE E [detail]` | Fail with error `E`; list it in `lld.raises`. | allows an `instantiates` edge to `E`; does not require one |
| `EMIT Event [detail]` | Publish an event or message. | no (messaging is not in the AST graph) |

## Targets of CALL and NEW

A target is resolved against the code graph and the nodes the proposal adds, in this order:

1. an exact graph id: `src/lib/money.ts::roundCents`, `src/lib/cart.ts::Cart.subtotal`;
2. an id added by an earlier change of the same proposal;
3. an external id: `ext:npm/zod` matches `ext:npm/zod.object`;
4. `Type.member`, when `Type` starts with an upper-case letter: matches every id ending in `::Type.member`;
5. `receiver.member` with a lower-case receiver (`money.formatCents`, `this.subtotal`): matches by the member name;
6. a bare name (`computeTax`): matches by name.

The result is *resolved* (one id), *ambiguous* (several: write the full id), or *unresolved* (not in the graph and not
added: a typo, a dynamic call, or a library the graph does not model). propose-validate warns about the last two;
propose-check reports unresolved targets as *unverified* instead of failing.

Write the full id when a name is common (`size`, `get`, `run`) or when a node is added by the proposal. A short form is
fine when it is unique.

## Style

- **Domain language, not code.** Write `IF the cart is empty:`, not `IF cart.lines.length === 0:`. Name the
  concept a reviewer recognises; leave the expression to the implementer. propose-validate warns about `;`, `{`, `}`,
  `=>`, `===`, `!==`, `&&`, `||` and `++`.
- **Name calls, not mechanics.** A `CALL` is a design decision: it adds a dependency that reviewers and
  propose-impact can see. A loop index, a temporary string or a cast is not a design decision.
- **Depth of at most 4.** If you need more, the node does too much: name a helper and give it its own change.
- **At most 25 lines a change; aim for about 15.** A longer PDL is code in disguise or a change that should be split.
- **Every error is named.** `RAISE InvalidCoupon` together with `lld.raises`, so tests and callers can rely on it.
- **Contracts beside the PDL.** Preconditions go in `lld.requires`, guarantees in `lld.ensures`. Each guarantee
  should be testable and should appear in `plan.tests`.
- **No placeholders.** `{{...}}` from the template is an error.

## Good and bad

Good: the decisions and dependencies are visible, the mechanics are not.

```
SET sub = CALL Cart.subtotal()
IF a coupon code is given:
  SET discount = CALL Cart.applyCoupon(couponCode)
ELSE:
  SET discount = 0
SET tax = CALL computeTax(sub - discount)
RETURN sub, discount, tax, the total and its label CALL formatCents(total)
```

Bad: this is TypeScript with keywords on top. The reviewer reads syntax, and every line duplicates the
implementation.

```
SET discount = couponCode ? cart.applyCoupon(couponCode) : 0;
SET tax = computeTax(sub - discount);
IF (discount > 0 && tax !== 0) {
RETURN { sub, discount, tax, total: sub - discount + tax };
```

Bad: too vague to review or check. Which function computes the discount? What happens to a bad code?

```
Apply the coupon
Compute the price
RETURN the result
```

Bad structure: what propose-validate reports for each line.

```
IF the code is empty                     IF must end with ':'
   RAISE EmptyCode                       indentation must be a multiple of 2 spaces; the line above does not open a block
TRY:                                     TRY needs a CATCH or FINALLY block
  CALL lookup(code)
FOR EACH line:                           write FOR EACH <item> IN <collection>:
  SET total = total plus the line price
ELSE:                                    ELSE must follow an IF or ELSE IF block at the same indentation
  RETURN nothing
```

## What PDL is not

- Not a programming language: nothing executes it, and nothing generates code from it mechanically.
- Not a complete specification. Tests (`plan.tests`) and contracts (`requires` / `ensures`) pin down behaviour; PDL
  shows the design. propose-check compares structure (nodes, edges, spans), not meaning.
- Not the place for exact text. A regular expression, a SQL statement or a wire format goes in `lld.notes` as a
  tiny snippet, and a mechanical rewrite across many files is an ast-grep fix rule in aa-structure.
