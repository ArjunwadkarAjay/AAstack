<!-- aastack-vapt ablation: dependency security only (VAPT tasks). -->
Dependency security tooling is installed (AAstack aa-vapt skill; run `aastack help` for its commands).
- `aastack vapt scan` builds a CycloneDX SBOM with Trivy and lists the advisories that affect it.
- `aastack vapt plan` proposes the smallest upgrade of each vulnerable package that fixes all of its advisories, with the release notes to read first.
Apply the upgrade, keep the build and the tests green, and scan again. `.aastack/` holds tooling output: do not include it in your change.
