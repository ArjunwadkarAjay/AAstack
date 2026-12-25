# Tech stack — {{SYSTEM}}

What the system is built with and why, so that a newcomer (or a coding agent) reaches for the same tools. The two tables below are a snapshot taken by `aastack docs init` on {{DATE}}; the manifests are the source of truth, so do not copy dependency lists or versions into this page.

## Languages

By file extension, for the languages ast-grep can parse.

{{LANGUAGES_TABLE}}

## Manifests and build files

{{MANIFESTS_TABLE}}

## Frameworks and key libraries

| Concern | Choice | Why (one line) | ADR |
| --- | --- | --- | --- |
| TODO: web UI, HTTP API, persistence, messaging, ... | TODO | TODO | — |

## Tooling

| Concern | Tool | Command |
| --- | --- | --- |
| Build | TODO | TODO |
| Test | TODO | TODO |
| Structure and lint rules | ast-grep (`sgconfig.yml`) | `aastack sg check` |
| Docs drift | AAstack docs | `aastack docs check` |
| Vulnerabilities | Trivy, CycloneDX SBOM | `aastack vapt scan` |

## Runtime and infrastructure

| Concern | Choice | Notes |
| --- | --- | --- |
| Hosting / runtime | TODO | TODO |
| Data stores | TODO | TODO |
| CI/CD | TODO | TODO |
