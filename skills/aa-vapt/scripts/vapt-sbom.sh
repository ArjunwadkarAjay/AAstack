#!/usr/bin/env bash
# vapt-sbom.sh — write a CycloneDX SBOM with vulnerabilities for a repository (Trivy).
#
# Usage: vapt-sbom.sh [--root DIR] [--out FILE] [--syft] [--no-dev] [-- TRIVY_ARGS...]
#   --root DIR    repository to scan (default: current git root)
#   --out FILE    output (default <root>/.aastack/out/vapt/sbom.cdx.json)
#   --syft        build the package list with syft, then add vulnerabilities with `trivy sbom`
#                 (writes sbom.syft.cdx.json and vulns.cdx.json next to the output)
#   --no-dev      leave out npm/yarn/pnpm dev dependencies (Trivy's default); kept by default
# Runs: trivy fs --format cyclonedx --scanners vuln --include-dev-deps --output OUT ROOT
# (--format cyclonedx turns scanning off unless --scanners vuln is given.)
# Extra Trivy flags go after "--", e.g. -- --skip-db-update --offline-scan --severity HIGH,CRITICAL
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
. "$HERE/../lib/vapt.sh"

root="."; out=""; syft=false; dev=true; extra=()
while (($#)); do
  case "$1" in
    --root) root="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    --syft) syft=true; shift ;;
    --no-dev) dev=false; shift ;;
    --) shift; extra=("$@"); break ;;
    -h|--help) vapt_usage "$0"; exit 0 ;;
    *) aa_die "unknown option: $1" ;;
  esac
done
command -v trivy >/dev/null 2>&1 || aa_die "trivy is not installed (run: aastack vapt install)"
root=$(aa_root "$root")
[[ -n "$out" ]] || out="$(aa_out "$root" vapt)/sbom.cdx.json"
mkdir -p "$(dirname "$out")"
devflag=(); $dev && devflag=(--include-dev-deps)
if $syft; then
  command -v syft >/dev/null 2>&1 || aa_die "syft is not installed (https://github.com/anchore/syft)"
  d=$(dirname "$out")
  syft "dir:$root" -o "cyclonedx-json=$d/sbom.syft.cdx.json" -q
  trivy sbom --format cyclonedx --scanners vuln --output "$d/vulns.cdx.json" ${extra[@]+"${extra[@]}"} "$d/sbom.syft.cdx.json"
  cp "$d/sbom.syft.cdx.json" "$out"
  aa_ok "SBOM: $out (vulnerabilities: $d/vulns.cdx.json; pass both to vapt-scan --sbom/--vulns)"
else
  trivy fs --format cyclonedx --scanners vuln "${devflag[@]}" --output "$out" ${extra[@]+"${extra[@]}"} "$root"
  aa_ok "SBOM: $out"
fi
printf '%s\n' "$out"
