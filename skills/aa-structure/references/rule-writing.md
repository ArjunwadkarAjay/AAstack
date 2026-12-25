# Writing ast-grep rules: cheat sheet

Checked against ast-grep 0.51. Full reference: https://ast-grep.github.io/reference/rule.html

## Rule file

```yaml
id: no-direct-fetch-ts          # unique across ALL rule files of the repo
language: TypeScript            # one language per rule; TypeScript, Tsx and JavaScript are separate grammars
severity: warning               # error | warning | info | hint | off  (the edit hook feeds back only error)
message: 'Call $FN through the api client.'   # $VARS captured by the rule are filled in
note: 'How to fix it, shown under the message.'
url: https://wiki.example/standards#http      # optional
metadata:                       # free-form; AAstack reads these three keys
  aa_standard: no-direct-fetch  # same key on every per-language variant of one standard
  standard: 'HTTP calls go through src/api/client.'   # the standard in plain words -> docs/standards.md
  rationale: 'One place for auth, retries and tracing.'
files: ['src/**']               # only these paths (globs relative to the sgconfig.yml folder)
ignores: ['**/*.test.ts']       # never these
rule:                           # what to find (below)
  pattern: fetch($$$ARGS)
constraints:                    # extra conditions on captured $VARS
  FN: { regex: '^(fetch|axios)$' }
utils:                          # local helper rules, used with matches: name
  is-literal: { any: [{ kind: string }, { kind: number }] }
transform: {}                   # derive new vars for fix (substring, replace, convert case)
fix: 'api.request($$$ARGS)'     # optional autofix; applied with `ast-grep scan -U`
```

Quote `message`, `note`, `standard` and `rationale` with single quotes (`''` for a literal quote): a
plain YAML value breaks on `: ` or ` #`. Several rules can share one file, separated by `---`.

## Atomic rules

| Key | Matches | Example |
|---|---|---|
| `pattern` | code with the same syntax tree; `$X` one node, `$$$X` zero or more, `$_` anything not captured | `console.log($$$)` |
| `pattern: {context, selector}` | a fragment that only parses inside a context | `{context: 'class A { $F = 1 }', selector: public_field_definition}` |
| `kind` | a node kind (names come from the grammar; see "Finding node kinds") | `kind: catch_clause` |
| `regex` | the node's whole text, Rust regex syntax, matched anywhere (anchor with `^`/`$`; `(?i)` for case) | `regex: '^any$'` |
| `nthChild` | position among named siblings, 1-based; `{position: 6, ofRule: {...}}` counts only matching siblings | `nthChild: 6` |
| `range` | an exact source range (tooling) | |

A rule needs at least one positive matcher that fixes the node kinds (`pattern` or `kind`): a bare
`regex` or a `not:` alone is rejected ("Rule must specify a set of AST kinds" / "must have one
positive matcher").

## Relational rules

`inside`, `has`, `follows`, `precedes` take a rule plus:

- `stopBy: neighbor` (default: only the direct parent / child / adjacent sibling), `end` (search all the
  way), or a rule (stop at the first node that matches it).
- `field: name` — the related node must sit in that field (`has: {field: body, regex: '^\{\s*\}$'}`).

```yaml
rule:
  pattern: $X.unwrap()
  not:
    inside: { kind: function_item, stopBy: end, follows: { kind: attribute_item, regex: '#\[test' } }
```

## Composite rules

`all: [...]` (every rule; captures are shared), `any: [...]` (at least one), `not: {...}`,
`matches: util-id` (a local `utils:` entry or a global util from `utilDirs`). All keys of one rule
object are combined with AND, so `kind` + `has` + `not` in one mapping is fine.

## Finding node kinds

```bash
aastack sg explain -l TypeScript 'try { f() } catch (e) {}'      # named nodes and field names
aastack sg explain -l Python --mode cst -f snippet.py             # every node, punctuation included
aastack sg explain -l Go --mode pattern 'if $E != nil { $$$ }'    # how a pattern is read
```

Common kinds differ per grammar: comments are `comment` (JS/TS, Python, Go, C#, PHP, Ruby, C/C++),
`line_comment`/`block_comment` (Java, Rust), `line_comment`/`multiline_comment` (Kotlin),
`comment`/`multiline_comment` (Swift). JS class fields are `field_definition` (key field `property`), TS
ones `public_field_definition` (field `name`). Kotlin's `catch_block` has no separate block node.

## Testing a rule

Every rule gets `<testDir>/<id>-test.yml`:

```yaml
id: no-direct-fetch-ts
valid:   ["api.get('/x')"]               # must produce no match
invalid: ["fetch('/x')", "await fetch(url, opts)"]   # must each match
```

`aastack sg test` (= `ast-grep test --skip-snapshot-tests`). Without that flag ast-grep also compares
snapshots and fails ("No baseline found", exit 4) until you run `ast-grep test -U`. `files`/`ignores`
are not applied to test snippets. Test code is parsed as a whole file: PHP needs `<?php`, Java and C#
need a class around statements.

## Pitfalls seen in practice

- `ast-grep run` exits 1 when nothing matches; `ast-grep scan` exits 1 when an `error` finding exists.
  `aastack sg search` and `sg check` turn these into normal results.
- One invalid `kind` anywhere makes the whole config fail (exit 8, "Rule contains invalid kind
  matcher"), so no rule runs. `sg check` validates first and names the broken file.
- Duplicate ids across rule files fail the config with exit 8 ("Duplicate rule id"). The exit code is
  easy to lose in `ast-grep scan --json | jq` without `set -o pipefail`, which then looks like a clean
  scan; `--inline-rules` does not check duplicates at all and duplicate test ids run twice. `sg check`
  checks ids itself.
- A folder listed in `ruleDirs`, `utilDirs` or `testConfigs` that does not exist fails the config
  (exit 6). Keep a `.gitkeep` in empty folders; `sg init` does.
- JSON output lines and columns are 0-based; `sg check`/`sg search` print 1-based.
- `ast-grep test` with an empty test folder fails ("No test cases were run").
- Hidden folders (like `.aastack/`) are skipped by `scan .`; explicit file paths are scanned even when
  git-ignored.
- `--debug-query` prints the tree on stderr; a snippet with several statements prints the tree and then
  errors with "Multiple AST nodes" (fine for exploring, not as a pattern).
