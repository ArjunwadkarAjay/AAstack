# Architecture checks: `graph-check` and `layers.json`

`aastack graph check` (`skills/aa-graph/scripts/graph-check.sh`) tests the code graph against the
architecture you intend, the way unit tests check behaviour. This is the reflexion-model idea (Murphy, Notkin
and Sullivan, FSE 1995), with ArchUnit as the practitioner precedent: declare the layers and the allowed
dependencies, then report every place where the code disagrees.

```bash
aastack graph check                                   # reads .aastack/layers.json when it exists
aastack graph check --format github                   # annotations for GitHub Actions
aastack graph check --max-fan-out 25 --fail-on cycles,layers
aastack ci --format github                            # runs graph-check when .aastack/layers.json exists
```

## What is checked

The checks work on **file-level dependencies**. Every edge whose relation counts (by default `imports`,
`calls`, `instantiates`, `renders`, `extends`, `implements`) is lifted to the files at both ends: a call from
`a.ts::f` to `b.ts::g` is a dependency `a.ts -> b.ts`. Targets can also be package directories (Go, Java and
Kotlin import packages) or external modules (`ext:npm/express`). Dependencies of a file on itself are dropped.
`depends_on` (manifest) edges are not code dependencies and never count.

| Category | Violation |
|---|---|
| `cycles` | Files, directories or packages that import each other in a cycle |
| `layers` | A dependency that breaks a rule of `layers.json` |
| `fan-out` | A file that depends on more than `maxFanOut` distinct files, directories and external modules |
| `fan-in` | A file that more than `maxFanIn` distinct files depend on |
| `unresolved` | The share of import specifiers that resolved to nothing is above `maxUnresolved` |

**Cycles** are found with Tarjan's strongly connected components algorithm, at three levels:

- `file`: file imports file.
- `dir`: the directories that contain the files; `src/a/x.ts -> src/b/y.ts` is `src/a -> src/b`.
- `package`: the nearest enclosing package, a directory with a manifest. This level only runs when the
  repository has packages below the root.

For each group of mutually dependent nodes, the shortest cycle through its alphabetically first member is
printed. A group larger than that cycle is reported as a "cycle group of N". By default only `imports` edges
form cycles: a call cycle between two modules usually also shows up as an import cycle, and call cycles inside
a module are normal recursion.

**Unresolved imports** are not an architecture rule. They measure the graph itself. A high share means
the build misses aliases or path mappings (for example `tsconfig` paths) or generated code, and every other
check sees fewer edges than exist.

`graph-query orphans` is a heuristic and is deliberately not part of `graph-check`: it never fails a build.

## `.aastack/layers.json`

Every key is optional. An empty object `{}` runs the cycle check only.

```json
{
  "layers": [
    {"name": "ui",     "paths": ["src/ui/**", "src/pages/**"]},
    {"name": "domain", "paths": ["src/domain/**"]},
    {"name": "infra",  "paths": "src/infra"}
  ],
  "order": ["ui", "domain", "infra"],
  "rules": [
    {"from": "domain", "deny": ["ui", "infra"], "denyExternal": ["pkg:npm/express", "pkg:npm/@aws-sdk"]},
    {"from": "ui", "allow": ["domain"], "allowExternal": ["pkg:npm/react", "pkg:npm/react-dom"]}
  ],
  "limits": {"maxFanOut": 25, "maxFanIn": 40, "maxUnresolved": 0.2},
  "cycles": {"levels": ["file", "package"], "relations": ["imports"], "ignore": ["src/legacy/**"]},
  "relations": ["imports", "calls", "instantiates", "renders", "extends", "implements"],
  "confidence": ["local", "import", "resolved", "external"],
  "failOn": ["cycles", "layers"]
}
```

### `layers`

`[{name, paths}]`, where `paths` is a glob or a list of globs.

- A file belongs to the **first** layer with a matching glob. Put specific layers before general ones.
- Files that match no layer are not checked by layer rules. A dependency inside one layer is always allowed.
- Globs match repository-relative paths (`src/ui/page.ts`, no leading `./`):

