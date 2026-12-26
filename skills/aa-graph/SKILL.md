---
name: aa-graph
description: Code graph of the repository (directories, files, classes, functions, imports, calls, external packages with PURLs) built with ast-grep, bash and jq, plus architecture checks and a static viewer. Use it to find the code an issue is about before editing (find, context, callers, callees), to see what a change affects before making it (impact, deps, path), to enforce layer rules and catch import cycles in CI (graph-check with .aastack/layers.json), to compare two versions (graph-diff), and to review the graph and design proposals in a browser (graph-serve).
---

# aa-graph: the code graph

`aastack graph build` turns the repository into one JSON file, `.aastack/out/graph.json`. It records
directories and packages, files, symbols (classes, interfaces, functions, methods, fields and module
constants), and the relations `imports`, `calls`, `instantiates`, `renders`, `extends`, `implements` and
`depends_on`. External packages are nodes too, with a PURL. Containment is the `parent` field. It takes seconds,
needs only bash, jq and ast-grep, and is safe to rebuild whenever the code changes (`.aastack/out/` is
git-ignored).

Every edge says how it was resolved (its `confidence`). Read that before you act on an edge. See
"Confidence" below.

## When to use it

1. **Localize before you edit.** Find the files and symbols an issue is about with `find`, `context`, `callers`
   and `callees` before opening files one by one.
   - LocAgent (ACL 2025) indexes a repository as a graph of directories, files, classes and functions with
     contain, import, invoke and inherit edges, which is the same shape as this graph. It reports 92.7% accuracy
     in finding the right file.
   - RepoGraph (ICLR 2025) improved four existing SWE-bench agents by giving them the k-hop neighbourhood of a
     search term. `context` and `callers --depth k` give you that neighbourhood.
   - Agentless (FSE 2025) narrows down in a fixed order: file, then class or function, then the edit location.
     Follow the same order: `find`, then `node` / `context`, then the `file:line` locations.
   - A graph is a cheap first pass, not a substitute for reading the code. Read what it points you to.
2. **Run `impact` before you change anything others use**: a function's signature or behaviour, a class, an
   exported constant, a file's exports. It lists the affected symbols and files, and marks test files, so you
   know what to update and which tests to run.
3. **Run `graph-check` in CI** to keep the architecture you meant: no import cycles, layers that only depend
   in the allowed direction, coupling limits. `aastack ci` runs it when `.aastack/layers.json` exists.
4. **Review proposals in the viewer.** `aastack graph serve` opens the graph with the `docs/proposals/*.json`
   design proposals (aa-propose) drawn over it.

## Commands

```bash
aastack graph build                          # (re)build .aastack/out/graph.json; --help for options
aastack graph query find quote               # where is it? ranked: exact name, prefix, substring, path
aastack graph query context quote            # compact summary for a prompt (--budget 40 lines)
aastack graph query outline src/lib/cart.ts  # skeleton of a file: imports, symbols, exact lines, signatures
aastack graph query overview src/lib         # what a dir/file/class holds, relations inside, deps in and out
aastack graph query node src/lib/cart.ts::Cart   # every field, children, edges by relation
aastack graph query callers roundCents --depth 2  # who calls / instantiates / renders it (tree)
aastack graph query callees quote            # what it calls
aastack graph query impact roundCents        # what a change can break: symbols, files, tests (depth 3)
aastack graph query changes                  # the same for your git diff (vs HEAD; `changes main` for a branch)
aastack graph query view Cart quote          # a slice of the graph as Mermaid (--format text, --level file)
aastack graph query view --changed           # the changed symbols and their neighbours as Mermaid
aastack graph query deps src/lib/cart.ts     # imports in and out, external modules, declared dependencies
aastack graph query path Summary roundCents  # shortest dependency path between two nodes
aastack graph query stats                    # size, edge confidence, top fan-in / fan-out
aastack graph query externals --eco npm      # third-party modules, their users, declared-but-unused
aastack graph query orphans                  # unreferenced symbols and files (a heuristic)
aastack graph check                          # cycles, layers, coupling; exit 1 on violations
aastack graph diff base.json .aastack/out/graph.json --git HEAD~1 --format text
aastack graph serve                          # http://127.0.0.1:8765/...index.html?graph=...&proposals=...
```

- Name a node by id (`src/lib/cart.ts::Cart.add`), by partial path (`cart.ts::Cart.add`, `lib/cart.ts`) or by
  bare name (`add`). A bare name that matches several nodes exits 2 and prints the candidates: pick one id.
- `--json` (before the command) prints JSON for scripts; `--graph FILE` reads another graph; `--rebuild`
  rebuilds first. A missing graph is built on first use.
- Exit status: 0 ok, 1 not found / no path / error, 2 ambiguous name.
- Run any script with `--help` for every option. The scripts are `skills/aa-graph/scripts/graph-<verb>.sh`.

To explain code or a change to someone with a diagram, follow the aa-explain skill: it uses `view`,
`overview`, `outline` and `changes`.

## Localize, change, check

1. `find` the names in the issue: identifiers, error messages and type names. Use `--kind class`
   or `--kind function` and `--lang` to cut the list.
2. `context <best hit>` for its signature, location, members, callers and callees in a few lines. `node` gives
   the full record. `overview <dir|file>` shows what a module holds and how its parts relate.
   `outline <file>` lists a file's imports and symbols with exact line ranges: read those ranges,
   not the whole file.
