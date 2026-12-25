#!/usr/bin/env bash
# graph-check.sh — architecture tests on the code graph: import cycles, layer rules, coupling limits.
#
# Usage: graph-check.sh [--graph FILE] [--root DIR] [--rebuild] [--config FILE] [--format text|json|github]
#                       [--max-fan-out N] [--max-fan-in N] [--max-unresolved R] [--fail-on LIST] [--relations LIST]
#                       [--confidence LIST]
#   --graph FILE         graph to check (default: <root>/.aastack/out/graph.json, built when missing)
#   --root DIR           repository root (default: git top-level of the current directory)
#   --rebuild            rebuild the graph first
#   --config FILE        layer rules and limits (default: <root>/.aastack/layers.json when it exists)
#   --format F           text (default) | json | github (::error / ::warning annotations for GitHub Actions)
#   --max-fan-out N      a file may depend on at most N other files and external modules
#   --max-fan-in N       at most N files may depend on one file
#   --max-unresolved R   largest allowed share of unresolved imports: 0.2 or 20%
#   --fail-on LIST       categories that fail the check (default: cycles,layers,fan-out,fan-in,unresolved);
#                        violations of other categories are reported as warnings
#   --relations LIST     edges that count as dependencies (default: imports,calls,instantiates,renders,extends,implements)
#   --confidence LIST    only edges of these confidence tiers count (default: all). Leave out the name-based
#                        guesses (scoped,unique,ambiguous) so they cannot fail a build:
#                        --confidence local,import,resolved,external
# Checks
#   cycles      import cycles between files, directories and packages (Tarjan SCC; the shortest cycle is shown)
#   layers      layers.json: each file belongs to the first layer whose globs match; rules deny / allow /
#               denyExternal / allowExternal, and an optional order where a layer may use only later layers
#   fan-out/in  coupling limits per file
#   unresolved  share of imports the graph could not resolve (a precision signal for the graph itself)
# The config format is described in skills/aa-graph/references/architecture-checks.md.
# Exit status: 0 no failing violation; 1 failing violations; 2 the check could not run (arguments, config, graph).
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SKILL=$(cd -P "$HERE/.." && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"

usage() { awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"; }
val() { [[ $# -ge 2 && -n "$2" ]] || aa_die "$1 needs a value (see --help)" 2; }
num() { [[ "$2" =~ ^[0-9]+$ ]] || aa_die "$1 needs a whole number, got '$2'" 2; }

graph=""; root=""; rebuild=false; config=""; format="text"
maxout=""; maxin=""; maxunres=""; failon=""; relations=""; confidence=""
while (($#)); do
  case "$1" in
    --graph) val "$@"; graph="$2"; shift 2 ;;
    --root) val "$@"; root="$2"; shift 2 ;;
    --rebuild) rebuild=true; shift ;;
    --config) val "$@"; config="$2"; shift 2 ;;
    --format) val "$@"; format="$2"; shift 2 ;;
    --max-fan-out) val "$@"; num "$1" "$2"; maxout="$2"; shift 2 ;;
    --max-fan-in) val "$@"; num "$1" "$2"; maxin="$2"; shift 2 ;;
    --max-unresolved) val "$@"; maxunres="$2"; shift 2 ;;
    --fail-on) val "$@"; failon="$2"; shift 2 ;;
    --relations) val "$@"; relations="$2"; shift 2 ;;
    --confidence) val "$@"; confidence="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) aa_die "unknown argument: $1 (see --help)" 2 ;;
  esac
done
case "$format" in text|json|github) ;; *) aa_die "--format must be text, json or github" 2 ;; esac
if [[ -n "$maxunres" ]]; then
  case "$maxunres" in
    *%) p=${maxunres%\%}; [[ "$p" =~ ^[0-9]+([.][0-9]+)?$ ]] || aa_die "--max-unresolved: bad percentage '$maxunres'" 2
        maxunres=$(awk -v p="$p" 'BEGIN { printf "%.6f", p / 100 }') ;;
    *) [[ "$maxunres" =~ ^[0-9]*([.][0-9]+)?$ ]] || aa_die "--max-unresolved: give a ratio (0.2) or a percentage (20%)" 2 ;;
  esac