| Glob | Matches |
|---|---|
| `**` | any number of path segments: `src/**/test/*.ts` matches `src/test/a.ts` and `src/a/b/test/a.ts` |
| `*` | any characters within one segment: `src/*/index.ts` |
| `?` | one character within a segment |
| `src/ui/**` | `src/ui` itself and everything below it |
| `src/ui` (no wildcard) | the same as `src/ui/**` |

Directory targets (Go and Java package imports) are matched like files: `pkg/store` belongs to the layer
whose globs match `pkg/store`.

### `rules`

`[{from, deny?, allow?, denyExternal?, allowExternal?}]`. `from` is a layer name. Several rules may name the
same layer; all of them apply.

| Key | A dependency of a `from` file is a violation when |
|---|---|
| `deny: [layers]` | its target is in one of these layers |
| `allow: [layers]` | its target is in another layer that is not listed (same-layer and unlayered targets are fine) |
| `denyExternal: [patterns]` | it uses an external module that matches a pattern |
| `allowExternal: [patterns]` | it uses an external module that matches no pattern |

External patterns are matched against the module's PURL (`pkg:npm/express`), its id (`ext:npm/express`) and
`<ecosystem>/<name>` (`npm/express`), with `%40` read as `@`. Write them in any of the three forms.

- A pattern without wildcards matches the module itself and anything below it: `pkg:npm/@aws-sdk` matches
  `pkg:npm/@aws-sdk/client-s3`, and `pkg:golang/github.com/aws` matches every module under it.
- With wildcards it is a glob: `pkg:npm/@internal/*`.
- Standard-library modules are only in the graph with `graph-build.sh --std`. Match them as `std:node/fs` or
  `node/fs`.

### `order`

Layer names from top to bottom. A layer may depend on the layers **after** it and on itself. A dependency on an
earlier layer is a violation (`[order]`). Layers that are not listed are not constrained by `order`. `order`
and `rules` combine: a dependency can break both.

### `limits`

| Key | Meaning | Flag |
|---|---|---|
| `maxFanOut` | distinct files, directories and external modules one file may depend on | `--max-fan-out N` |
| `maxFanIn` | distinct files that may depend on one file | `--max-fan-in N` |
| `maxUnresolved` | ratio 0 to 1: unresolved import specifiers / (those + import edges) | `--max-unresolved 0.2` or `20%` |

Without a limit, the text report prints the current highest values (`[--]` lines), which are a good starting
point.

### `cycles`

| Key | Default | Meaning |
|---|---|---|
| `levels` | `["file", "dir", "package"]` | which levels to check |
| `relations` | `["imports"]` | which file-level relations form cycles (from those counted by `relations`) |
| `ignore` | `[]` | globs: matching files are left out of cycle detection (known cycles you accept for now) |

### `relations`, `confidence`

`relations` lists the edges that count as dependencies for layers and coupling (flag `--relations`).

`confidence` lists the confidence tiers that count (flag `--confidence`). By default all tiers count. The name-based
guesses `scoped`, `unique` and `ambiguous` can then produce a violation that is not real, for example when two
classes in different layers have a method with the same name. To keep guesses from ever failing a build, count
only `["local", "import", "resolved", "external"]`. The cost is that a real cross-layer call the graph could
only guess goes unreported. Imports are resolved by path, so `imports` edges are never guesses.

### `failOn`

Categories whose violations fail the check (exit 1): any of `cycles`, `layers`, `fan-out`, `fan-in`,
`unresolved`. Default: all of them. Violations in other categories are printed as warnings. `[]` (or
`--fail-on none`) reports without failing.

Command-line flags override the file: `--fail-on`, `--max-fan-out`, `--max-fan-in`, `--max-unresolved`,
`--relations`, `--confidence`. A different file can be given with `--config FILE`.

## Output

**text** (default):

