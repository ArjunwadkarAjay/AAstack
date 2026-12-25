---
name: aa-propose
description: Write, validate, review and verify change proposals as design (intent, plan, signatures, contracts, PDL pseudocode, tests) against code-graph ids, without code diffs. Use before multi-file, cross-module, public-API or requirement-changing work; check the implementation against the proposal afterwards with propose-check.
---

# aa-propose: design-level change proposals

A proposal says **why** a change is made (EARS requirements, use cases), **how** it is carried out (steps, risks,
tests, rollout) and **what** changes in the code graph. For each added or modified node it gives the low-level design:
signature, `requires` / `ensures` / `raises`, and PDL, a short structured pseudocode. It contains **no code**. After
implementation, `propose-check` compares the code with the plan: done, partial, missing, and unplanned work.

Why no code: embedded diffs duplicate the implementation, go stale (3 of 4 unrelated commits broke the example's diff),
are reviewed twice and cost the most tokens. See [references/evaluation.md](references/evaluation.md).

## When to write one

Write a proposal for:
- changes that touch several files or cross a module or layer boundary;
- changes to a public API, a schema, a wire format or a manifest dependency;
- changes that add or change an EARS requirement or a use case;
- anything a reviewer should approve before code is written.

Skip it for:
- one-line fixes, typos, formatting and dependency bumps;
- mechanical rewrites: use an ast-grep fix rule in aa-structure instead;
- exploratory spikes. Write the proposal after the spike, when the design is known.

## Workflow

1. **Localize.** Build the graph and find the nodes the change touches:
   ```bash
   aastack graph build
   ```
   ```bash
   aastack graph query find applyCoupon
   ```
   ```bash
   aastack graph query context src/lib/pricing.ts::quote
   ```
   ```bash
   aastack graph query impact src/lib/pricing.ts::quote
   ```
   Read the EARS rows (`docs/ears/<domain>.md`) and use cases (`docs/app-flows/<domain>.md`) the change serves.
2. **Start the proposal.**
   ```bash
   aastack propose new --title "Coupon codes at checkout" --requirement CART-004 --requirement CART-005
   ```
   This prints `docs/proposals/P-NNNN-<slug>.json`, with `base.rev` set to HEAD.
3. **Fill it in.** Replace every `{{placeholder}}`. Write:
   - `intent`: summary, why, requirements, use cases, non-goals;
   - `plan`: steps, risks with mitigations, given / when / then tests with `verifies`, rollout, open questions;
   - one `changes[]` entry per node, in review order.

   Each added or modified function or method gets `lld.signature`, contracts and `lld.pdl`. Write **no code**. See
   [references/format.md](references/format.md) and [references/pdl.md](references/pdl.md).
4. **Validate** until it has no errors, and no warnings with `--strict`:
   ```bash
   aastack propose validate docs/proposals/P-0001-coupon-codes-at-checkout.json --strict
   ```
5. **Impact.** List the callers, files, tests and EARS requirements that depend on what you modify or remove. Add
   risks and tests for them:
   ```bash
   aastack propose impact docs/proposals/P-0001-coupon-codes-at-checkout.json
   ```
6. **Review.** Set `status` to `review`. Then either:
   - open the graph viewer (`aastack graph serve`) and drop in `graph.json` and the proposal. Review each change
     with A (accept) or X (reject), plus a comment, and save `docs/proposals/<id>.review.json`; or
   - render Markdown for a pull request or an issue:
     ```bash
     aastack propose md docs/proposals/P-0001-coupon-codes-at-checkout.json
     ```
   Revise rejected changes. Set `status` to `accepted` once every change is accepted.
7. **Implement** the accepted design. Follow the PDL: its `CALL` and `NEW` lines are the dependencies you agreed to.
   Write the tests in `plan.tests`.
8. **Check conformance:**
   ```bash
   aastack propose check docs/proposals/P-0001-coupon-codes-at-checkout.json --strict
   ```
   - Fix *missing* and *partial* changes.
   - For each *unplanned* symbol or edge, either revert it, or add it to the proposal and have the addition reviewed.
   - Use `--format md` for the pull request description. Rules: [references/conformance.md](references/conformance.md).
9. **Close.**
   - Set `status` to `implemented`.
   - Add or update the EARS rows, with a "Verified by" entry that names the new tests, and the app-flows steps.
   - Run `aastack docs check`.

   The proposal remains as the design record. Do not keep editing it to follow later code.

## Scripts (`aastack propose <verb>`)

| Verb | Does |
|---|---|
| `new --title T [--requirement ID]... [--use-case UC]... [--id P-NNNN] [--stdout]` | New proposal from `templates/proposal.json`; prints the path |
| `validate FILE [--graph G] [--strict] [--format json]` | Checks the shape, enums, unique seq, step / test / requirement references, graph ids (modify, remove, move and rename need an existing node; add needs a new one with a kind and an existing or earlier-added parent), edges, PDL lint, CALL / NEW targets, and EARS ids in `docs/ears` |
| `impact FILE [--graph G] [--depth N] [--json]` | Reverse closure over calls, instantiates, renders, extends, implements and imports: the dependent symbols, files, tests and EARS requirements |
| `check FILE [--base REV] [--head REV] [--strict] [--format text\|json\|md]` | Conformance of the implementation (base graph from `git archive`, head from the working tree) |
| `md FILE [--review R]` | Markdown with PDL blocks and review decisions |
| `import FILE [--write\|--out F]` | Converts `codeatlas.proposal/v1`; embedded code moves to `legacy_code` with a warning |
| `list [--status S] [--json]` | Proposals with status, change count, review counts |

Also `aastack graph diff BASE.json HEAD.json [--git REV]`: the node and edge diff that `check` uses.

## Rules of thumb

- **Use graph ids** (`src/lib/cart.ts::Cart.applyCoupon`). Add a missing file before its symbols.
- **Choose an `op`:**
  - `add_edge` only for what PDL cannot say: an import, an `extends`, a manifest dependency;
  - `rename` or `move` keeps the identity of a node, and the impact on importers is computed;
  - `modify` a class only when the class itself changes, otherwise its member.
- **PDL:**
  - write in domain language, at most 4 levels deep and at most about 15 lines (25 at most);
  - name every error in `RAISE` and in `lld.raises`;
  - a long PDL means the change should be split or a helper named.
- **Tests:** at least one test per requirement (`verifies`), and one per `ensures` that matters.
- **Code only where code is the better medium:**
  - a mechanical rewrite as an aa-structure fix rule;
  - a tiny exact snippet (regex, SQL) in `lld.notes`.

## Files

- `schema/aastack.proposal.v1.schema.json`, `schema/aastack.review.v1.schema.json` — JSON Schema 2020-12.
- `templates/proposal.json` — what `new` fills in.
- `examples/P-0001-coupon.json` — a complete proposal for the aa-graph TypeScript fixture.
- `examples/codeatlas-proposal.json` — the same change as a CodeAtlas proposal with code (for import and comparison).
- `references/` — format.md, pdl.md, conformance.md, evaluation.md.
- `tests/run.sh` — the end-to-end tests.
- `tests/measure.sh` — the size and staleness measurements.
