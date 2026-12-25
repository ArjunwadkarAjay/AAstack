---
name: aa-structure
description: Turns plain-language coding standards into tested ast-grep rules and enforces them as repo-wide lint and architecture tests (edit hook, baseline, CI with SARIF or GitHub annotations); also does structural code search instead of grep. Use when someone states a coding rule ("we never use any", "domain code must not import infra", "no console.log", "no empty catch"), asks to add or test a lint or architecture rule, set up ast-grep or sgconfig.yml, baseline existing violations, check changed files, find code by its structure ("find every call to fetch with two arguments"), or see which node kinds a snippet has.
---

# aa-structure: coding standards as ast-grep rules

A standard written in words is enforced by a YAML rule that matches the syntax tree. Each rule carries
its standard in `metadata`, has a test with valid and invalid snippets, and runs in three places: the
edit hook (errors go straight back to the agent), `aastack sg check` (local and CI), and
`docs/standards.md` (generated, for people).

Commands below are `aastack sg <verb>`; without the dispatcher run
`skills/aa-structure/scripts/sg-<verb>.sh` from the repository root.

## Set up once

```bash
aastack sg init --list                         # library packs: hygiene security testing architecture python typescript rust
aastack sg init --with hygiene,security        # sgconfig.yml + .aastack/{rules,rule-tests,utils}; --all for every pack
aastack sg test                                # every rule passes its own tests
aastack sg check --baseline write              # record today's findings in .aastack/baseline.json
aastack sg standards                           # docs/standards.md from the rules
```

Commit `sgconfig.yml`, `.aastack/rules`, `.aastack/rule-tests`, `.aastack/utils`, the baseline and
`docs/standards.md`. Generated output goes to `.aastack/out/` (git-ignored).

## From a standard in words to an enforced rule

1. **Restate the standard** as one checkable sentence and pick the languages it covers. Split vague
   standards ("write clean code") into concrete ones. Decide what is allowed (exceptions, folders).
2. **Find real examples** of code that breaks it and code that follows it:
   ```bash
   aastack sg search -l TypeScript -p 'fetch($$$ARGS)' src
   aastack sg search --kind catch_clause -l TypeScript -C 2
   aastack sg explain -l TypeScript 'try { f() } catch (e) {}'   # node kinds and field names
   ```
3. **Scaffold the rule and its test** (new rules start as `warning`):
   ```bash
   aastack sg new-rule --id no-direct-fetch-ts --lang TypeScript \
     --message 'Call HTTP through src/api/client.' \
     --standard 'HTTP calls go through src/api/client; no direct fetch.' \
     --rationale 'One place for auth, retries and tracing.' \
     --pattern 'fetch($$$ARGS)' \
     --valid 'api.get("/users")' --invalid 'fetch("/users")' --invalid 'await fetch(url, opts)'
   ```
   This writes `.aastack/rules/<id>.yml` and `.aastack/rule-tests/<id>-test.yml` and runs the test.
4. **Refine the rule** until it says exactly the standard: `pattern`/`kind`/`regex`, relational rules
   (`inside`, `has`, `follows`, `precedes` with `stopBy`), `all`/`any`/`not`, `constraints` on
   captured `$VARS`, local `utils`, and `files`/`ignores` for exceptions. Cheat sheet:
   [references/rule-writing.md](references/rule-writing.md).
5. **Add test cases** for every edge you thought about (the exception, the near miss, each syntax
   variant) and run `aastack sg test -f '^no-direct-fetch'` until green. A rule whose invalid cases do
   not match fails here, which catches rules that silently match nothing.
6. **Scan the repository**: `aastack sg check --severity warning`. Read the findings: each false
   positive becomes a valid test case and a rule fix.
7. **Baseline what already exists**: `aastack sg check --baseline write`. From now on only new findings
   fail (`--baseline check`). Fix old ones over time and rewrite the baseline.
8. **Promote** the rule to `severity: error` once it is quiet; errors fail CI and are fed back to the
   agent by the edit hook. Regenerate `docs/standards.md` (`aastack sg standards`).
9. **Per-language variants** of one standard are separate files (`no-x-ts`, `no-x-tsx`, `no-x-js`,
   `no-x-py`) with the same `metadata.aa_standard` key. TypeScript, Tsx and JavaScript are three
   grammars: a `.tsx` file is only checked by `language: Tsx` rules.

