# Embedded code diffs vs LLD + PDL: a strict evaluation

CodeAtlas proposals (`codeatlas.proposal/v1`) carry the code of every change: a unified diff, a before / after pair or
the new text. aastack proposals carry intent, a plan, signatures, contracts, PDL and tests, and no code. This page
weighs the two honestly, with measurements you can reproduce with `tests/measure.sh` and
`eval/aspects/propose.sh`. Background and sources: RESEARCH.md §5.

## What embedded code costs

1. **Duplication.** The code in the proposal *is* the implementation. It is reviewed once in the proposal and again in
   the pull request, and any fix made while implementing makes the proposal wrong.
2. **Staleness.** A diff is anchored to lines of a base text. Measured on the fixture (`tests/measure.sh`): after an
   unrelated commit to `src/lib/pricing.ts`, the CodeAtlas diff for `quote()` no longer applies (`git apply --check`)
   in 3 of 4 cases. The PDL proposal stays valid in all 4, because it names graph ids, not lines.

   | Commit on pricing.ts | CodeAtlas diff applies | PDL proposal valid |
   |---|---|---|
   | none | yes | yes |
   | TAX_RATE 0.2 → 0.25 (context line) | no | yes |
   | doc comment above `quote()` | no | yes |
   | `demo()` renamed (trailing context) | no | yes |
   | comment at the top of the file | yes | yes |

   CodeAtlas ADR 0026 accepts this: stale diffs "must be regenerated or handed to the AI".
3. **Tokens at the wrong time.** Code is the longest and costliest part to write and to read, and it is written before
   anyone has agreed on the design. Each revision of the proposal re-pays it. A rejected proposal wastes it.
4. **The wrong level for review.** A design review judges interfaces, contracts, dependencies and impact. A diff buries
   them in syntax.
5. **Two sources of truth inside one file.** CodeAtlas declares edges as separate changes (7 of the 15 changes in the
   example only say "A calls B") next to code that may or may not call B. In aastack the `CALL` in the PDL *is* the
   edge, and propose-check verifies it in the code.

## What embedded code buys

1. **Deterministic Apply** (ADR 0026): what was approved is byte for byte what lands; no second generation step.
2. **Exactness for mechanical edits**: a rename across 200 call sites, a regex, a SQL constant.
3. **About the same total on a single, accepted round.** Being fair: if the first proposal is accepted as is, CodeAtlas
   writes the code once (in the proposal) and aastack writes it once (after the proposal). The totals are close; see
   the numbers below.

## What PDL costs

- **No deterministic Apply.** Someone, usually an agent, writes the code from the design, and may deviate.
  Mitigation: propose-check (structure: nodes, edges, spans, unplanned work) and `plan.tests` (behaviour).
- **Structural, not semantic, verification.** propose-check sees that `applyCoupon` calls `roundCents`, not that it
  returns the smaller of discount and subtotal. That is the job of the tests and of `lld.ensures`.
- **Ambiguity.** Plain-language steps can be read two ways. Mitigation: contracts, given / when / then tests, review.
- **PDL can turn into code in disguise.** Mitigation: the linter warns on code syntax, depth over 4 and more than 25
  lines a change.
- **Graph limits.** Calls are resolved by name with confidence tiers; dynamic dispatch can make a planned call
  *unverified* or a change *partial* by mistake. These are reported, never hidden.
- **Drift is not detected.** If someone else changes `quote()` between `base.rev` and the implementation, the
  proposal still validates. (Known gap: compare the mentioned nodes at `base.rev` and HEAD.)

## Measurements (P-0001, coupon codes; `tests/measure.sh`)

Tokens ≈ characters / 4.

| Measure | aastack P-0001 | CodeAtlas equivalent |
|---|---|---|
| Whole file, as written | 6,600 ≈ 1,650 tokens | 8,673 ≈ 2,168 tokens |
| Whole file, minified | 5,622 ≈ 1,405 tokens | 7,791 ≈ 1,947 tokens (−28% for aastack) |
| Header, intent and plan | 2,617 | 1,874 (aastack carries more: EARS links, given/when/then, mitigations) |
| `changes[]` | 2,995 ≈ 748 tokens, 8 changes | 5,907 ≈ 1,476 tokens, 15 changes (−49%) |
| Embedded code | 0 | 2,105 characters, 50 lines ≈ 542 tokens: 27% of the file |
| Edge-only changes | 0 (implied by CALL / NEW / RAISE) | 7 |
| Low-level design | 1,426 characters; PDL 695 characters, 16 lines | — |

The implementation itself (impl-full fixture) is 3 files, +30 / −3 lines, 1,391 characters of added code. The code
embedded in the CodeAtlas proposal is 1.51× that (diff context, before / after).

The eval harness (`eval/aspects/propose.sh`) gives a second view. It adds the `git diff -U3` of each change's file to
the aastack proposal and gets 3,380 tokens against 1,406, a ratio of 2.4×. The same harness scores conformance
correctly on 4 of 4 cases (full, partial, unplanned, nothing done).

**Cost model.** Let P be the proposal without code, C the code, and R the number of review rounds.

- CodeAtlas costs about R × (P + C).
- aastack costs about R × P + C, and nothing is spent on code when a proposal is rejected.

With this example's numbers:

| Case | aastack | CodeAtlas |
|---|---|---|
| One round, accepted | 1,405 + 350 to 730 tokens of code | 1,947 |
| Two rounds | 3,160 to 3,540 | 3,894 |
| Rejected after one round | 1,405 | 1,947 (the 542 code tokens are wasted) |

## Decision

Use **LLD + PDL + contracts + tests + a conformance check**: aastack trades deterministic *apply* for deterministic
*verification*. Code stays where it is the better medium:

- **mechanical changes:** an ast-grep `fix:` rule with tests in aa-structure. A reviewed rule is short, reviewable
  and can be re-run on a moving codebase;
- **exact text:** a tiny snippet in `lld.notes` (a regex, a SQL constant, a wire format);
- **bit-exact approval:** approve the pull request itself. It is already the deterministic artefact.

CodeAtlas proposals remain readable; `propose-import` moves their code to `legacy_code`.

## Threats to validity

- One small example (30 added lines). Both files were written by the same author for this comparison. The CodeAtlas
  one follows its PROPOSAL_FORMAT.md and example, but a CodeAtlas user may write it differently.
- Characters / 4 is a rough proxy for tokens. Code and JSON-escaped strings usually cost more tokens per character
  than prose (from memory, not measured), which would increase the code share.
- `git apply` uses no fuzz. `patch --fuzz` or a three-way merge recovers some stale diffs.
- No study compares PDL proposals with diff proposals in agent workflows. The proposal-first A/B in EVALUATION.md
  (FEA-Bench Lite, FeatBench, SWE-Dev) is how to measure resolve rate and conformance at scale.
