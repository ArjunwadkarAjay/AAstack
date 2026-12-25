---
name: aa-vapt
description: Finds, ranks and plans fixes for vulnerable dependencies. Builds a CycloneDX SBOM with Trivy, maps every component to its package URL (PURL), pulls OSV advisories, checks whether the vulnerable package is actually imported or called, and writes a step-by-step fix plan with the smallest safe upgrade, the exact manifest lines and commands, the release notes in between and the project's tests. Also guards against hallucinated or typosquatted packages and records VEX decisions. Use when the user asks to "scan dependencies", "check for vulnerabilities", "fix CVEs", "audit packages", "is this dependency safe", "upgrade a vulnerable package", "generate an SBOM", "write VEX", or before adding a package an LLM suggested.
---

# aa-vapt — dependency vulnerabilities, from SBOM to fix plan

All commands run from the repository (or pass `--root DIR`). Outputs go to `.aastack/out/vapt/`.
Runtime: bash, git, jq, curl, awk; Trivy for the SBOM (`aastack vapt install`); ast-grep optional
(reachability without a graph). Set `AA_OFFLINE=1` (or `--offline`) to never touch the network.

## Workflow

```bash
aastack vapt install                 # Trivy into ~/.local/bin, sha256-checked against the release checksums
aastack vapt sbom                    # trivy fs --format cyclonedx --scanners vuln --include-dev-deps -> sbom.cdx.json
aastack vapt scan                    # findings.json: one row per (vulnerability, component), direct/transitive, paths
aastack vapt advisory                # advisories.json: OSV records, affected ranges, fixed versions, fix commits
aastack vapt reach                   # reach.json: called / imported / declared / not_found per vulnerable package
aastack vapt triage                  # ranked table; --format md|json|tsv, --top N, --reachable, --direct, --fixable
aastack vapt plan                    # plan.md + plan.json: the fix, finding by finding
aastack vapt vex                     # vex.cdx.json (+ vex.openvex.json) from findings and recorded decisions
```

`plan` runs `advisory`, `reach` and `triage` itself when their outputs are missing or older than
`findings.json`, so the short path is `sbom → scan → plan`. Build the code graph first
(`aastack graph build`) for call-level reachability; without it `reach` falls back to ast-grep
import rules (imported/declared only).

### 1. SBOM and findings

- `aastack vapt sbom [--no-dev] [-- extra trivy args]` writes `sbom.cdx.json` (CycloneDX 1.6, Trivy
  embeds vulnerabilities). `--syft` uses Syft for the inventory instead and Trivy for `sbom` scanning.
- `aastack vapt scan [--sbom FILE]` normalises Trivy's output: PURL per component, severity and CVSS,
  fixed versions, `direct` (true when the manifest declares it), `introduced_by` (the direct
  dependencies that pull it in) and dependency `paths`, and the manifest/lockfile locations.

### 2. Advisories and reachability

- `aastack vapt advisory` queries OSV (`/v1/querybatch`, `/v1/vulns/{id}`); when the API is not
  reachable it reads the OSV data bucket, then falls back to Trivy's data. Intervals come from the
  OSV `events`, so a package with several patched lines (qs: 6.2.4, 6.3.3, … 6.10.3) keeps each line.
  `aastack vapt advisory pkg:npm/qs@6.7.0` looks up a single package.
- `aastack vapt reach` maps each vulnerable package to the code: from the graph's external nodes
  (`called` with the members used, e.g. `lodash.template`), else ast-grep import patterns, else
  manifest declarations. Transitive packages carry `via`: the direct dependencies that bring them in
  and whether those are used. OSV symbols (Go `imports[].symbols`, RustSec `functions`) are listed
  in the advisory so you can compare them with the members used.

### 3. Prioritise

`aastack vapt triage` scores each finding (higher first) and prints why:

| signal | points |
|---|---|
| severity critical / high / medium / low / unknown | 40 / 30 / 20 / 10 / 5 |
| listed in CISA KEV (`--kev FILE|api`) | +25 |
| EPSS probability (`--epss FILE|api`) | + round(EPSS × 20) |
| reach: called / imported / unknown / declared / not_found | +15 / +8 / +5 / +2 / 0 |
| direct dependency | +5 |
| a fixed version exists | +5 |

Order of attention: known-exploited (KEV) and high-EPSS first, then severity; direct over
transitive; reachable over unreachable; fixable over unfixable. CVSS alone ranks poorly: EPSS and
KEV say what is exploited in practice. A `not_found` finding still gets fixed when the fix is cheap;
it only drops in priority.

### 4. Plan the fix

`aastack vapt plan [--top N] [--id CVE-…] [--no-notes] [--offline]` writes one section per finding:

1. **Target version** — the lowest fixed version on the installed version's major line that no
   known affected range covers (lodash 4.17.20 → 4.17.21, express 4.17.1 → 4.19.2, not 5.x). Only
   when that line has no fix does it propose the next major, flagged **major upgrade, expect
   breaking changes**, with the release-notes slice. Findings fixed by the same upgrade point to the
   first one ("Also fixes", "Same upgrade as §1").
2. **Edits** — the exact `file:line` of each manifest and lockfile entry with current and proposed
   text (Maven `${prop}` versions point at the property definition).