fi
if [[ -n "$failon" ]]; then
  for c in $(printf '%s' "$failon" | tr ',' ' '); do
    case "$c" in cycles|layers|fan-out|fan-in|unresolved|none) ;; *) aa_die "--fail-on: unknown category '$c'" 2 ;; esac
  done
fi
if [[ -n "$confidence" ]]; then
  for c in $(printf '%s' "$confidence" | tr ',' ' '); do
    case "$c" in local|import|resolved|external|manifest|scoped|unique|ambiguous) ;; *) aa_die "--confidence: unknown tier '$c'" 2 ;; esac
  done
fi
aa_need jq

# ------------------------------------------------------------------ graph and config
if [[ -n "$root" ]]; then [[ -d "$root" ]] || aa_die "not a directory: $root" 2; root=$(aa_abspath "$root"); fi
if [[ -z "$graph" ]]; then
  [[ -n "$root" ]] || root=$(aa_root .)
  graph="$(aa_out "$root")/graph.json"
  if $rebuild || [[ ! -f "$graph" ]]; then
    aa_info "building the code graph of $root"
    "$HERE/graph-build.sh" "$root" --out "$graph" --quiet >/dev/null || aa_die "graph build failed" 2
  fi
else
  if $rebuild; then
    [[ -n "$root" ]] || root=$(aa_root .)
    "$HERE/graph-build.sh" "$root" --out "$graph" --quiet >/dev/null || aa_die "graph build failed" 2
  fi
  [[ -f "$graph" ]] || aa_die "no graph at $graph" 2
fi
if [[ -z "$config" ]]; then
  [[ -n "$root" ]] || root=$(aa_root .)
  [[ -f "$root/.aastack/layers.json" ]] && config="$root/.aastack/layers.json"
fi
if [[ -n "$config" ]]; then
  [[ -f "$config" ]] || aa_die "no config at $config" 2
  cfg=$(jq -c . "$config" 2>/dev/null) || aa_die "$config is not valid JSON" 2
  # Fail early on a malformed config rather than on a confusing jq error later.
  jq -e '(.layers // []) | type == "array" and all(.[]; (.name | type) == "string" and (.paths != null))' <<<"$cfg" >/dev/null \
    || aa_die "$config: every layer needs a name and paths" 2
  jq -e '(.rules // []) | type == "array" and all(.[]; (.from | type) == "string")' <<<"$cfg" >/dev/null \
    || aa_die "$config: every rule needs a from layer" 2
else
  cfg='{}'
fi

opt=$(jq -cn --arg failon "$failon" --arg maxout "$maxout" --arg maxin "$maxin" --arg maxunres "$maxunres" --arg relations "$relations" --arg confidence "$confidence" '
  {}
  + (if $failon != "" then {failOn: ($failon | split(",") | map(select(length > 0 and . != "none")))} else {} end)
  + (if $maxout != "" then {maxFanOut: ($maxout | tonumber)} else {} end)
  + (if $maxin != "" then {maxFanIn: ($maxin | tonumber)} else {} end)
  + (if $maxunres != "" then {maxUnresolved: ($maxunres | tonumber)} else {} end)
  + (if $relations != "" then {relations: ($relations | split(",") | map(select(length > 0)))} else {} end)
  + (if $confidence != "" then {confidence: ($confidence | split(",") | map(select(length > 0)))} else {} end)')

flags=(-r); [[ "$format" == json ]] && flags=()
rc=0
jq "${flags[@]}" --argjson cfg "$cfg" --argjson opt "$opt" --arg format "$format" -f "$SKILL/lib/check.jq" "$graph" || rc=$?
# check.jq exits 1 for failing violations and 2 for a graph it cannot read; jq's own errors (2, 3, 5) mean the same.
((rc <= 1)) || rc=2
exit "$rc"
