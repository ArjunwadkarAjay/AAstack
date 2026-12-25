# aastack.proposal/v1, field by field

A proposal is one JSON file, `docs/proposals/<id>-<slug>.json`, checked into the repository next to the code it
changes. Its review is `docs/proposals/<id>.review.json`. The JSON Schemas are in `schema/`; propose-validate checks
everything the schemas cannot (graph ids, PDL, references between fields). The worked example is
`examples/P-0001-coupon.json`.

## Header

| Field | Required | Meaning |
|---|---|---|
| `format` | yes | `"aastack.proposal/v1"`. A `codeatlas.proposal/v1` file is read leniently (see the end). |
| `id` | yes | `P-0001`, `P-0002`, ... Never reused. propose-new picks the next free one. |
| `title` | yes | What the change does, in a few words. The file name's slug comes from it. |
| `created` | no | ISO date, UTC (`2026-12-25`). |
| `author` | no | A person or `coding-agent` (propose-new uses `$AA_AUTHOR`, else `coding-agent`). |
| `status` | yes | `draft` → `review` → `accepted` or `rejected` → `implemented`; `superseded` when another proposal replaces it (`superseded_by`). |
| `base.rev` | no | Git revision the proposal was written against. propose-check builds the base graph from it. |
| `base.graph` | no | Path of the graph used while writing, for information. |
| `supersedes`, `superseded_by`, `labels`, `links` | no | Bookkeeping: proposal ids, free labels, URLs of issues, pull requests and ADRs. |

Once a proposal is `implemented`, `superseded` or `rejected`, propose-validate no longer checks its ids against the
current graph: they describe the code at `base.rev`.

## intent

| Field | Meaning |
|---|---|
| `summary` | What changes for the user or the caller. Required. |
| `why` | The problem, rule or request that makes the change necessary. |
| `requirements` | EARS ids (`CART-004`) from `docs/ears/*.md`. propose-validate warns about ids that are not there yet; add the rows when you implement. |
| `use_cases` | Use case ids (`UC-CART-02`) from `docs/app-flows/*.md`. |
| `non_goals` | What the change deliberately does not do. Reviewers use it to reject scope creep. |

## plan

| Field | Meaning |
|---|---|
| `steps[]` | `{id, title, detail}` in order. `id` is `S1`, `S2`, ...; every change names one. |
| `risks[]` | `{risk, mitigation}`. A risk without a mitigation is a warning. |
| `tests[]` | `{id, level, given, when, then, verifies[]}`. `level` is `unit`, `integration` or `e2e`. `verifies` lists requirement ids from `intent.requirements`; every requirement should have a test. |
| `rollout` | How it ships: a flag, a migration, the order of deploys, or a single release. |
| `open_questions[]` | What the reviewer must decide. |
| `approach` | Optional overview paragraph. |

## changes[]

One entry per change to the code graph, in the order a reviewer should read them (`seq`). Ids are aastack.graph/v1
ids: a repo-relative file or directory, `file::Name`, `file::Type.member`, or `ext:<type>/<package>`. Find them with
`aastack graph query find NAME`.

| Field | Meaning |
|---|---|
| `seq` | Positive integer, unique. Reviews refer to it. |
| `step` | The plan step it belongs to. |
| `op` | `add`, `modify`, `remove`, `move`, `rename`, `add_edge` or `remove_edge`. |
| `node` | The node. For `add` it must not exist yet and its parent must exist or be added by an earlier change; for the other node ops it must exist. |
| `kind` | Required for `add`: `file`, `dir`, `class`, `interface`, `function`, `method`, `field`, `constant`, `variable`, `type`, `enum`, ... |
| `to` | New id for `move` and `rename`. |
| `edge` | `{from, to, relation}` for `add_edge` and `remove_edge`. The graph extracts `imports`, `calls`, `instantiates`, `renders`, `extends`, `implements` and `depends_on`; other relations are accepted and reported as n/a. An import between files is written file to file. |
| `rationale` | Why this node changes. |
| `lld` | The low-level design (below). Expected for added and modified functions and methods. |

Only declare an edge with `add_edge` when nothing else implies it: an import, a new dependency in a manifest, an
`extends`. A `CALL` or `NEW` in the PDL already declares the `calls` or `instantiates` edge from the change's node,
and a `RAISE` allows the `instantiates` edge to the error.

## changes[].lld

| Field | Meaning |
|---|---|
| `signature` | The interface, in the language's notation or a neutral one: `applyCoupon(code: string, today: ISO date = today): Cents`. propose-check compares its name and parameter names with the code and reports a difference as a note. |
| `requires[]` | Preconditions the caller guarantees. |
| `ensures[]` | Guarantees of the node. Each should be testable and covered by `plan.tests`. |
| `raises[]` | Errors and when they are raised. Every `RAISE` in the PDL should be listed. |
| `pdl[]` | The behaviour in PDL, one statement per item ([pdl.md](pdl.md)). |
| `notes` | Anything else. A tiny snippet only where exact text matters: a regular expression, a SQL statement, a wire format. |

## Review: aastack.review/v1

```json
{ "format": "aastack.review/v1", "proposal": "P-0001", "reviewer": "ana", "reviewed": "2026-12-25T10:00:00Z",
  "decisions": [ { "seq": 4, "decision": "reject", "comment": "Load the coupons from config." },
                 { "seq": 7, "decision": "accept" } ],
  "summary": "Accept once the coupon table moves to config." }
```

`decision` is `accept`, `reject` or `comment`; a change without a decision is undecided. The graph viewer writes this
file when you review a proposal overlay (A accepts, X rejects); propose-md shows each decision under its change. The
proposal's `status` is set by people: `accepted` when every change is accepted or the rejected ones are revised.

## CodeAtlas proposals (codeatlas.proposal/v1)

They are read leniently by propose-validate, propose-impact, propose-check and propose-md, and converted with
propose-import:

| CodeAtlas | aastack |
|---|---|
| `plan.summary`, `plan.motivation`, `plan.out_of_scope` | `intent.summary`, `intent.why`, `intent.non_goals` |
| `plan.steps[]` (with change ids) | `plan.steps[]` |
| `plan.risks[]` (strings) | `plan.risks[]` with an empty mitigation |
| `plan.testing[]` and test nodes | `plan.tests[]` (free text in `then`) |
| `add_node`, `modify_node`, `remove_node`, `move_node` (and `add_*`, `update_*`, `delete_*`, `move_*` forms) | `add`, `modify`, `remove`, `move` |
| `add_edge`, `remove_edge`, `add_calls`, `add_imports`, ... | `add_edge`, `remove_edge` with the relation |
| `code` (diff, before / after) | `legacy_code`: kept, ignored by every check, omitted by propose-md |
| status `ready`, `approved`, `applied` | `review`, `accepted`, `implemented` |

An imported proposal starts with warnings: write `lld.signature` and `lld.pdl` for each change that carried code, turn
the test texts into given / when / then, and link the EARS requirements.
