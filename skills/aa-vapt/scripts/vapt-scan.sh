#!/usr/bin/env bash
# vapt-scan.sh — normalise a CycloneDX SBOM with vulnerabilities into findings.json.
#
# Usage: vapt-scan.sh [--root DIR] [--sbom FILE] [--vulns FILE] [--out FILE] [-- TRIVY_ARGS...]
#   --sbom FILE   existing CycloneDX JSON (default: run vapt-sbom.sh, i.e. trivy fs)
#   --vulns FILE  separate CycloneDX file holding the vulnerabilities (BOV / VEX style; affects
#                 refs may be BOM-links urn:cdx:<serial>/<version>#<bom-ref>)
#   --out FILE    output (default <root>/.aastack/out/vapt/findings.json)
# One finding per (vulnerability, component):
#   {key, id, aliases[], purl, name, version, ecosystem, severity, cvss{score,vector,method,source},
#    fixed_versions[], direct, introduced_by[], paths[][], locations[] (lockfile + manifest),
#    title, description, url, references[], cwes[], published, updated, bom_ref}
# `direct` is null when the SBOM has no dependency graph. Prints a one-line summary on stderr.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
. "$HERE/../lib/vapt.sh"

root="."; sbom=""; vulns=""; out=""; extra=()
while (($#)); do
  case "$1" in
    --root) root="$2"; shift 2 ;;
    --sbom) sbom="$2"; shift 2 ;;
    --vulns) vulns="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    --) shift; extra=("$@"); break ;;
    -h|--help) vapt_usage "$0"; exit 0 ;;
    *) aa_die "unknown option: $1" ;;
  esac
done
aa_need jq
root=$(aa_root "$root")
od=$(aa_out "$root" vapt)
[[ -n "$out" ]] || out="$od/findings.json"
if [[ -z "$sbom" ]]; then
  sbom="$od/sbom.cdx.json"
  bash "$HERE/vapt-sbom.sh" --root "$root" --out "$sbom" -- ${extra[@]+"${extra[@]}"} >/dev/null
fi
[[ -f "$sbom" ]] || aa_die "SBOM not found: $sbom"
jq -e '.bomFormat == "CycloneDX"' "$sbom" >/dev/null 2>&1 || aa_die "not a CycloneDX JSON document: $sbom"
aa_tmpdir tmp
if [[ -n "$vulns" ]]; then
  jq -s '.[0] + {vulnerabilities: ((.[0].vulnerabilities // []) + (.[1].vulnerabilities // []))}' "$sbom" "$vulns" > "$tmp/bom.json"
else cp "$sbom" "$tmp/bom.json"; fi
aa_list_files "$root" > "$tmp/files.txt" || true

vapt_jq -n --slurpfile bom "$tmp/bom.json" --rawfile files "$tmp/files.txt" \
  --arg root "$root" --arg sbom "$sbom" --arg now "$(aa_now)" '
  include "vapt";
  ($files | split("\n") | map(select(. != "")) | map({key: ., value: true}) | from_entries) as $have
  | def dirof: if test("/") then sub("/[^/]*$"; "") + "/" else "" end;
    def manifests: (. | dirof) as $d | (. | sub("^.*/"; "")) as $b
      | ({"package-lock.json": ["package.json"], "npm-shrinkwrap.json": ["package.json"], "yarn.lock": ["package.json"],
          "pnpm-lock.yaml": ["package.json"], "bun.lock": ["package.json"], "poetry.lock": ["pyproject.toml"],
          "uv.lock": ["pyproject.toml"], "pdm.lock": ["pyproject.toml"], "Pipfile.lock": ["Pipfile"], "Cargo.lock": ["Cargo.toml"],
          "composer.lock": ["composer.json"], "Gemfile.lock": ["Gemfile", "gems.rb"], "gems.locked": ["gems.rb"], "mix.lock": ["mix.exs"],
          "pubspec.lock": ["pubspec.yaml"], "Package.resolved": ["Package.swift"], "go.sum": ["go.mod"], "Podfile.lock": ["Podfile"],
          "gradle.lockfile": ["build.gradle", "build.gradle.kts"], "conan.lock": ["conanfile.txt", "conanfile.py"]}[$b] // [])
      | map($d + .) | map(select($have[.]));
  ($bom[0] | cdx_findings | map(.locations |= ((. + ([.[] | manifests[]])) | unique))) as $f
  | {format: "aastack.vapt.findings/v1", generatedAt: $now, root: $root, sbom: $sbom,
     tool: ($bom[0].metadata.tools.components[0]? // $bom[0].metadata.tools[0]? // null | if . then {name, version} else null end),
     summary: {total: ($f | length),
               components: ($f | map(.purl) | unique | length),
               bySeverity: ($f | group_by(.severity) | map({key: .[0].severity, value: length}) | from_entries),
               direct: ($f | map(select(.direct == true)) | length),
               transitive: ($f | map(select(.direct == false)) | length),
               fixable: ($f | map(select(.fixed_versions | length > 0)) | length)},
     findings: ($f | sort_by([-(.severity | sev_rank), -(.cvss.score // 0), .id]))}' > "$out"
jq -r '.summary | "findings: \(.total) in \(.components) components; " + (.bySeverity | to_entries | map("\(.key) \(.value)") | join(", ")) + "; direct \(.direct), transitive \(.transitive), fixable \(.fixable)"' "$out" | while IFS= read -r l; do aa_info "$l"; done
printf '%s\n' "$out"