3. Walk outward with `callers` / `callees`, and `deps` for a file. `path A B` explains how two places connect.
4. Read the code at the printed `file:line` locations. Confirm guessed edges (see below) before relying on them.
5. Before editing, run `impact <symbol>`. Every listed file is a place the change can reach. The `[test]` files
   are the tests to run. After editing, `changes` does the same from your git diff.
6. After editing, rebuild, run `aastack graph check`, and use `aastack graph diff` to see which symbols and
   relations your change added, removed or modified.

## Confidence: how much to trust an edge

| Tier | How the target was found | Use it for |
|---|---|---|
| `local` | Same file, or a `this` / `self` member of the enclosing class | Anything |
| `import` | Through an import of the calling file (named, namespace or include) | Anything |
| `resolved` | An import path resolved to a file of the repository | Anything |
| `external` | The name is bound to an import of a third-party module | Anything |
| `manifest` | A dependency declared in a manifest (`depends_on`) | Anything |
| `scoped` | Same directory or package, no import needed (Go, Java, C#, Rust, ...): **a guess** | Navigation, impact |
| `unique` | The only definition with that name in the repository: **a guess** | Navigation, impact |
| `ambiguous` | 2 or 3 definitions share the name; one edge to each: **a guess** | Impact only |

`scoped`, `unique` and `ambiguous` are name-based guesses. The graph resolves names, not types. A call
`x.save()` with an unknown type of `x` is matched by the name `save`. Before you delete, rename or refactor on
the strength of a guessed edge, confirm it:

- with structural search: `aastack sg search` (aa-structure), or plain ast-grep, e.g.
  `ast-grep run -l ts -p 'roundCents($$$)'` **and** `-p '$X.roundCents($$$)'` (namespace and member calls);
- or by reading the caller at the edge's `line`.

Impact analysis over-approximates on purpose: an extra `ambiguous` edge costs a look, a missing one costs a bug.
`stats` shows the share of guessed edges and of unresolved references. A high unresolved share means the graph
is weak for that code, so lean on search and reading instead.

## Architecture checks

`aastack graph check` (`graph-check.sh`) reports:

- **import cycles** between files, directories and packages (Tarjan's algorithm; the shortest cycle is printed);
- **layer violations** from `.aastack/layers.json`: `deny` and `allow` between layers, `denyExternal` and
  `allowExternal` packages, and an `order` in which each layer may only depend on the layers after it;
- **coupling**: `--max-fan-out N`, `--max-fan-in N`, and `--max-unresolved 20%` (share of unresolved imports).

```json
{
  "layers": [
    {"name": "ui",     "paths": ["src/ui/**"]},
    {"name": "domain", "paths": ["src/domain/**"]},
    {"name": "infra",  "paths": ["src/infra/**"]}
  ],
  "order": ["ui", "domain", "infra"],
  "rules": [{"from": "domain", "deny": ["ui"], "denyExternal": ["pkg:npm/express"]}],
  "limits": {"maxFanOut": 25},
  "failOn": ["cycles", "layers"]
}
```

- `--format github` prints `::error file=F,line=L::message` annotations for GitHub Actions; `--format json` prints
  an `aastack.graph-check/v1` report.
- Violations outside `--fail-on` / `failOn` are printed as warnings and do not fail the run.
- Exit 1 when a failing violation exists.
- Full reference: [references/architecture-checks.md](references/architecture-checks.md).

## Viewer and proposals

`aastack graph serve [--port 8765] [--root DIR]` serves the repository on 127.0.0.1 and prints the viewer URL:

```
http://127.0.0.1:8765/<viewer>/index.html?graph=/.aastack/out/graph.json&proposals=/docs/proposals/P-0001.json,...
```

- `--background` starts the server in the background and records its PID in `.aastack/out/serve.pid`;
  `--stop` stops that server.
- When AAstack is installed outside the repository (as a plugin), the viewer is copied to
  `.aastack/out/viewer/` so that one server can serve both.
- It uses `python3 -m http.server`, else ruby, php or busybox.

## Languages

Extraction rules are ast-grep YAML "packs" in `skills/aa-graph/packs/<lang>.yml`. A repository can add or
override rules in `.aastack/graph-packs/`. Which constructs each language supports, and how well, is in
[references/languages.md](references/languages.md).

## Limitations

- **No type inference.** Method calls on values of unknown type are matched by name: `unique` or `ambiguous`,
  or unresolved when more than 3 definitions share the name.
- **Dynamic dispatch.** A call through an interface or base class links to that method, not to each override.
  Find the implementations with `impact <Interface> --relations implements,extends --depth 1` (or the
  incoming edges in `node <Interface>`), and the same-named methods with `find <method> --kind method`.
- **Invisible:** reflection, dependency injection, imports built from strings, `eval`, monkey-patching, macros
  and generated code that is not checked in.
- Local variables are not nodes. Re-exports and barrel files are followed only as far as the import resolver
  goes. `orphans` therefore lists candidates, not dead code.
- Name-based guesses are fine for finding your way. For a large rename or move, use the language server or the
  compiler. For a security claim that code is *not* reachable, use a real call-graph or taint tool.

## References

- [references/graph-format.md](references/graph-format.md): the `aastack.graph/v1` schema (nodes, edges, ids,
  confidence, meta).
- [references/queries.md](references/queries.md): query recipes and jq one-liners over `graph.json`.
- [references/architecture-checks.md](references/architecture-checks.md): `layers.json` and `graph-check`.
- [references/languages.md](references/languages.md): per-language support.