```
graph-check layers @ test: 4 files, 5 file dependencies
[FAIL] cycles: 1 (levels: file, dir, package)
         dir cycle (3 dirs): src/domain -> src/infra -> src/ui -> src/domain
[FAIL] layers: 3 violation(s) (3 layers, 3 rules, order ui > domain > infra)
         src/domain/order.ts:8  [denyExternal] src/domain/order.ts (layer domain) uses pkg:npm/express: denied for layer domain
         src/domain/order.ts:2  [deny] src/domain/order.ts (layer domain) depends on src/infra/db.ts (layer infra): layer domain must not depend on infra
         src/infra/db.ts:1  [order] src/infra/db.ts (layer infra) depends on src/ui/theme.ts (layer ui): layer order is ui > domain > infra; a layer may only depend on layers after it
[--]   fan-out: no limit (highest: src/domain/order.ts 2, src/ui/page.ts 2, src/infra/db.ts 1)
[--]   fan-in: no limit (highest: src/domain/order.ts 1, src/infra/db.ts 1, src/ui/theme.ts 1)
[--]   unresolved imports: 2 of 6 (33.3%), no limit
result: FAILED - 4 failing violation(s): cycles 1, layers 3
```

`[ok]` passed, `[FAIL]` failing violations, `[warn]` violations outside `failOn`, `[--]` not configured. The
`file:line` is the first place where the dependency occurs.

**github** (here with `--fail-on layers`, so the cycle is a warning): one workflow command per violation,
then a summary line:

```
::warning file=src/domain/order.ts,line=2,title=graph-check cycles::dir cycle (3 dirs): src/domain -> src/infra -> src/ui -> src/domain
::error file=src/domain/order.ts,line=8,title=graph-check layers::src/domain/order.ts (layer domain) uses pkg:npm/express: denied for layer domain
...
graph-check: failed (4 violation(s), 3 failing)
```

**json**: an `aastack.graph-check/v1` report:

```json
{
  "format": "aastack.graph-check/v1",
  "graph": {"name": "layers", "rev": "test", "files": 4, "dependencies": 5},
  "ok": false,
  "failOn": ["cycles", "layers", "fan-out", "fan-in", "unresolved"],
  "config": {"layers": 3, "rules": 3, "order": ["ui", "domain", "infra"], "maxFanOut": null, "maxFanIn": null,
             "maxUnresolved": null, "relations": ["imports", "..."], "confidence": null, "cycleLevels": ["file", "dir", "package"]},
  "stats": {"cycles": 1, "layers": 3, "fanOutTop": [{"file": "src/ui/page.ts", "n": 2}],
            "fanInTop": [{"file": "src/infra/db.ts", "n": 1}], "unresolvedImports": 2, "imports": 4, "unresolvedRatio": 0.3333333333333333},
  "violations": [
    {"category": "layers", "rule": "deny", "failing": true, "file": "src/domain/order.ts", "line": 2,
     "from": "src/domain/order.ts", "to": "src/infra/db.ts", "fromLayer": "domain", "toLayer": "infra",
     "message": "src/domain/order.ts (layer domain) depends on src/infra/db.ts (layer infra): ..."}
  ]
}
```

Every violation has `category`, `rule`, `message`, `file`, `line` and `failing`. The other fields depend on the
category:

- cycles: `level`, `members` (the group) and `cycle` (`[a, b, ..., a]`);
- layers: `from`, `to`, `fromLayer` and `toLayer`;
- fan-out, fan-in: `value` and `limit`;
- unresolved: `value`, `limit` and `files` (`[{file, imports}]`, at most 20).

## Exit status

| Code | Meaning |
|---|---|
| 0 | No failing violation (warnings may exist) |
| 1 | At least one failing violation |
| 2 | The check could not run: bad arguments or config, no graph, or not an `aastack.graph/v1` file |

## In CI

```yaml
# .github/workflows/architecture.yml (steps)
- run: aastack graph build --quiet
- run: aastack graph check --format github
```

`aastack ci --format github` does both, and also runs the other AAstack checks.

## Adopting on an existing codebase

1. Write `layers.json` with `"failOn": []` and run `aastack graph check`. Nothing fails yet; you see where
   you stand.
2. Fix what is cheap. Add the known cycles you accept for now to `cycles.ignore`. Narrow `cycles.levels` if
   directory cycles are expected in your layout.
3. Turn on `"failOn": ["cycles", "layers"]`. The build now stops new violations.
4. Add `limits` a little above the current highest values (the `[--]` lines). Lower them as the code
   improves.
5. Record why the layers are what they are in an ADR (`docs/adr/`). `docs/architecture.md` (aa-docs) describes
   the same rules for people.
