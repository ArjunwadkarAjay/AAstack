# System context — C4 level 1

Who uses Shop and which other systems it depends on.

```mermaid
flowchart LR
  user(["Shopper · person"])
  sys["Shop · software system"]
  pay["Payment provider · external system"]
  user -- "buys products · HTTPS" --> sys
  sys -- "charges cards · REST/HTTPS" --> pay
  classDef person fill:#08427b,stroke:#052e56,color:#ffffff
  classDef system fill:#1168bd,stroke:#0b4884,color:#ffffff
  classDef external fill:#999999,stroke:#6b6b6b,color:#ffffff
  class user person
  class sys system
  class pay external
```

**Legend:** rounded box = person · blue box = the system described here · grey box = external system (owned by someone else) · arrow = relationship, labelled "what · protocol".

## Elements

| Element | Kind | Description | Technology / protocol | Owner |
| --- | --- | --- | --- | --- |
| Shopper | Person | Someone buying products online | Web browser | — |
| Shop | Software system | Sells products and takes payment | — | team-shop |
| Payment provider | External system | Charges the shopper's card | REST/HTTPS | Payment vendor |
