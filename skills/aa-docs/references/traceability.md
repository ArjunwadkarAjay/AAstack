# Traceability: requirements ↔ tests in `docs/testcases.md`

`aastack docs trace` links every EARS requirement to the tests that verify it. It writes the result between the markers in `docs/testcases.md`:

```markdown
<!-- aa:trace:start -->
...generated...
<!-- aa:trace:end -->
```

Text outside the markers, such as the test strategy table, is never touched. The matrix is never edited by hand. `docs-check` reports `trace-stale` when the matrix differs from what `docs-trace` would write now. CI catches a requirement or a test that changed without the matrix being refreshed, and `aastack docs trace --check` gives the same answer as an exit code.

## How tests are found

**Test sources.** The test sources are the repository's files (`git ls-files`, tracked and untracked but not ignored) whose path matches this regex. The docs folder and non-source files (Markdown, images, archives) are left out.

```text
(^|/)(test|tests|__tests__|spec|specs|e2e|testing|integration-tests?)/
| [._-](test|tests|spec|specs)\.[A-Za-z0-9]+$
| (^|/)test_[^/]*$
| (Test|Tests|Spec|Specs|IT)\.[A-Za-z0-9]+$
| \.t\.sol$ | \.bats$
```

To override it, pass `--tests '<ERE>'` to `docs-check` and `docs-trace`, or set `DOCS_TEST_RE`.

**Sources of links.** Links between a requirement and its tests come from two places, and both count.

1. **The requirement's `Verified by` cell.** It holds a comma-separated list. Each entry takes one of these forms:

   | Entry | Resolves when |
   | --- | --- |
   | `tests/cart.test.ts` | the file exists; a bare file name is looked up anywhere in the repository |
   | `tests/cart.test.ts::rejects a quantity below one` | the file exists and contains the text after `::` |
   | `tests/test_checkout.py:4` or `...:4-9` | the file exists and has those lines |
   | `rejects a quantity below one` | the text occurs in some test source |
   | `manual: print preview in staging` | always; the status becomes `manual` |
   | `TBD`, `—`, `-`, `none`, `n/a`, empty | never; there is no test yet |

   An entry that does not resolve makes the requirement `broken` and gives a `verified-missing` error.

2. **Id tags in test sources.** A test source that mentions a requirement id is a test of that requirement. Mentions are matched case-insensitively, with `-` or `_` after the code, so the following all count for `CART-001`:
   - `it('CART-001 adds a line', ...)`
   - `def test_cart_001_adds_line():`
   - `@Tag("CART-001")`
   - `// verifies CART-001`

   Only codes defined in `terms.md` are matched. The character before the id may not be a letter, a digit or `-` (so `UC-CART-001` does not count), and the character after it may not be a letter. A tag that names an id which no EARS file defines is listed under the table and reported by `docs-check` as `trace-unknown-id`.

Tagging is the more robust option: the link lives next to the test and survives renames.

## Status of a requirement

| Status | Meaning | docs-check |
| --- | --- | --- |
| `tested` | at least one test found, and no broken entry | — |
| `manual` | only `manual:` entries | `verified-manual` warning |
| `untested` | nothing found | `verified-none` warning |
| `broken` | a `Verified by` entry does not resolve | `verified-missing` error |
| `draft` | the requirement still says TODO | — (counted in the page's `todo` warning) |
| `withdrawn` | Status is Withdrawn, Deprecated or Rejected | — |

## Output

The rows follow the order of the Domains table, then the order of the rows in each EARS file. The output is therefore deterministic and its diffs are reviewable:

```markdown
7 requirements: 6 tested, 1 withdrawn.

| Requirement | Domain | Tests | Status |
| --- | --- | --- | --- |
| [CART-001](ears/cart.md) | Cart | `tests/cart.test.ts` | tested |
```

At most six tests are shown per row, followed by "+N more". Machine-readable output is also available:

- `--format tsv` gives one row per requirement: id, file, line, domain, status, tests;
- `--format json` gives `{requirements: [{id, file, line, domain, status, tests: [...]}], unknownIds: [...]}`;
- `--stdout` prints the generated block without writing it.

## Closing the loop with proposals

An aa-propose proposal names the ids it serves in `intent.requirements`. Its planned tests carry `verifies: [ids]`, so the proposal, its tests and the docs share one vocabulary. After the change lands:

1. tag the tests with those ids;
2. run `aastack docs trace`;
3. check that each requirement reads `tested`.
