# {{DOMAIN}} — requirements (EARS)

{{DESCRIPTION}}

Domain code `{{CODE}}` · use cases: [app-flows/{{SLUG}}.md](../app-flows/{{SLUG}}.md) · words: [terms](../terms.md)

One row per testable requirement, in one of the EARS patterns: **Ubiquitous** `The <system> shall <response>`; **Event-driven** `When <trigger>, the <system> shall <response>`; **State-driven** `While <state>, the <system> shall <response>`; **Unwanted behaviour** `If <condition>, then the <system> shall <response>`; **Optional feature** `Where <feature is included>, the <system> shall <response>`; **Complex** a combination such as `While <state>, when <trigger>, the <system> shall <response>`. Ids are `{{CODE}}-NNN` and never reused: set Status to Withdrawn instead of deleting a row. **Source** cites the use case step the requirement comes from (`UC-{{CODE}}-NN step N`); **Verified by** names the test: a test file, `<file>::<test name>`, a test name, `manual: <procedure>` or TBD.

| ID | Pattern | Requirement | Rationale | Source | Verified by | Status |
| --- | --- | --- | --- | --- | --- | --- |
| {{CODE}}-001 | Event-driven | TODO: When [trigger], the {{SYSTEM}} shall [response]. | TODO: why it matters | UC-{{CODE}}-01 step 2 | TBD | Draft |
