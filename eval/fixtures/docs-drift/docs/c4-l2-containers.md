# Containers — C4 level 2

The deployable parts of Shop and how they talk to each other.

```mermaid
flowchart LR
  user(["Shopper · person"])
  subgraph shop["Shop · software system"]
    web["Web app · container · TypeScript"]
    db[("Orders DB · container · PostgreSQL")]
  end
  pay["Payment provider · external system"]
  user -- "uses · HTTPS" --> web
  web -- "reads and writes · SQL/TCP" --> db
  web -- "charges cards · REST/HTTPS" --> pay
  classDef person fill:#08427b,stroke:#052e56,color:#ffffff
  classDef container fill:#438dd5,stroke:#2e6295,color:#ffffff
  classDef external fill:#999999,stroke:#6b6b6b,color:#ffffff
  class user person
  class web,db container
  class pay external
```

**Legend:** rounded box = person · light-blue box = container (a deployable unit) · cylinder = data store · grey box = external system · arrow = relationship, labelled "what · protocol".

## Elements

| Element | Kind | Description | Technology / protocol | Owner |
| --- | --- | --- | --- | --- |
| Web app | Container | Cart, checkout and the shop pages | TypeScript | team-shop |
| Orders DB | Container | Orders and carts | PostgreSQL | team-shop |
| Payment provider | External system | Charges the shopper's card | REST/HTTPS | Payment vendor |
