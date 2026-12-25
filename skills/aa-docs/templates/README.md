# Documentation — {{SYSTEM}}

Two levels. **Level 1** lives in the code: a doc comment on every exported symbol, in the language's own format. **Level 2** lives here: the intent the code cannot show (domains, words, context, decisions, use cases and requirements). Keep both short and true; wrong docs do more harm than missing ones.

| Page | What it answers |
| --- | --- |
| [terms.md](terms.md) | Which domains exist and what the words of the codebase mean |
| [c4-l1-context.md](c4-l1-context.md) | Who uses the system and which systems it depends on (C4 level 1) |
| [c4-l2-containers.md](c4-l2-containers.md) | Which apps, services and data stores make it up (C4 level 2) |
| [techstack.md](techstack.md) | What it is built with, and why |
| [architecture.md](architecture.md) | Key decisions, module map, quality attributes, constraints |
| [testcases.md](testcases.md) | Test strategy and the requirement-to-test matrix |
| [app-flows/](app-flows/) | Use cases per domain, for business readers (Cockburn) |
| [ears/](ears/) | Requirements per domain, one testable sentence each (EARS) |
| [adr/](adr/) | Architecture decision records |

Keep them in step with the code:

- `aastack docs check` finds drift: missing files, broken links and code citations, malformed requirements and use cases, ids that do not exist, a stale test matrix.
- `aastack docs trace` regenerates the matrix at the end of `testcases.md`.
- `aastack docs coverage` reports level-1 doc comments of exported symbols (needs `aastack graph build`).
