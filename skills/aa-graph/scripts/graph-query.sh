#!/usr/bin/env bash
# graph-query.sh — ask the code graph: where is X, who calls X, what breaks if X changes.
#
# Usage: graph-query.sh [--graph FILE] [--root DIR] [--rebuild] [--json] <command> [args] [options]
#
# Commands
#   find <text> [--kind K] [--lang L] [--limit N]    nodes by name: exact > prefix > substring > id (default 20)
#   node <id|name>                                   all fields, children, incoming and outgoing edges by relation
#   callers <id|name> [--depth N]                    who calls / instantiates / renders it, as a tree (default depth 2)
#   callees <id|name> [--depth N]                    what it calls / instantiates / renders
#   impact <id|name> [--depth N] [--relations R,..]  reverse transitive closure: affected symbols, files and tests
#                                                    (default depth 3; calls,instantiates,renders,imports,extends,implements)
#   deps <file|dir|package>                          imports out and in, external modules (purls), declared dependencies
#   path <from> <to>                                 shortest dependency path between two nodes
#   stats                                            counts, edge confidence, top fan-in and fan-out
#   externals [--eco E]                              third-party modules: purls, users, members used, manifests
#   orphans                                          unexported symbols nothing references; files nothing imports
#   context <id|name|file> [--budget N]              compact summary for a prompt, at most N lines (default 40)
#
# Options
#   --graph FILE   graph to read (default: <root>/.aastack/out/graph.json, built when missing)
#   --root DIR     repository root (default: git top-level of the current directory)
#   --rebuild      rebuild the graph first (graph-build.sh)
#   --json         print JSON instead of text
# A node can be named by id (src/a.ts::Cart.add), partial path (a.ts::Cart.add, lib/a.ts) or bare name (add).
# Exit status: 0 ok; 1 not found, no path or error; 2 ambiguous name (the candidates are printed).
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SKILL=$(cd -P "$HERE/.." && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"

usage() { awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"; }
val() { [[ $# -ge 2 && -n "$2" ]] || aa_die "$1 needs a value (see --help)"; }
num() { [[ "$2" =~ ^[0-9]+$ ]] || aa_die "$1 needs a whole number, got '$2'"; }

graph=""; root=""; rebuild=false; json=false; cmd=""; args=()
kind=""; lang=""; limit=""; depth=""; relations=""; eco=""; budget=""
while (($#)); do
  case "$1" in
    --graph) val "$@"; graph="$2"; shift 2 ;;
    --root) val "$@"; root="$2"; shift 2 ;;
    --rebuild) rebuild=true; shift ;;
    --json) json=true; shift ;;
    --kind) val "$@"; kind="$2"; shift 2 ;;
    --lang) val "$@"; lang="$2"; shift 2 ;;
    --limit) val "$@"; num "$1" "$2"; limit="$2"; shift 2 ;;
    --depth) val "$@"; num "$1" "$2"; depth="$2"; shift 2 ;;
    --relations) val "$@"; relations="$2"; shift 2 ;;
    --eco) val "$@"; eco="$2"; shift 2 ;;
    --budget) val "$@"; num "$1" "$2"; budget="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    --) shift; while (($#)); do if [[ -z "$cmd" ]]; then cmd="$1"; else args+=("$1"); fi; shift; done ;;
    -*) aa_die "unknown option: $1 (see --help)" ;;
    *) if [[ -z "$cmd" ]]; then cmd="$1"; else args+=("$1"); fi; shift ;;
  esac
done
[[ -n "$cmd" ]] || { usage; exit 1; }

nargs=${#args[@]}
case "$cmd" in
  find|node|callers|callees|impact|deps|context) ((nargs == 1)) || aa_die "usage: graph-query.sh $cmd <id|name>" ;;
  path) ((nargs == 2)) || aa_die "usage: graph-query.sh path <from> <to>" ;;
  stats|externals|orphans) ((nargs == 0)) || aa_die "usage: graph-query.sh $cmd (takes no arguments)" ;;
  *) aa_die "unknown command: $cmd (see --help)" ;;
esac
aa_need jq

# ------------------------------------------------------------------ the graph
if [[ -n "$root" ]]; then [[ -d "$root" ]] || aa_die "not a directory: $root"; root=$(aa_abspath "$root"); fi
if [[ -z "$graph" ]]; then
  [[ -n "$root" ]] || root=$(aa_root .)
  graph="$(aa_out "$root")/graph.json"
  if $rebuild || [[ ! -f "$graph" ]]; then
    aa_info "building the code graph of $root"
    "$HERE/graph-build.sh" "$root" --out "$graph" --quiet >/dev/null || aa_die "graph build failed"
  fi
else
  if $rebuild; then
    [[ -n "$root" ]] || root=$(aa_root .)
    "$HERE/graph-build.sh" "$root" --out "$graph" --quiet >/dev/null || aa_die "graph build failed"
  fi
  [[ -f "$graph" ]] || aa_die "no graph at $graph (build one: aastack graph build)"
fi

# ------------------------------------------------------------------ run
if ((nargs > 0)); then argsjson=$(jq -cn '$ARGS.positional' --args "${args[@]}"); else argsjson='[]'; fi
opt=$(jq -cn --argjson json "$json" --arg kind "$kind" --arg lang "$lang" --arg limit "$limit" --arg depth "$depth" \
  --arg relations "$relations" --arg eco "$eco" --arg budget "$budget" '
  {json: $json}
  + (if $kind != "" then {kind: $kind} else {} end)
  + (if $lang != "" then {lang: $lang} else {} end)
  + (if $limit != "" then {limit: ($limit | tonumber)} else {} end)
  + (if $depth != "" then {depth: ($depth | tonumber)} else {} end)
  + (if $relations != "" then {relations: ($relations | split(",") | map(select(length > 0)))} else {} end)
  + (if $eco != "" then {eco: $eco} else {} end)
  + (if $budget != "" then {budget: ($budget | tonumber)} else {} end)')

flags=(-r); $json && flags=()
rc=0
jq "${flags[@]}" --arg cmd "$cmd" --argjson args "$argsjson" --argjson opt "$opt" -f "$SKILL/lib/query.jq" "$graph" || rc=$?
exit "$rc"
