---
name: aa-docs
description: Keeps two levels of documentation for a codebase and checks them in CI for drift. Level 1 is doc comments on exported symbols in any of the 27 languages ast-grep parses, with coverage measured from the code graph. Level 2 is the intent docs in docs/. These are terms.md (domains, their codes, and the words), the C4 context and container pages, techstack.md and architecture.md, Cockburn use cases and EARS requirements for each domain, ADRs, and a generated requirement-to-test matrix in testcases.md. Use it when the user asks to "document the code", "write or update the docs", "add a domain", "write requirements" or "EARS", "write a use case" or "app flow", "draw the C4 diagram", "architecture docs", "record a decision" or "ADR", "traceability matrix", "which requirements have no tests", "docs coverage", "check the docs" or "docs drift". Also use it before finishing a change that alters behaviour described in docs/.
---

# aa-docs: two-level docs that cannot drift silently

Code shows *how* a system works. These docs record what the code cannot say: *why* it exists, *what* it must do, and *who* it is for. `aastack docs check` keeps them honest by failing CI when the docs and the code disagree.

## Policy: few docs, read on demand, always checked

- **Long or generated context hurts agents.** Gloaguen et al. (*Evaluating AGENTS.md*, arXiv 2602.11988, 2026) studied repository context files. Compared with no context file, these files tended to *lower* agents' task success and raised inference cost by more than 20%. Files written by an LLM hurt; files written by developers helped only slightly. So:
  - never generate docs wholesale, and never paste them into a prompt or a context file;
  - open only what the task needs: the domain's row in `terms.md`, then `ears/<domain>.md`, then `app-flows/<domain>.md`;
  - keep pages short and link to code instead of copying it.
- **Wrong docs are worse than missing docs.** Macke & Doyle (Findings of NAACL 2024) found that incorrect documentation greatly hindered LLM code understanding, while missing or incomplete documentation had no significant effect. So:
  - `docs-check` runs in CI (`aastack ci`) and fails on drift;
  - when a fact is unsure, delete it or mark it `TODO`; never guess;
  - when you change behaviour, update the EARS row and the use case in the same change.
- **Traceability pays.** Mäder & Egyed (EMSE 2015): developers with requirement-to-code traces were 24% faster and produced 50% more correct solutions. Stable ids such as `CART-001` and `UC-CART-01` link requirements, use cases, tests and proposals.

## Layout

```text
docs/
  README.md            index of the pages (optional)
  terms.md             Domains table (name, CODE, files) + Terms table (the words)  ← start here
  c4-l1-context.md     C4 level 1: system context  (Mermaid flowchart + legend + element table)
  c4-l2-containers.md  C4 level 2: containers      (Mermaid flowchart + legend + element table)
  techstack.md         languages, manifests, frameworks, tooling (snapshot; manifests are the truth)
  architecture.md      module map, dependency rules, cross-cutting concerns, links to ADRs
  testcases.md         test strategy + GENERATED matrix between <!-- aa:trace:start/end -->
  adr/NNNN-title.md    architecture decision records (Nygard)
  app-flows/<slug>.md  Cockburn fully dressed use cases UC-<CODE>-NN, with code citations
  ears/<slug>.md       EARS requirements <CODE>-NNN: | ID | Pattern | Requirement | Rationale | Source | Verified by | Status |
```

`terms.md` has two tables. Column names must match these; extra columns are allowed.

| Domain | Code | Description | Modules | EARS | App flows | Metadata |
| --- | --- | --- | --- | --- | --- | --- |
| Cart | CART | Holds the products a shopper wants to buy. | `src/cart/**` | [ears/cart.md](ears/cart.md) | [app-flows/cart.md](app-flows/cart.md) | owner=team-shop; status=active |

| Term | Definition | Domain(s) | Aliases / not to be confused with | Code reference |
| --- | --- | --- | --- | --- |
| Line | One product in the cart with a quantity and a unit price. | Cart | item; not an order line | `src/cart/cart.ts::Line` |

