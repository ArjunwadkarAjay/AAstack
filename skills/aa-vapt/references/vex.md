# VEX with aa-vapt

VEX (Vulnerability Exploitability eXchange) says, per vulnerability and product, whether the
product is affected. aa-vapt writes two formats from the same decisions:

- CycloneDX 1.6 VEX — `vex.cdx.json`: `vulnerabilities[].analysis.{state, justification, response,
  detail}` and `affects[].ref` as a BOM-link (`urn:cdx:<sbom serial>/<version>#<bom-ref>`) to the
  SBOM from `vapt-sbom.sh`. Trivy reads it: `trivy sbom --vex vex.cdx.json sbom.cdx.json`.
- OpenVEX 0.2.0 — `vex.openvex.json`: `statements[]` with `products[].@id` = PURL.
  `trivy fs --vex vex.openvex.json .`

## Who decides what

| State | Set by | Requirements |
|---|---|---|
| `in_triage` | aa-vapt (default) | `detail` holds the reach evidence |
| `resolved` | aa-vapt with `--previous` | the finding is gone from the newer findings.json |
| `exploitable` | a person (`--state exploitable`) | optional `--response update,workaround_available,…` |
| `not_affected` | a person only | `--justification` (below) and `--detail` describing what was checked |
| `false_positive` | a person only | `--detail` |

aa-vapt never derives `not_affected` from static analysis. "No import found" misses dynamic
`require`, plugins, build tooling, transitive use inside another dependency, and code paths that
other services trigger. `plan.md` shows the command for findings with no first-party import as a
suggestion for the reviewer.

## Justifications (CycloneDX → OpenVEX)

| CycloneDX `justification` | OpenVEX `justification` | Use when |
|---|---|---|
| `code_not_present` | `vulnerable_code_not_present` | the vulnerable function/file is not in the shipped build |
| `code_not_reachable` | `vulnerable_code_not_in_execute_path` | present but no path calls it (checked how) |
| `requires_configuration` | `vulnerable_code_cannot_be_controlled_by_adversary` | needs a setting you do not use |
| `requires_dependency` | `component_not_present` | needs another component that is absent |
| `requires_environment` | `vulnerable_code_cannot_be_controlled_by_adversary` | needs an OS/runtime you do not run |
| `protected_by_compiler` | `inline_mitigations_already_exist` | compiler flags prevent it |
| `protected_at_runtime` | `inline_mitigations_already_exist` | runtime protection prevents it |
| `protected_at_perimeter` | `inline_mitigations_already_exist` | a gateway/WAF blocks the input |
| `protected_by_mitigating_control` | `inline_mitigations_already_exist` | another control prevents it |

Responses (CycloneDX): `can_not_fix`, `will_not_fix`, `update`, `rollback`,
`workaround_available`. Findings with a fixed version get `update` by default.

## Commands

```bash
aastack vapt vex                                   # write vex.cdx.json + vex.openvex.json
aastack vapt vex --previous old/findings.json      # also mark disappeared findings resolved
aastack vapt vex --id CVE-2021-44906 --purl pkg:npm/minimist@1.2.5 --state not_affected \
  --justification code_not_reachable --detail "mkdirp runs only in the build; no runtime import" --by alice
aastack vapt vex --id CVE-2021-23337 --state exploitable --response update
```

Decisions are kept in `.aastack/vapt/decisions.json` — commit it so reviews are visible in history.
A decision without `--purl` applies to every component with that vulnerability id (or alias).
Re-check `not_affected` decisions when the code that uses the package changes.
