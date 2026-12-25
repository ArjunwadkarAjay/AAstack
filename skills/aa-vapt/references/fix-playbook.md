# Fix playbook — the smallest safe upgrade

How `vapt-plan.sh` chooses a fix, and how to apply it. The goal is to remove the vulnerable version
with the least change to what the code runs.

## 1. Choose the target version

1. Collect the fixed versions from OSV (`events[].fixed` per range) and Trivy (`fixed_versions`).
2. Keep those above the installed version that no known affected range covers (a "fix" on one
   line can still be affected by another range).
3. Take the **lowest** of them on the installed major line (lodash 4.17.20 → 4.17.21, qs 6.7.0 →
   6.7.3 — not 6.10.3, not latest).
4. Only when the major line has no fix, take the lowest fix on a later line and flag it
   **major upgrade, expect breaking changes**. Read the release-notes slice (`vapt-notes.sh`)
   before applying it.

Why the lowest same-line version, and why tests anyway:

- Ochoa et al., "Breaking Bad? Semantic Versioning and Impact of Breaking Changes in Maven
  Central" (EMSE 2022): 83.4% of library upgrades comply with semantic versioning, yet 20.1% of
  non-major releases still contain breaking changes (7.9% of clients are actually affected).
  Minor/patch upgrades are usually safe, not always.
- Reyes et al., BUMP (SANER 2024): 571 reproducible breaking dependency updates from 153 Java
  projects — breakage shows up as compilation and test failures, so the project's tests are the
  check that matters.
- Reyes et al., Byam (arXiv:2505.07522, 2025): LLM repair of breaking updates fixed roughly a
  quarter of failing builds (27–28% depending on the version) — prevention (small upgrades) beats
  repair.
- Kula et al. (EMSE 2018): in 4,600+ GitHub projects 81.5% kept outdated dependencies, and 69% of
  interviewed developers were unaware of their vulnerable dependencies. Small, explained, tested
  steps lower the cost that makes people postpone updates.

## 2. Direct dependency

1. Change the requirement in the manifest (the plan shows `file:line` with current and proposed
   text; keep the project's style: exact pins stay exact, `^`/`~` stay).
2. Regenerate the lockfile with the package manager — never hand-edit lockfiles:
   `npm install NAME@V`, `pnpm add`, `yarn add`, `poetry add`, `uv lock --upgrade-package`,
   `go get MOD@vV && go mod tidy`, `cargo update -p NAME --precise V`, `bundle update --conservative`,
   `composer require`, `mix deps.update`, `dart pub add`, `dotnet add package --version`.
3. Check the resolved version: `npm ls NAME`, `cargo tree -i NAME`, `go list -m MOD`,
   `mvn dependency:tree -Dincludes=G:A`, `bundle exec gem list NAME`, `composer show`.

## 3. Transitive dependency

In order of preference:

1. **In-range update.** If every parent's range already allows a fixed version, only the lockfile
   is stale: `npm update NAME`, `cargo update -p NAME@OLD --precise V`, `bundle update
   --conservative NAME`, `composer update NAME --with-dependencies`, `poetry update NAME`.
2. **Bump the parent.** Find the lowest release of the direct dependency whose range admits a fix
   (`vapt-plan.sh` reads the parent's registry document: qs 6.7.0 is pinned by express 4.17.1 and
   body-parser 1.19.0; express 4.17.3 depends on qs 6.9.7 → `npm install express@4.17.3`).
3. **Override / constraint** when no parent release fixes it, or the parent bump is a major:
   npm `overrides`, yarn `resolutions`, `pnpm.overrides`; pip `constraints.txt`; uv
   `constraint-dependencies`; Maven `<dependencyManagement>`; Gradle `constraints {}`; NuGet
   central transitive pinning; Dart `dependency_overrides`; Mix `override: true`; Cargo
   `[patch.crates-io]`. An override forces a version the parent was not tested with — run its
   tests and remove the override once the parent catches up.

Go has no override: raising the requirement in go.mod (`go get MOD@vV`) is the mechanism (minimal
version selection keeps the highest requirement).

## 4. Check what the code uses

- `reach.json` lists the call sites and the members used (`lodash.template`). Compare them with
  the advisory's affected symbols (Go `imports[].symbols`, RustSec `functions`) and with the
  release-note lines flagged as breaking between the two versions.
- `not_found` does not mean safe: dynamic imports, plugins, CLIs and build steps are invisible.
  It lowers priority; skipping the fix is a VEX decision for a person (`references/vex.md`).

## 5. Test and re-scan

1. Run the project's tests (the plan ends with the detected command: `npm test`, `pytest`,
   `go test ./...`, `cargo test`, `mvn -q test`, `./gradlew test`, `dotnet test`,
   `bundle exec rspec`, `mix test`, `dart test`, …) — first the test files that import the
   affected code, then the whole suite.
2. `aastack vapt sbom && aastack vapt scan && aastack vapt triage --id ID` — the finding should be
   gone; nothing new should appear.
3. One finding (or one shared upgrade) per commit, with the advisory id in the message, so a
   regression bisects to one dependency change.

## 6. When there is no fix

- Look for a maintained fork or replacement; check it with `aastack vapt guard` first.
- Mitigate (input validation, disabling the feature, WAF rule) and record `exploitable` with
  `--response workaround_available`, or `not_affected` with a justification once verified.
- Watch the advisory: re-run `aastack vapt advisory` — OSV records gain `fixed` events later.
