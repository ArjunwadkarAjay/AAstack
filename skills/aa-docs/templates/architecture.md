# Architecture — {{SYSTEM}}

The structure and the decisions that the code does not make obvious. Pictures: [C4 level 1](c4-l1-context.md), [C4 level 2](c4-l2-containers.md). Words: [terms](terms.md). Do not restate what the code or the code graph already says (signatures, file lists, dependency lists): cite it as `<path/to/file.ext>::<Symbol>` instead.

## Key decisions

| Decision | Why | Status | ADR |
| --- | --- | --- | --- |
| Record architecture decisions as ADRs | Decisions and their reasons outlive the people who made them | Accepted | [0001](adr/0001-record-architecture-decisions.md) |
| TODO: one line | TODO: the force behind it | TODO | — |

## Module map

How the code is cut into modules and what each may depend on. When `.aastack/layers.json` exists, the layer rules there are the enforced version of this table.

| Module | Path | Responsibility | May depend on | Domain(s) |
| --- | --- | --- | --- | --- |
| TODO | `<path/to/module/>` | TODO | TODO | TODO |

## Quality attributes

One row per quality the design is built to meet, written as a scenario that a test or a measurement can check.

| Attribute | Scenario (source, stimulus, response, measure) | How the design meets it |
| --- | --- | --- |
| TODO: performance, availability, security, modifiability, ... | TODO | TODO |

## Constraints

- TODO: technical, legal or organisational constraints the design must respect.

## Cross-cutting concerns

| Concern | Approach | Where in code |
| --- | --- | --- |
| Errors and logging | TODO | `<path/to/file.ext>::<Symbol>` |
| Configuration | TODO | TODO |
| Security (authentication, authorisation, secrets) | TODO | TODO |

## Risks and technical debt

- TODO
