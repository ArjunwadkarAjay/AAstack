# System context — C4 level 1

Who uses {{SYSTEM}} and which other systems it depends on: the whole system is one box; people and external systems sit around it; every arrow says what flows and over what. Keep it to the people and systems a new team member must know about.

```mermaid
flowchart LR
  user(["TODO User · person"])
  sys["{{SYSTEM}} · software system"]
  ext["TODO External system · external system"]
  user -- "TODO uses · HTTPS" --> sys
  sys -- "TODO sends orders to · REST/HTTPS" --> ext
  classDef person fill:#08427b,stroke:#052e56,color:#ffffff
  classDef system fill:#1168bd,stroke:#0b4884,color:#ffffff
  classDef external fill:#999999,stroke:#6b6b6b,color:#ffffff
  class user person
  class sys system
  class ext external
```

**Legend:** rounded box = person · blue box = the system described here · grey box = external system (owned by someone else) · arrow = relationship, labelled "what · protocol".

## Elements

| Element | Kind | Description | Technology / protocol | Owner |
| --- | --- | --- | --- | --- |
| TODO User | Person | TODO: who they are and what they want from the system | Web browser | — |
| {{SYSTEM}} | Software system | TODO: what it does, in one sentence | — | TODO |
| TODO External system | External system | TODO: what the system uses it for | TODO | TODO: vendor or team |
