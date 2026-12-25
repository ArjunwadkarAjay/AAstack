# Containers — C4 level 2

The separately runnable or deployable parts inside {{SYSTEM}}: apps, services, workers, databases, queues. Each box says what it is built with; each arrow says what flows and over which protocol. The Domain(s) column ties containers to the domains in [terms](terms.md).

```mermaid
flowchart LR
  user(["TODO User · person"])
  subgraph sys ["{{SYSTEM}} · software system"]
    web["TODO Web app · container: TODO technology"]
    api["TODO API · container: TODO technology"]
    db[("TODO Database · container: TODO technology")]
  end
  ext["TODO External system · external system"]
  user -- "TODO uses · HTTPS" --> web
  web -- "TODO calls · JSON/HTTPS" --> api
  api -- "TODO reads and writes · SQL/TCP" --> db
  api -- "TODO sends · REST/HTTPS" --> ext
  classDef person fill:#08427b,stroke:#052e56,color:#ffffff
  classDef container fill:#438dd5,stroke:#2e6295,color:#ffffff
  classDef external fill:#999999,stroke:#6b6b6b,color:#ffffff
  class user person
  class web,api,db container
  class ext external
  style sys fill:none,stroke:#1168bd,stroke-dasharray:5 5
```

**Legend:** rounded box = person · light-blue box = container (cylinder = data store) · dashed frame = the system boundary · grey box = external system · arrow = relationship, labelled "what · protocol".

## Elements

| Element | Kind | Technology | Responsibility | Domain(s) | Code |
| --- | --- | --- | --- | --- | --- |
| TODO Web app | Container | TODO | TODO: what it is responsible for | TODO | `<path/to/app/>` |
| TODO API | Container | TODO | TODO | TODO | `<path/to/service/>` |
| TODO Database | Container (data store) | TODO | TODO: what it stores | TODO | — |
