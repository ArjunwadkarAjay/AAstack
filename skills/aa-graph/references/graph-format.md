# Graph format: `aastack.graph/v1`

`graph-build.sh` writes one JSON document, by default `.aastack/out/graph.json`:

```json
{
  "format": "aastack.graph/v1",
  "meta":   { "name": "shop", "root": "/abs/path", "rev": "99d245c", "...": "..." },
  "nodes":  [ { "id": "src/lib/cart.ts::Cart", "kind": "class", "parent": "src/lib/cart.ts", "...": "..." } ],
  "edges":  [ { "from": "src/lib/pricing.ts::quote", "to": "src/lib/cart.ts::Cart.subtotal",
                "relation": "calls", "confidence": "unique", "line": 9, "count": 1 } ]
}
```

Consumers should check `format` and ignore fields they do not know. New fields can be added within `v1`.
Removing or renaming a field, or changing an id scheme, needs a new format version.

## `meta`

| Field | Type | Meaning |
|---|---|---|
| `name` | string | Repository name (directory name of the root) |
| `root` | string | Absolute path of the repository root when built. Node paths are relative to it |
| `rev` | string \| null | Short commit id of `HEAD` |
| `branch` | string \| null | Current branch |
| `dirty` | boolean | Uncommitted changes existed at build time |
| `generatedAt` | string | UTC time, ISO 8601 (`2026-12-25T06:57:32Z`) |
| `generator` | string | `aastack graph-build <version>` |
| `engine` | string | `ast-grep <version>` |
| `elapsedSeconds` | number | Build time |
| `counts` | object | See below |

`meta.counts`:

| Field | Meaning |
|---|---|
| `nodes`, `edges` | Array lengths |
| `files` | Files scanned (every listed file, parsed or not) |
| `symbols` | Symbol nodes (not counting structure, implicit or external nodes) |
| `byKind` | `{kind: count}` over all nodes |
| `byRelation` | `{relation: count}` over all edges |
| `byConfidence` | `{confidence: count}` over all edges |
| `languages` | `{language: files}` |
| `refs` | References found (calls, instantiations, JSX elements) |
| `unresolvedRefs` | References that resolved to nothing. `unresolvedRefs / refs` is the graph's miss rate |

## Node ids

Ids are paths relative to the repository root, with `/` separators. They are stable across builds as long as
names and paths do not change. That is why proposals, `graph-diff` and the viewer refer to nodes by id.

| Id | Node |
|---|---|
| `.` | The repository |
| `src/lib` | A directory, or a package if it holds a manifest |
| `src/lib/cart.ts` | A file |
| `src/lib/cart.ts::Cart` | A top-level symbol of that file |
| `src/lib/cart.ts::Cart.add` | A member; nesting continues with `.` (`Outer.Inner.method`) |
| `@external`, `@std` | Containers for third-party and standard-library modules |
| `ext:<eco>/<package>` | A third-party module; `<eco>` is a PURL type (`npm`, `pypi`, `golang`, `cargo`, `maven`, `gem`, ...) or `url` / `generic` |
| `std:<lang>/<module>` | A standard-library module (only with `graph-build.sh --std`) |

Notes:

- Definitions that share an id (overloads, or a declaration plus its definition) are merged into one node with
  `overloads: N`.
- A method defined outside its type (Go receivers, Rust `impl` blocks in another file) gets the id
  `<its file>::<Type>.<method>`. Its `parent` is the type's node, wherever that type is defined. If the type is not
  in the repository, `parent` is an implicit node `<file>::<Type>` (`kind: "type"`, `implicit: true`).
- Scoped npm packages keep their `@`: `ext:npm/@scope/name`. Their PURL encodes it: `pkg:npm/%40scope/name`.

## Nodes

Containment is the `parent` field only; there are no `contains` edges. The chain is: repo, then directory or
package, then file, then symbol, then member.

**Structure nodes**

| Kind | Fields |
|---|---|
| `repo` | `id: "."`, `name`, `parent: null`; with a root manifest also `packageName`, `ecosystem`, `manifest` |
| `dir` | `id`, `name` (base name), `parent` (parent directory or `.`) |
| `package` | as `dir`, plus `packageName`, `ecosystem` and `manifest` (file name, e.g. `package.json`) |
| `file` | `id` = `path`, `name`, `parent`, `language` (ast-grep language name, e.g. `TypeScript`, `Tsx`, `Python`), `loc` (line count), `unresolvedImports` (array of import specifiers that resolved to nothing; omitted when empty) |

