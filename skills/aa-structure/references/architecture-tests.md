# Architecture tests with ast-grep

An architecture test is a rule about where code may depend on what. ast-grep checks it per file, from
the text of import statements; `aa-graph` checks it on the resolved dependency graph.

## When to use which

| Question | Tool |
|---|---|
| "Files under `src/domain/` never import `infra` or `ui`" (path of the importer + text of the import) | ast-grep rule with `files:` (this skill) |
| "No `fetch` outside `src/api/`", "no `process.env` outside `src/config/`" | ast-grep rule with `ignores:` |
| "Layer A may only depend on layers B and C", using resolved imports and aliases | `aastack graph check` with `.aastack/layers.json` |
| "No dependency cycles between packages" | `aastack graph check` (cycles) |
| "Nothing calls `legacy/` any more" (callers across files) | `aastack graph query callers` |

ast-grep is fast and runs in the edit hook, so the agent hears about a violation right after the edit.
It cannot resolve path aliases or re-exports; the graph can, but runs in CI.

## The layer-boundary template

`rules/architecture/layer-domain-imports-{ts,tsx,js,py}.yml`:

```yaml
files:
  - '**/src/domain/**'                    # the layer being protected (the importer)
rule:
  kind: string                            # the import source string
  regex: '(?:^[''"`]|/)(?:infra|ui)(?:/|[''"`]$)'   # the layers it may not reach
  any:
    - inside: { kind: import_statement }
    - inside: { kind: export_statement }
    - inside: { kind: arguments, inside: { kind: call_expression, has: { field: function, regex: '^(?:require|import)$' } } }
```

Adapting it:

1. Rename the id (`layer-<from>-imports-<lang>`) and the `aa_standard` key; keep one file per language.
2. `files:` — the importing layer, e.g. `'**/src/application/**'`. In a monorepo use
   `'packages/*/src/domain/**'`.
3. The regex — the forbidden folders or aliases: `(?:ui|web)`, or an alias such as `@app/ui`.
4. Write `valid`/`invalid` snippets in the rule test (`files:` is not applied in tests, so the snippets
   only show the import shapes).
5. One rule per boundary ("application must not import ui", "ui must not import infra").

Known limits: an import through a barrel file that re-exports infra code is not seen; a folder that
happens to be called `ui` inside the domain is reported (rename it or tighten the regex).

## Other architecture rules worth having

- `no-deep-relative-import` (in the pack): `../../../` usually means a layer is being reached into.
- "Only `src/db/` imports the database driver": a rule matching `import ... from 'pg'` with
  `ignores: ['src/db/**']`.
- "Controllers do not touch the ORM": `files: ['src/controllers/**']` plus a pattern for the ORM calls.
- "No new code in `legacy/`" is a review rule, not an ast-grep rule: use `sg check --changed` with a
  rule whose `files:` is `legacy/**` and whose pattern matches any declaration.
