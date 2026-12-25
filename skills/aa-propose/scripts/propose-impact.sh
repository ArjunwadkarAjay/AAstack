#!/usr/bin/env bash
# propose-impact.sh — what a proposal can break: the symbols, files, tests and EARS requirements that depend on
# the nodes it modifies, removes, moves or renames.
#
# Usage: propose-impact.sh FILE [options]
#   --graph G     code graph (default: <root>/.aastack/out/graph.json, else one is built from the working tree)
#   --root DIR    repository (default: git top-level of the current directory); test files and docs/ears/*.md
#                 are read from it
#   --depth N     how many dependency hops to follow (default 3)
#   --json        print aastack.impact/v1 JSON instead of Markdown
#   --out FILE    write the report to FILE as well as stdout
#
# Seeds: modify (the node), remove / move / rename (the node and its members; importers of its file too), and
# the source of remove_edge. Requirements: the proposal's own, rows whose "Verified by" names an affected test
# file, file::test or a test name found in one, and ids cited inside affected test files.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SKILL=$(cd -P "$HERE/.." && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
# shellcheck source=../lib/propose.sh
. "$SKILL/lib/propose.sh"

usage() { sed -n '2,17p' "$0"; }
file=""; graph=""; root=""; depth=3; json=false; out=""
while (($#)); do
  case "$1" in
    --graph) graph="$2"; shift 2 ;;
    --root) root="$2"; shift 2 ;;
    --depth) depth="$2"; shift 2 ;;
    --json) json=true; shift ;;
    --out) out="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    -*) aa_die "unknown option: $1 (see --help)" 2 ;;
    *) [[ -z "$file" ]] || aa_die "one proposal at a time" 2; file="$1"; shift ;;
  esac
done
[[ -n "$file" ]] || { usage >&2; exit 2; }
[[ "$depth" =~ ^[0-9]+$ ]] || aa_die "--depth must be a number" 2
aa_need jq awk
ap_check_json "$file"
root=$(ap_root "$root")
aa_tmpdir tmp

[[ -n "$graph" ]] || graph=$(ap_default_graph "$root")
if [[ -z "$graph" ]]; then
  aa_info "no graph given: building one from $root"
  "$SKILL/../aa-graph/scripts/graph-build.sh" "$root" --out "$tmp/graph.json" --quiet >/dev/null || aa_die "graph build failed"
  graph="$tmp/graph.json"
fi
[[ -f "$graph" ]] || aa_die "no such graph: $graph"
ap_ears_json "$root" > "$tmp/ears.json"
echo '{}' > "$tmp/tests.json"

run_impact() {
  ap_jq -n -f "$SKILL/lib/impact.jq" --slurpfile prop "$file" --slurpfile graph "$graph" --argjson depth "$depth" \
    --slurpfile ears "$tmp/ears.json" --slurpfile tests "$tmp/tests.json" > "$tmp/impact.json" 2>"$tmp/jq.err" \
    || { cat "$tmp/jq.err" >&2; aa_die "impact analysis failed to run"; }
}
run_impact
# Second pass with the text of the affected test files, to match test names and cited requirement ids.
if [[ "$(jq '.tests.files | length' "$tmp/impact.json")" -gt 0 && "$(jq 'length // 0' "$tmp/ears.json")" -gt 0 ]]; then
  jq -r '.tests.files[]' "$tmp/impact.json" | while IFS= read -r t; do
    if [[ -f "$root/$t" ]]; then jq -Rs --arg p "$t" '{($p): .}' "$root/$t"; fi
  done | jq -s 'add // {}' > "$tmp/tests.json"
  run_impact
fi

if $json; then
  cp "$tmp/impact.json" "$tmp/report"
else
  jq -r '
    def cell: tostring | gsub("\\|"; "\\|") | gsub("\n"; " ");
    def via: if .via then "\(.via.relation) `\(.via.node)`" else "" end;
    "## Impact: \(.proposal.id // "?") — \(.proposal.title // "" | cell)", "",
    "Graph `\(.graph.rev // "?")`, \(.depth) hop(s). **\(.summary.seeds)** changed node(s) reach **\(.summary.dependents)** dependent symbol(s) in **\(.summary.files)** file(s); **\(.summary.tests)** test file(s), **\(.summary.requirements)** requirement(s).", "",
    "### Changed nodes", "",
    (.seeds[] | "- `\(.id)` (\(.op), seq \(.seq))\(if .member then " — member" else "" end)"),
    (if (.unknown | length) > 0 then "", "Not in the graph (run propose-validate): " + (.unknown | map("`\(.)`") | join(", ")) else empty end),
    "", "### Dependents", "",
    (if (.dependents | length) == 0 then "None found." else
      "| Hops | Symbol | Kind | Through |", "|---|---|---|---|",
      (.dependents[] | "| \(.distance) | `\(.id)`\(if .test then " 🧪" else "" end) | \(.kind // "") | \(via | cell) |") end),
    "", "### Files", "",
    (.files[] | "- `\(.path)`\(if .test then " 🧪" else "" end) — \(if .seeds > 0 then "changed" else "\(.symbols) dependent symbol(s), \(.distance) hop(s)" end)"),
    "", "### Tests to run", "",
    (if (.tests.files | length) == 0 then "No test file depends on the changed nodes: plan new tests (plan.tests)." else (.tests.files[] | "- `\(.)`") end),
    "", "### Requirements", "",
    (if (.requirements | length) == 0 then "None." else
      "| ID | Why | Detail | Verified by |", "|---|---|---|---|",
      (.requirements[] | "| \(.id) | \(.why | join(", ")) | \(.detail | cell) | \(.verified_by // "" | cell) |") end)' \
    "$tmp/impact.json" > "$tmp/report"
fi
cat "$tmp/report"
[[ -z "$out" ]] || cp "$tmp/report" "$out"
exit 0
