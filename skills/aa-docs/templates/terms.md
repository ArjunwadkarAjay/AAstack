# Terms — {{SYSTEM}}

The words this codebase uses, for people and for coding agents. **Domains** are the business capabilities: each has a requirements file in `ears/` and a use-case file in `app-flows/`. **Terms** is the glossary shared by every repository of the system. `aastack docs check` verifies the links, the module globs and the code references.

## Domains

| Domain | Code | Description | Modules | EARS | App flows | Metadata |
| --- | --- | --- | --- | --- | --- | --- |

Add a domain with `aastack docs add-domain --name <Name> --code <CODE> --desc "<one sentence>" --modules "<glob>"`.

- **Domain**: a business capability (Checkout, Inventory, Billing), not a technical layer.
- **Code**: a unique prefix of 2 to 5 upper-case characters; requirement ids are `CODE-NNN` (CODE-001, CODE-002, ...), use cases `UC-CODE-NN`.
- **Modules**: path globs of the code that implements it, for example `src/cart/**`.
- **Metadata**: free `key=value` pairs separated by `;`, for example `owner=team-shop; status=active`.

## Terms

| Term | Definition | Domain(s) | Aliases / not to be confused with | Code reference |
| --- | --- | --- | --- | --- |
| TODO: a word the code uses | TODO: what it means here, in one sentence | TODO | TODO: other names; words it must not be confused with | `<path/to/file.ext>::<Symbol>` |

One row per word that a newcomer could misread: types, statuses, abbreviations, business rules with a name. Cite where the code defines it as `<path/to/file.ext>::<Symbol>` (in backticks); prefix another repository's path with its name, `<repo>:<path/to/file.ext>::<Symbol>`.