The **Code** is 2 to 5 upper-case letters or digits and starts with a letter. It prefixes every id in the domain: requirements are `CART-001` and use cases are `UC-CART-01`. Ids are never reused: set Status to `Withdrawn` instead of deleting a row.

## Commands

| Command | What it does |
| --- | --- |
| `aastack docs init [--system NAME] [--only terms,c4,...] [--force]` | Scaffold `docs/` from `templates/`. Existing pages are kept unless `--force` is given. `techstack.md` gets a language table and a manifest table taken from the repository. |
| `aastack docs add-domain --name N --code C [--desc D] [--modules GLOB] [--meta k=v;...]` | Add a row to the Domains table and create `ears/<slug>.md` and `app-flows/<slug>.md`. Clashing codes, names and slugs are refused. |
| `aastack docs adr --title T [--status S] [--supersedes N]` | Write the next `adr/NNNN-<slug>.md`. |
| `aastack docs check [--format text\|json\|github] [--strict] [--graph F] [--repo NAME=DIR] [--exclude GLOB]` | Run the drift check (rules below). Exits 1 on any error, or on any warning with `--strict`. |
| `aastack docs trace [--check] [--stdout] [--format md\|tsv\|json] [--tests ERE]` | Rebuild the requirement-to-test matrix in `testcases.md`. `--check` exits 1 when the matrix is stale. |
| `aastack docs coverage [--build] [--min PCT] [--list] [--all] [--kinds K,...] [--depth N]` | Level-1 coverage: the share of exported symbols with a doc comment, by language and by directory, read from `.aastack/out/graph.json`. |

All scripts take `--root DIR` (default: the git root) and `--docs DIR` (default: `ROOT/docs`), and print `--help`.

## Workflow

**New repository**
1. Run `aastack docs init`.
2. Fill in the C4 pages and `techstack.md`.
3. Run `aastack docs add-domain` once per business domain.
4. Write the use cases first, then the requirements that come from their steps.
5. Run `aastack docs trace`, then `aastack docs check`.

**Changing behaviour**
1. Find the domain in `terms.md` (Modules column).
2. Edit the EARS row and the use case step that changes.
3. Tag the test with the id: put it in the test name (`it('CART-003 rejects ...')`, `test_cart_003_...`) or in the row's `Verified by`.
4. Run `aastack docs trace` and `aastack docs check`.

**Explaining or reviewing code**
1. Read the `terms.md` row for the domain.
2. Read the one or two use cases involved.
3. Follow their `App logic` citations into the code.

Do not read every page.

## Writing the pages

- **Use cases** (`references/cockburn.md`):
  - start each with a heading `## UC-<CODE>-NN: <active goal>`;
  - fill in all the fully dressed fields;
  - number the main steps (3 to 9 of them);
  - label extensions after the step they branch from (`2a.`, `2a1.`, `*a.`);
  - keep the steps in business language, with code citations in an `App logic:` item under the step.
- **Requirements** (`references/ears.md`):
  - one `shall` per row, in one of these patterns: Ubiquitous, Event-driven `When`, State-driven `While`, Unwanted behaviour `If … then`, Optional feature `Where`, or Complex;
  - Source names the use case step (`UC-CART-01 step 2`);
  - Verified by names the test: a file, `file::test name`, a test name, `file:line`, `manual: <procedure>` or `TBD`.
- **C4** (`references/c4.md`):
  - hand-draw levels 1 and 2 only, as a Mermaid `flowchart`, which GitHub renders without plugins; do not use the experimental `C4Context` syntax;
  - write each label as `"Name · kind: technology"` and each edge label as `"what · protocol"`;
  - add a legend line and an element table.
  - Levels 3 and 4 come from the code graph viewer (`aastack graph`), so they cannot drift.
- **Code citations**, written in backticks:
  - `path::Symbol`, `path::Type.member`, `path:42` or `path:10-20`;
  - `path/` for a folder;
  - `repo:path::Symbol` for another repository (pass `--repo repo=DIR`).
  - Spans that contain `<`, `>` or spaces are treated as placeholders and are not checked. So are spans whose first folder does not exist, such as `and/or`.
