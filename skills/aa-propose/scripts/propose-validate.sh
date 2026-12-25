#!/usr/bin/env bash
# propose-validate.sh — check a change proposal before anyone reviews it.
#
# Usage: propose-validate.sh FILE [options]
#   --graph G        code graph to check node ids and CALL targets against
#                    (default: <root>/.aastack/out/graph.json when it exists)
#   --no-graph       skip the graph checks
#   --root DIR       repository (default: git top-level of the current directory); docs/ears/*.md is read
#                    from it to check requirement ids
#   --strict         warnings fail too
#   --format F       text (default) or json
#   --max-depth N    deepest PDL nesting before a warning (default 4)
#   --max-lines N    longest PDL per change before a warning (default 25)
#
# Checks: the aastack.proposal/v1 shape (codeatlas.proposal/v1 is read leniently), unique seq, step and test
# references, ids that modify / remove / move / rename must exist and ids that add must not, parents of added
# nodes, edges, PDL structure and keywords, CALL / NEW targets, requirement ids against docs/ears.
# Exit: 0 valid, 1 errors (or warnings with --strict), 2 usage.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SKILL=$(cd -P "$HERE/.." && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
# shellcheck source=../lib/propose.sh
. "$SKILL/lib/propose.sh"

usage() { sed -n '2,20p' "$0"; }
file=""; graph=""; nograph=false; root=""; strict=false; format="text"; maxdepth=4; maxlines=25
while (($#)); do
  case "$1" in
    --graph) graph="$2"; shift 2 ;;
    --no-graph) nograph=true; shift ;;
    --root) root="$2"; shift 2 ;;
    --strict) strict=true; shift ;;
    --format) format="$2"; shift 2 ;;
    --max-depth) maxdepth="$2"; shift 2 ;;
    --max-lines) maxlines="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    -*) aa_die "unknown option: $1 (see --help)" 2 ;;
    *) [[ -z "$file" ]] || aa_die "one proposal at a time" 2; file="$1"; shift ;;
  esac
done
[[ -n "$file" ]] || { usage >&2; exit 2; }
case "$format" in text|json) ;; *) aa_die "--format must be text or json" 2 ;; esac
aa_need jq awk
ap_check_json "$file"
root=$(ap_root "$root")
aa_tmpdir tmp

if $nograph; then graph=""; elif [[ -z "$graph" ]]; then graph=$(ap_default_graph "$root"); fi
if [[ -n "$graph" ]]; then [[ -f "$graph" ]] || aa_die "no such graph: $graph"; cp "$graph" "$tmp/graph.json"; else echo null > "$tmp/graph.json"; fi
ap_ears_json "$root" | jq '(. // null) | if . == null then null else map(.id) | unique end' > "$tmp/ears.json"

ap_jq -f "$SKILL/lib/validate.jq" --slurpfile graph "$tmp/graph.json" --argjson ears "$(cat "$tmp/ears.json")" \
  --argjson opts "{\"maxDepth\": $maxdepth, \"maxLines\": $maxlines}" "$file" > "$tmp/result.json" 2>"$tmp/jq.err" \
  || { cat "$tmp/jq.err" >&2; aa_die "validation failed to run"; }

errors=$(jq '.counts.errors' "$tmp/result.json"); warnings=$(jq '.counts.warnings' "$tmp/result.json")
if [[ "$format" == "json" ]]; then
  cat "$tmp/result.json"
else
  jq -r --arg file "$file" '
    "\(.id // "?") \(.title // "")  (\($file)): \(.counts.errors) error(s), \(.counts.warnings) warning(s)",
    (.findings | sort_by({error: 0, warning: 1, info: 2}[.level]) | .[] | "  \(.level | . + "       " | .[0:7]) \(.where): \(.message)")' "$tmp/result.json"
fi
if ((errors > 0)); then exit 1; fi
if $strict && ((warnings > 0)); then exit 1; fi
exit 0