3. **Commands** for the detected package manager (npm/pnpm/yarn/bun, pip/pip-tools/poetry/uv/pipenv,
   go, cargo, maven/gradle, dotnet, bundler, composer, mix, dart/flutter pub, swift, cocoapods,
   cabal). Transitive npm packages: when every parent range in `package-lock.json` already admits a
   fix it is `npm update <pkg>`; otherwise the lowest parent release whose range admits a fix
   (`npm install express@4.17.3` for qs), and an `overrides`/`resolutions`/`pnpm.overrides` snippet
   as the fallback. Cargo uses `cargo update -p name@old --precise new`; Go `go get mod@v… && go mod
   tidy`; Maven/Gradle transitive pins use `dependencyManagement` / `constraints`.
4. **Verify** — the manager's tree command (`npm ls`, `cargo tree -i`, `mvn dependency:tree`, …) and
   a re-scan.
5. **Usage** — the call sites from `reach.json`, and release-note lines flagged as breaking
   (`breaking`, `deprecat`, `remov`, `renam`, `drop support`, `no longer`, `migrat`, …) that mention
   members this repository uses.
6. **Tests** — the project's test command, detected from the repository (`npm test`, `pytest`,
   `go test ./...`, `cargo test`, `mvn -q test`, `./gradlew test`, `dotnet test`,
   `bundle exec rspec`, `mix test`, …), and the test files that import the affected code.

Apply one section at a time, run its tests, re-scan. Details and the evidence behind this order are
in `references/fix-playbook.md`; per-ecosystem files and commands in `references/ecosystems.md`.

Release notes on their own: `aastack vapt notes --purl pkg:npm/express --from 4.17.1 --to 4.19.2`
(sources: a `--changelog` file, the registry artifact's CHANGELOG/History, GitHub releases, raw
changelog files). `aastack vapt repo pkg:cargo/serde` finds the source repository, latest version
and changelog candidates from the registry.

### 5. VEX

`aastack vapt vex` writes CycloneDX 1.6 VEX (`vex.cdx.json`, BOM-link refs to the SBOM) and OpenVEX
(`vex.openvex.json`). It never decides `not_affected` itself. Without a human decision a finding is
`in_triage`, with the reach evidence in `detail`; with `--previous OLD/findings.json`, findings that
disappeared are `resolved`. A person records a decision, which must carry a justification and a
detail:

```bash
aastack vapt vex --id CVE-2021-44906 --purl pkg:npm/minimist@1.2.5 \
  --state not_affected --justification code_not_reachable --detail "only used by the build script"
```

Decisions live in `.aastack/vapt/decisions.json` (commit it). `plan.md` suggests this command for
findings with no first-party import, but the decision stays with the reviewer. Feed the result
back to Trivy with `trivy sbom --vex .aastack/out/vapt/vex.cdx.json sbom.cdx.json`. See
`references/vex.md`.

## Before adding a dependency (slopsquatting guard)

Run the guard before installing any package an LLM suggested, and on manifest diffs in review:

```bash
aastack vapt guard requests pypi:flask-login cargo:serde_json pkg:npm/left-pad
aastack vapt guard --diff                 # packages added in `git diff HEAD`
git diff main -- package.json | aastack vapt guard --diff -
```

- ERROR (exit 1): the name does not exist in its registry — do not invent a replacement, look for
  the real package.
- WARN: first release under 90 days ago (`--days N`), no repository link, only one version,
  deprecated/abandoned, or the name is one edit (Damerau-Levenshtein) from a popular package in
  `references/popular/<eco>.txt` (`expres` → `express`). `--strict` fails on warnings.

Why: Spracklen et al. (USENIX Security 2025) generated 576,000 code samples with 16 LLMs; 19.7% of
the recommended packages did not exist (5.2% for commercial models, 21.7% for open-source ones),
205,474 unique invented names, and many recur across prompts, so an attacker can register them.

## Files

```
scripts/vapt-{install,sbom,scan,advisory,reach,triage,plan,vex,notes}.sh
scripts/vapt-{purl,repo,guard}.sh   -> purl.sh, purl-repo.sh, dep-guard.sh
lib/vapt.sh  lib/vapt.jq (purl, versions, OSV ranges, CycloneDX)  lib/plan.jq  lib/locate.awk
references/ecosystems.md  fix-playbook.md  vex.md  popular/<eco>.txt
tests/run.sh                        offline with a fake registry; AA_LIVE=1 adds live checks
```

Environment overrides: `AA_OSV_URL`, `AA_OSV_BUCKET_URL`, `AA_NPM_REGISTRY`, `AA_PYPI_URL`,
`AA_CRATES_URL`, `AA_GOPROXY_URL`, `AA_MAVEN_URL`, `AA_RUBYGEMS_URL`, `AA_PACKAGIST_URL`,
`AA_NUGET_URL`, `AA_PUB_URL`, `AA_HEX_URL`, `AA_EPSS_URL`, `AA_KEV_URL`, `AA_TRIVY_RELEASES` (mirrors),
`AA_VAPT_CACHE` (HTTP cache, default `~/.cache/aastack/vapt`), `AA_OFFLINE=1`.
