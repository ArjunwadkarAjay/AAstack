# System context — C4 level 1

```mermaid
flowchart LR
  shopper(["Shopper · person"])
  shop["Shop · software system"]
  psp["Payment provider · external system"]
  shopper -- "browses and orders · HTTPS" --> shop
  shop -- "charges cards · REST/HTTPS" --> psp
```

**Legend:** rounded box = person · box = software system · arrow = "what · protocol".

## Elements

| Element | Kind | Description | Technology / protocol | Owner |
| --- | --- | --- | --- | --- |
| Shopper | Person | Buys products online. | Web browser | — |
| Shop | Software system | Sells products. | — | team-shop |
| Payment provider | External system | Charges cards. | REST/HTTPS | vendor |
