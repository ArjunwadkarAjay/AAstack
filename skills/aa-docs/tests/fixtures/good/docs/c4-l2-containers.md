# Containers — C4 level 2

```mermaid
%%{init: {"flowchart": {"curve": "basis"}}}%%
flowchart LR
  shopper(["Shopper · person"])
  subgraph shop ["Shop · software system"]
    web["Web app · container: TypeScript"]
    db[("Orders DB · container: PostgreSQL")]
  end
  shopper -- "orders · HTTPS" --> web
  web -- "reads and writes · SQL/TCP" --> db
```

**Legend:** rounded box = person · box = container · cylinder = data store.

## Elements

| Element | Kind | Technology | Responsibility | Domain(s) | Code |
| --- | --- | --- | --- | --- | --- |
| Web app | Container | TypeScript | Cart and checkout pages and logic. | Cart, Checkout | `src/` |
| Orders DB | Container (data store) | PostgreSQL | Stores orders. | Checkout | — |