## Rule metadata convention

```yaml
severity: warning          # error = must fix (hook + CI fail) | warning = should fix | hint = information
message: 'Short, at the finding; $VARS allowed.'
note: 'How to fix it.'
metadata:
  aa_standard: no-direct-fetch     # shared by all language variants of the standard
  standard: 'The standard in plain words (the row in docs/standards.md).'
  rationale: 'Why the team wants it.'
```

## Enforcing

- **Edit hook** (`hooks/hooks.json`, PostToolUse on Edit|Write|MultiEdit → `sg-hook.sh`): scans only the
  edited file, only when the project has `sgconfig.yml`; error findings go to Claude on stderr with exit
  2, warnings stay quiet. `AA_HOOK=off` disables it.
- **Changed files**: `aastack sg check --changed` (against the merge-base with main/master) or
  `--changed origin/main`; `--files a.ts b.ts` for an explicit list.
- **CI**: `aastack sg check --baseline check --format github` (annotations on the PR) or
  `--format sarif > sg.sarif` (GitHub code scanning). `--format json` for tools.
  `aastack sg standards --check` fails when `docs/standards.md` is stale.
- Exit codes of `sg check`: 0 clean, 1 findings at or above `--severity` (default `error`), 2 broken
  configuration. Before scanning it checks for missing rule folders, duplicate rule ids and rules that
  do not load, and names the broken file.

## Structural search instead of grep

Use `aastack sg search` whenever the question is about code shape, not text: it ignores comments,
strings and formatting and understands nesting.

```bash
aastack sg search -l Python -p 'def $F($$$ARGS): $$$BODY' app/        # every function
aastack sg search -l TypeScript -p 'useEffect($FN, [])'              # effects with empty deps
aastack sg search -l Go -p 'if err != nil { return $$$ }' --json     # JSON with captured $VARS
aastack sg search --rule .aastack/rules/security/no-eval-ts.yml       # run one rule
```

Output is `file:line: text` (1-based); `-C N` adds context; no match exits 0 with "no matches".

## Architecture rules vs the code graph

Path-and-import rules ("files in `src/domain/**` must not import `infra` or `ui`") are ast-grep rules
with `files:` globs; the `layer-domain-imports-*` rules in the architecture pack are a template. Use
`aa-graph`'s `graph-check` (`.aastack/layers.json`) when the rule needs resolved imports, aliases,
re-exports, cycles or callers across files. See
[references/architecture-tests.md](references/architecture-tests.md).

## Library

82 rules in 7 packs, each with tests: placeholder comments (`// ... rest of code`, `TODO: implement`),
console/debugger leftovers, empty catch blocks, more than 5 parameters, eval, hardcoded secrets, SQL
built from strings, focused and skipped tests, deep relative imports, layer boundaries, bare except,
mutable default arguments, explicit `any`, `@ts-ignore`, Rust `unwrap()` in libraries. One line per
rule: [references/standards-catalog.md](references/standards-catalog.md). Heuristic rules (secrets,
SQL) see only what is written inline; they complement, not replace, a secret scanner and data-flow
analysis.

## Scripts

| Script | Does |
|---|---|
| `sg-init.sh` | sgconfig.yml, `.aastack/` folders, copies packs (`--with`, `--all`, `--list`, `--force`) |
| `sg-new-rule.sh` | rule + rule-test scaffold, validation, runs the test |
| `sg-test.sh` | `ast-grep test` (snapshots off unless `--snapshots`), warns about untested rules |
| `sg-check.sh` | validated scan; `--changed`, `--files`, `--baseline write|check`, `--format`, `--severity` |
| `sg-search.sh` | structural search (`-p`, `--kind`, `--rule`, `--inline-rule`, `--json`, `-C`) |
| `sg-explain.sh` | syntax tree of a snippet (`--mode ast|cst|pattern|sexp`) |
| `sg-standards.sh` | `docs/standards.md` from rule metadata; `--check` for CI |
| `sg-hook.sh` | the PostToolUse edit hook |

Tests: `skills/aa-structure/tests/run.sh`.
