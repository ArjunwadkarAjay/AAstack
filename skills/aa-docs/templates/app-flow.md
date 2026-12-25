# {{DOMAIN}} — app flows

{{DESCRIPTION}}

Domain code `{{CODE}}` · requirements: [ears/{{SLUG}}.md](../ears/{{SLUG}}.md) · words: [terms](../terms.md)

Use cases in Alistair Cockburn's fully dressed form, one section per user goal, written for business readers: say what the actor wants and what the system does, not which button or table is involved. Number them `UC-{{CODE}}-NN` (01, 02, ...) and never reuse a number. Keep the steps in business language. Where a step is implemented in code, put the citation in an **App logic** item under the step, so business readers can skip it and `aastack docs check` can verify it: `<path/to/file.ext>::<Symbol>` or `<path/to/file.ext>:<line>`.

## UC-{{CODE}}-01: TODO name the goal as an active verb phrase

- **Goal in context:** TODO: what the primary actor wants to achieve and why, in one or two sentences.
- **Scope:** {{SYSTEM}}
- **Level:** User goal
- **Primary actor:** TODO
- **Stakeholders & interests:**
  - TODO stakeholder: what they want protected or achieved.
- **Preconditions:** TODO: what the system ensures is true before the use case starts.
- **Minimal guarantees:** TODO: what holds even when the goal fails.
- **Success guarantees:** TODO: what holds when the goal succeeds.
- **Trigger:** TODO: the event that starts the use case.

### Main success scenario

1. TODO: the actor does something.
2. TODO: the system responds.
   - App logic: TODO `<path/to/file.ext>::<Symbol>`
3. TODO: the system confirms.

### Extensions

- 2a. TODO: a condition that can happen at step 2:
  - 2a1. TODO: how the system handles it; say where the flow continues.

### Technology & data variations

- None.

### Related information

- **Frequency:** TODO
- **Requirements:** {{CODE}}-001

### Open issues

- None.