**Symbol nodes**: kinds `class`, `interface`, `struct`, `enum`, `trait`, `impl`, `record`, `object`,
`protocol`, `contract`, `library`, `extension`, `module`, `namespace`, `type`, `function`, `method`, `field`,
`constant`, `variable`. Local variables inside functions are not recorded.

| Field | Type | Meaning |
|---|---|---|
| `id`, `kind`, `name`, `parent` | string | As above; `name` is the bare name (`add`) |
| `path` | string | Defining file |
| `line`, `endLine` | number | 1-based span of the definition |
| `lines` | number | `endLine - line + 1` |
| `language` | string | Language of the file |
| `signature` | string \| absent | The definition's head up to its body, whitespace collapsed, at most 200 characters (`add(sku: string, price: Cents, qty = 1)`) |
| `exported` | boolean | Visible outside its file or module, by the language's rule (`export`, `pub`, capitalised Go name, no leading `_` in Python, not `private`, ...) |
| `doc` | boolean | A doc comment or docstring is attached |
| `overloads` | number \| absent | Present when more than one definition shares the id |
| `externalBases` | string[] \| absent | Base types named in `extends` / `implements` that are not in the repository |
| `implicit` | `true` \| absent | A receiver type with no definition in the repository (no `line`) |

**External nodes**

| Kind | Fields |
|---|---|
| `external` | `@external` / `@std` containers: `id`, `name`, `parent: "."` |
| `module` | `id` (`ext:...` / `std:...`), `name` (package or module name), `parent` (`@external` / `@std`), `ecosystem`, `purl` (absent for `url` and `generic`) |

`kind: "module"` is also used for source-level modules (Ruby, Elixir). Tell external modules apart by the id
prefix `ext:` / `std:`.

## Edges

| Field | Type | Meaning |
|---|---|---|
| `from`, `to` | string | Node ids |
| `relation` | string | See below |
| `confidence` | string | How `to` was resolved; see below |
| `line` | number \| absent | Smallest line in `from`'s file where the relation occurs |
| `count` | number | Occurrences merged into this edge |
| `members` | string[] \| absent | For edges to external modules: member names used (`object`, `string`), at most 20 |
| `version`, `scope` | string \| absent | For `depends_on`: the declared version range, and the scope: `runtime`, `dev`, `peer`, `optional`, or the manifest's own (Maven `test`, `provided`) |

Edges are merged by `(from, to, relation)`, so each such triple appears once.

| Relation | From | To |
|---|---|---|
| `imports` | file | file, directory or package (Go, Java and Kotlin import packages), or external module |
| `calls` | the enclosing symbol, or the file for top-level code | function, method or external module |
| `instantiates` | as `calls` | class-like symbol (`new Cart()`, or a call of a class name) |
| `renders` | as `calls` | component used as a JSX/TSX element (`<Row />`) |
| `extends` | class-like symbol | class-like symbol in the repository |
| `implements` | class-like symbol | interface, trait or protocol in the repository |
| `depends_on` | package directory, or `.` | external module declared in its manifest |

## Confidence

| Tier | Resolution | Name-based guess? |
|---|---|---|
| `local` | Same file, or a `this` / `self` / `super` member of the enclosing class | no |
| `import` | Through an import of `from`'s file (named, namespace, wildcard or include) | no |
| `resolved` | An `imports` edge whose specifier resolved to a file or directory | no |
| `external` | Bound to an import of a third-party (or, with `--std`, standard) module | no |
| `manifest` | A `depends_on` edge from a manifest | no |
| `scoped` | Found in the same directory or package without an import (Go, Java, Kotlin, Scala, C#, Swift, Dart, C, C++, Rust, Elixir) | yes |
| `unique` | The only definition with that name in the repository | yes |
| `ambiguous` | 2 or 3 definitions share the name; there is one edge to each | yes |

References with more than 3 candidates, or none, produce no edge. They are counted in
`meta.counts.unresolvedRefs`.

## Checks

```bash
jq -e '.format == "aastack.graph/v1"' .aastack/out/graph.json
# every edge endpoint is a node
jq -e '(.nodes | map({key: .id, value: true}) | from_entries) as $n | all(.edges[]; $n[.from] and $n[.to])' .aastack/out/graph.json
# every parent is a node
jq -e '(.nodes | map({key: .id, value: true}) | from_entries) as $n | all(.nodes[]; .parent == null or $n[.parent])' .aastack/out/graph.json
```

Related formats: `aastack.graph-check/v1` (graph-check `--format json`, see architecture-checks.md) and
`aastack.graph-diff/v1` (graph-diff).
