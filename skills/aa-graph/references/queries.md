# Query recipes

Two ways to ask the graph:

- `aastack graph query <command>` (`graph-query.sh`) for the common questions. It resolves names, follows
  relations transitively and prints trees.
- `jq` over `.aastack/out/graph.json` for anything else. The format is in [graph-format.md](graph-format.md).

Examples use the TypeScript fixture in `skills/aa-graph/tests/fixtures/typescript`.

## Naming a node

| You give | Matches |
|---|---|
| `src/lib/cart.ts::Cart.add` | that id exactly |
| `cart.ts::Cart.add`, `lib/cart.ts` | ids ending in `/` + what you gave |
| `add`, `Cart.add` | symbols with that name, or ids ending in `::` + what you gave |
| `cart.ts`, `lib` | files and directories with that base name |
| `zod`, `pkg:npm/zod` | external modules by name or PURL |

A name that matches several nodes exits 2 and prints the candidates. `find` never fails on ambiguity: it ranks
exact names first, then prefixes, then substrings, then paths.

## Recipes

**Where is the code an issue talks about?**

```bash
aastack graph query find coupon --kind function   # also: --kind class|method|file, --lang Python, --limit 50
aastack graph query context applyCoupon           # signature, location, members, callers, callees in 40 lines
```

**Who calls this, and how sure is that?**

```bash
aastack graph query callers roundCents --depth 1
# callers of src/lib/money.ts::roundCents (depth 1; 3 found)
# 1 src/lib/cart.ts::Cart.subtotal  calls [import]  src/lib/cart.ts:10
# 1 src/lib/money.ts::formatCents  calls [local]  src/lib/money.ts:7
# 1 src/lib/pricing.ts::computeTax  calls [import]  src/lib/pricing.ts:5
```

The number is the depth. Deeper levels are indented under the node they reach.

Callers of a class include its instantiations and the callers of its members. Callers of a file or directory are
the callers of everything inside it.

**What can a change break, and which tests cover it?**

```bash
aastack graph query impact roundCents                     # calls, imports, extends... reversed, depth 3
aastack graph query impact src/lib/money.ts --depth 1     # a file: its importers and the users of its symbols
aastack graph query impact Base --relations extends,implements --depth 1   # subclasses and implementations
aastack graph query --json impact roundCents | jq -r '.tests[]'            # test files to run
aastack graph query --json impact roundCents | jq -r '.files[].file'       # files to review
```

**How do these two places connect?**

```bash
aastack graph query path Summary roundCents
# path src/ui/Summary.tsx::Summary -> src/lib/money.ts::roundCents (3 hop(s))
#   src/ui/Summary.tsx::Summary
#     --calls [import]--> src/lib/pricing.ts::quote
#     --calls [unique]--> src/lib/cart.ts::Cart.subtotal
#     --calls [import]--> src/lib/money.ts::roundCents
```

The `[unique]` hop is a name-based guess: confirm it before relying on the path.

When no dependency path exists, `path` retries with containment steps (`in` / `contains`), so that
"field of a class used by ..." still connects. It exits 1 if there is still no path.

**What does this file or directory depend on, and what depends on it?**

```bash
aastack graph query deps src/lib/cart.ts   # imports, imported by, external modules and members, declared deps
aastack graph query deps src/lib           # the same for everything in a directory or package
```

**Which third-party packages are used, and where?**

```bash
aastack graph query externals --eco npm
aastack graph query --json externals | jq -r '.[] | select(.status != "ok") | "\(.status)  \(.purl // .id)"'
```

`status` is `declared-not-imported` (in the manifest, never imported: a removal candidate or a tool) or
`imported-not-declared` (imported but missing from the nearest manifest: a transitive or undeclared
dependency).

**What looks unused?**

```bash
aastack graph query orphans
```

These are candidates only. Entry points, framework callbacks, reflection, re-exports and dynamic imports are
invisible to the graph. Confirm with search before deleting.

**A compact summary for a prompt**

```bash
aastack graph query context src/lib/cart.ts --budget 20
```

**Size and quality of the graph**

```bash
aastack graph query stats   # nodes, edges, languages, edge confidence, unresolved share, top fan-in/out
```

## Confirming a guessed edge

`scoped`, `unique` and `ambiguous` edges are matched by name. Confirm with structural search: search for the
plain call **and** the member call, because namespace imports and methods look different.

```bash
ast-grep run -l ts -p 'roundCents($$$)' src     # roundCents(...)
ast-grep run -l ts -p '$X.roundCents($$$)' src  # money.roundCents(...), this.roundCents(...)
```

`aastack sg search` (aa-structure) wraps the same search. If the type of `$X` decides which method runs, read the
code.

## JSON output of graph-query

`--json` goes before the command. Each command prints one JSON value:

| Command | Shape |
|---|---|
| `find` | `[{id, kind, location, signature, rank}]` |
| `node` | `{node, children, incoming, outgoing}`; edges grouped by relation |
| `callers`, `callees` | `{target, seeds, direction, depth, items: [{id, relation, confidence, line, via, depth, location}]}` |
| `impact` | `{target, changed, relations, depth, symbols: [{id, depth, via, relation, confidence, file}], files: [{file, test, symbols}], tests: [file]}` |
| `deps` | `{target, kind, scope, package, imports, importedBy, externals, declared}` |
| `path` | `{from, to, via, hops: [{from, to, relation, confidence}]}` |
| `stats` | `{meta, counts, guessedEdges, fanInSymbols, fanOutSymbols, fanInFiles, fanOutFiles}` |
| `externals` | `[{id, name, ecosystem, purl, users, files, relations, members, declared, status}]` |
| `orphans` | `{symbols, files}` |
| `context` | `{id, kind, budget, lines: [string]}` |

## jq one-liners

```bash
G=.aastack/out/graph.json

# a symbol by name, with its location
jq -r --arg n roundCents '.nodes[] | select(.name == $n) | "\(.id)  \(.path):\(.line)"' $G

# direct callers (calls, instantiates, renders) with confidence
jq -r --arg id src/lib/money.ts::roundCents '.edges[]
  | select(.to == $id and (.relation | IN("calls", "instantiates", "renders")))
  | "\(.from)  \(.relation) [\(.confidence)] line \(.line)"' $G

# everything a symbol points to
jq -r --arg id src/lib/pricing.ts::quote '.edges[] | select(.from == $id) | "\(.relation) \(.to) [\(.confidence)]"' $G

# files that import a file
jq -r --arg f src/lib/money.ts '.edges[] | select(.relation == "imports" and .to == $f) | .from' $G

# members of a class
jq -r --arg id src/lib/cart.ts::Cart '.nodes[] | select(.parent == $id) | "\(.kind)  \(.name)  line \(.line)"' $G

# the innermost symbol around file:line (map a stack trace or a diff hunk to a symbol)
jq -r --arg f src/lib/cart.ts --argjson l 10 '[.nodes[]
  | select(.path == $f and .line != null and .line <= $l and .endLine >= $l)] | max_by(.line) | .id' $G

# who uses an external package, and which members
jq -r '.edges[] | select(.to == "ext:npm/zod") | "\(.from)  \(.relation)  \(.members // [] | join(","))"' $G

# guessed edges only: the ones to confirm before a refactor
jq -r '.edges[] | select(.confidence | IN("scoped", "unique", "ambiguous"))
  | "\(.from) -> \(.to)  [\(.confidence)] line \(.line)"' $G

# top 10 symbols by number of callers
jq -r '[.edges[] | select(.relation | IN("calls", "instantiates", "renders")) | select(.to | startswith("ext:") | not)]
  | group_by(.to) | map({id: .[0].to, n: length}) | sort_by(-.n) | .[:10][] | "\(.n)  \(.id)"' $G

# longest functions and methods
jq -r '[.nodes[] | select(.kind | IN("function", "method"))] | sort_by(-.lines) | .[:10][] | "\(.lines)  \(.id)"' $G

# exported symbols without a doc comment
jq -r '.nodes[] | select(.exported == true and .doc == false and (.kind | IN("class", "interface", "function", "method", "type")))
  | "\(.path):\(.line)  \(.id)"' $G

# edges from one directory into another (layer coupling)
jq -r '(.nodes | map({key: .id, value: (.path // .id)}) | from_entries) as $p | .edges[]
  | select(($p[.from] | startswith("src/ui/")) and ($p[.to] | startswith("src/lib/")))
  | "\($p[.from]) -> \($p[.to])  \(.relation)"' $G | sort -u

# imports that resolved to nothing
jq -r '.nodes[] | select(.unresolvedImports) | "\(.id): \(.unresolvedImports | join(", "))"' $G

# declared dependencies, and every PURL (the join key for aa-vapt)
jq -r '.edges[] | select(.relation == "depends_on") | "\(.from)  \(.to)  \(.version)  \(.scope)"' $G
jq -r '.nodes[] | select(.purl) | .purl' $G

# file import graph as Graphviz or Mermaid
jq -r '"digraph imports {", (.edges[] | select(.relation == "imports" and (.to | test("^(ext|std):") | not))
  | "  \"\(.from)\" -> \"\(.to)\";"), "}"' $G | dot -Tsvg > imports.svg
jq -r '"flowchart LR", (.edges[] | select(.relation == "imports" and (.to | test("^(ext|std):") | not))
  | "  \(.from | gsub("[^A-Za-z0-9]"; "_"))[\"\(.from)\"] --> \(.to | gsub("[^A-Za-z0-9]"; "_"))[\"\(.to)\"]")' $G
```

## Comparing two versions

```bash
git worktree add --detach /tmp/aa-base HEAD~1                 # the base version, beside your checkout
aastack graph build /tmp/aa-base --out /tmp/aa-base.json --quiet
git worktree remove /tmp/aa-base
aastack graph build --quiet                                    # the working tree
aastack graph diff /tmp/aa-base.json .aastack/out/graph.json --git HEAD~1 --format text
```

Ids are relative to the root, so graphs built in different directories compare cleanly.

`graph-diff` lists added, removed and changed symbols and edges. With `--git` or `--hunks`, a body edit
counts as a change of the symbol around it. aa-propose uses it to check that an implementation matches its
proposal.
