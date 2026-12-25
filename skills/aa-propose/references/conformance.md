# Conformance: propose-check

`propose-check.sh FILE` answers two questions: did the implementation do what the proposal planned, and did it do
anything else?

## How

1. **Base graph.** `git archive <base>` (default: the proposal's `base.rev`, else HEAD) is unpacked into a temp
   directory and built with graph-build. `--base-graph G` skips this.
2. **Head graph.** The working tree, or `git archive <--head REV>`. `--head-graph G` skips this.
3. **Hunks.** `git diff -U0 <base> [<head>]` relative to the root.
4. **graph-diff** compares the two graphs. A node has *changed* when its kind, parent or signature differ, when its line
   count differs (span), or when a hunk overlaps its lines (head lines for added text, base lines for removed text).
   A pure line shift is not a change.
5. Every change of the proposal gets a status, and unplanned work is listed.

## Statuses

| op | done when | partial | stale |
|---|---|---|---|
| `add` | the node is in head, not in base, and its kind matches | the kind differs, or planned PDL edges are missing | the node already exists at base |
| `modify` | the node is in both and changed (hunk, span or signature) | planned PDL edges are missing | the node is not in base |
| `remove` | the node is gone from head | — | the node is not in base |
| `move`, `rename` | the old id is gone and `to` exists | — | the old id is not in base |
| `add_edge` | the edge is in head | — | the edge already exists at base |
| `remove_edge` | the edge is gone | — | the edge is not in base |

- **missing:** not done.
- **n/a:** the relation is not extracted by the AST graph, for example `tested_by` or `http_calls`.
- **Kinds.** Compatible kinds count as a match: a component may be a function, class, variable or constant; struct
  is class; trait is interface; property is field; constructor is method; test is function, method or class.
- **Relations.** Equivalent relations count: `calls` is satisfied by `calls`, `instantiates` or `renders`, and
  `extends` by `extends` or `implements`. Imports are compared file to file.
- **Planned PDL edges.** Each `CALL t(...)` or `NEW t(...)` in an added or modified node's PDL must appear as an edge
  from that node. A target that does not resolve is listed as *unverified* and does not fail the change.
- **Signature.** The planned signature's name and parameter names are compared with the code; a difference is a note,
  not a status.

**Score** = done / checkable changes (n/a excluded). `--strict` exits 1 when any change is partial, missing or stale,
or when anything is unplanned.

## Unplanned work

- **Symbols:** added, removed or changed symbols outside test files that no change covers. A node op (`add`,
  `modify`, `remove`, `move`, `rename`) covers its node and everything inside it. An edge op covers its two endpoints.
  A changed container of a covered node, such as the class of an added method, is expected. A new unplanned class is
  reported once, not member by member.
- **Edges:** new edges whose source is outside the test files and that nothing plans. An edge is planned when it is:
  - an `add_edge`;
  - a PDL `CALL` / `NEW`;
  - the `instantiates` edge to a `RAISE`d error;
  - an edge to a target the change's LLD names (signature, contracts, notes).
  An import is planned when a planned edge links the two files. Edges from inside a covered container that has no
  change of its own are covered. An edge whose source did not change is marked "name resolution": a new definition
  made an existing call resolve.

Unplanned is not wrong by definition: it is what a reviewer should look at first. Narrow the base with `--base`
(for example the merge base of the branch) when unrelated commits landed after `base.rev`.

## Output

`--format text` (default), `md` (for a pull request comment) or `json` (`aastack.conformance/v1`:
`{proposal, base, head, score, counts, changes[], unplanned[], unplanned_edges[], ok}`). The eval harness computes:
- recall = done / planned;
- precision = done / (done + unplanned).

## Limits

- The check is structural. Behaviour is verified by `plan.tests`, not here.
- Name-based call resolution can miss dynamic dispatch (*unverified*, or a false *partial*) and can invent an edge when
  a new name shadows an old one (an unplanned edge with "name resolution").
- Untracked files are not in `git diff`; added nodes are still found by id. Edits that keep both the line count and
  the signature are only seen through hunks, so a check without git (`--base-graph` only) misses them.