- **Level 1** (`references/inline-docs.md`): document every exported symbol in the language's own convention (JSDoc, docstrings, `///`, godoc, ...). Say what a caller needs to know: purpose, inputs and units, errors, side effects. Do not restate the name or the type.

## What docs-check verifies

Each finding is printed as `file:line: error|warning: [rule] message`. Errors fail CI; warnings fail it only with `--strict`. `--format github` writes workflow annotations and `--format json` writes a machine-readable report.

| Area | Errors | Warnings |
| --- | --- | --- |
| terms.md | `terms-missing`, `terms-domains` (no Domains table), `domain-name`, `domain-dup` (code, name or file), `domain-code`, `domain-file` (EARS or app-flows file missing), `domain-orphan` (file under `ears/` or `app-flows/` with no row) | `domain-none`, `domain-desc`, `domain-modules` (glob matches no file), `domain-meta` (not `key=value`), `terms-table`, `terms-dup`, `terms-domain` |
| EARS | `ears-table`, `ears-id`, `ears-id-code` (wrong prefix), `ears-id-dup`, `ears-pattern`, `ears-text`, `ears-shall` (not exactly one), `ears-shape` (the text does not read as the declared pattern), `verified-missing` (named test not found) | `ears-empty`, `ears-status`, `ears-then`, `ears-weak` (vague words such as *quickly* or *user-friendly*), `ears-source` (no use case), `verified-none`, `verified-manual` |
| Use cases | `uc-field` (a required fully dressed field is missing), `uc-steps`, `uc-ext-step` (extension of a step that does not exist), `uc-id-code`, `uc-id-dup` | `uc-field` (variations, frequency, open issues), `uc-level`, `uc-steps` (more than 9), `uc-none` |
| References | `ref-unknown` (`UC-…` or `<CODE>-NNN` that is not defined), `ref-step` (`UC-CART-01 step 7` that does not exist) | `trace-unknown-id` (a test cites an undefined id) |
| Code | `cite-path`, `cite-line` (outside the file), `cite-symbol` (not in the file), `link-broken` (relative Markdown link) | `cite-symbol-text` (found in the file, but the fresh code graph has no such definition) |
| Pages | `c4-missing`, `c4-fence`, `c4-mermaid` | `c4-syntax`, `c4-legend`, `c4-elements`, `docs-missing`, `todo` (placeholders left, one per page), `trace-markers`, `trace-stale` |

Symbol citations are resolved against `.aastack/out/graph.json` (from `aastack graph build`) when the graph was built at HEAD; otherwise the check falls back to a word search in the file. `docs/proposals/**` is never checked, because proposals describe code that does not exist yet.

## Traceability

`docs-trace` reads every EARS row and every test file. It finds tests through the paths in `Verified by` and through id tags in test sources, matched case-insensitively as `CART-001` or `cart_001`. It then writes one row per requirement:

| Requirement | Domain | Tests | Status |
| --- | --- | --- | --- |
| [CART-002](ears/cart.md) | Cart | `tests/cart.test.ts::keeps the subtotal` | tested |

The status is one of these:

| Status | Meaning |
| --- | --- |
| `tested` | a test was found |
| `manual` | only a manual procedure verifies it |
| `untested` | no test was found |
| `broken` | a named test does not exist |
| `draft` | the row still has TODO |
| `withdrawn` | the row is withdrawn |

Tests that cite unknown ids are listed below the table. Only the text between the markers is rewritten. See `references/traceability.md`.

## Files

- `scripts/docs-*.sh`: the commands (bash 3.2+, POSIX awk, jq).
- `lib/docs-common.sh`: shared loading and resolving code.
- `lib/*.awk`: one checker per page kind.
- `templates/`: the page templates. Placeholders are written `{{KEY}}`.
- `references/`:
  - `inline-docs.md`: the 27 languages, with examples;
  - `ears.md`: the patterns, anti-patterns and the exact checks;
  - `cockburn.md`: the template and the field rules;
  - `c4.md`: the diagram conventions;
  - `traceability.md`: how tests are found.
- `tests/run.sh`: self-contained tests (a good tree, a bad tree, init, add-domain, adr, trace and coverage).
