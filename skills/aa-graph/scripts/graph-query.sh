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
#   outline <file> [--depth N] [--kind K] [--limit N] skeleton of a file: imports and every symbol with its exact
#                                                    lines and signature, nested (default limit 300). Scans the
#                                                    file afresh, so it is right while you edit. Read parts by line
#   overview <dir|file|id|name> [--limit N]          what it holds, the relations between its parts, what it
#                                                    depends on and what uses it, aggregated (default limit 12)
#   changes [REF] [--depth N] [--relations R,..]     impact of a change: `git diff REF` (default HEAD: staged and
#                                                    unstaged) plus untracked files -> the symbols touched -> what
#                                                    they can break and the tests to run (rebuilds a stale graph)
#   view <id|name>... [--changed [--base REF]]       a slice of the graph as a Mermaid flowchart: the named nodes
#        [--depth N] [--direction both|in|out]       (or the changed symbols) and their neighbours, at most
#        [--level symbol|file] [--limit N]           --limit nodes (default 30); --format text for a list
#        [--relations R,..] [--format mermaid|text]  (depth 1, both directions, symbol level by default)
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
format=""; direction=""; level=""; base=""; changed=false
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
    --format) val "$@"; case "$2" in mermaid|text) format="$2" ;; *) aa_die "--format: mermaid or text" ;; esac; shift 2 ;;
    --direction) val "$@"; case "$2" in both|in|out) direction="$2" ;; *) aa_die "--direction: both, in or out" ;; esac; shift 2 ;;
    --level) val "$@"; case "$2" in symbol|file) level="$2" ;; *) aa_die "--level: symbol or file" ;; esac; shift 2 ;;
    --base) val "$@"; base="$2"; shift 2 ;;
    --changed) changed=true; shift ;;
    -h|--help) usage; exit 0 ;;
    --) shift; while (($#)); do if [[ -z "$cmd" ]]; then cmd="$1"; else args+=("$1"); fi; shift; done ;;
    -*) aa_die "unknown option: $1 (see --help)" ;;
    *) if [[ -z "$cmd" ]]; then cmd="$1"; else args+=("$1"); fi; shift ;;
  esac
done
[[ -n "$cmd" ]] || { usage; exit 1; }

nargs=${#args[@]}
case "$cmd" in
  find|node|callers|callees|impact|deps|context|overview) ((nargs == 1)) || aa_die "usage: graph-query.sh $cmd <id|name>" ;;
  outline) ((nargs == 1)) || aa_die "usage: graph-query.sh outline <file>" ;;
  changes) ((nargs <= 1)) || aa_die "usage: graph-query.sh changes [REF]"; ((nargs == 1)) && base="${args[0]}" ;;
  view) if $changed; then ((nargs == 0)) || aa_die "view --changed takes no names"
        else ((nargs >= 1)) || aa_die "usage: graph-query.sh view <id|name>... | view --changed"; fi ;;
  path) ((nargs == 2)) || aa_die "usage: graph-query.sh path <from> <to>" ;;
  stats|externals|orphans) ((nargs == 0)) || aa_die "usage: graph-query.sh $cmd (takes no arguments)" ;;
  *) aa_die "unknown command: $cmd (see --help)" ;;
esac
aa_need jq

# ------------------------------------------------------------------ the graph
if [[ -n "$root" ]]; then [[ -d "$root" ]] || aa_die "not a directory: $root"; root=$(aa_abspath "$root"); fi
aa_tmpdir qtmp
extra='{}'

# outline: scan just this file now (every file is still listed, so its imports resolve).
if [[ "$cmd" == outline ]]; then
  [[ -n "$root" ]] || root=$(aa_root .)
  f="${args[0]}"
  if [[ -e "$f" ]]; then f=$(aa_abspath "$f"); f="${f#"$root"/}"; fi
  f="${f#./}"
  [[ -f "$root/$f" ]] || aa_die "no such file in $root: $f"
  "$HERE/graph-build.sh" "$root" --only "$f" --keep-facts --out "$qtmp/graph.json" --quiet >/dev/null || aa_die "graph build failed"
  graph="$qtmp/graph.json"; args=("$f")
  # One entry per import statement: facts of one module on adjacent lines are one statement; its
  # first line is the nearest line above that names the module (`from x import (` before its names).
  jq -rs --arg f "$f" '
    [.[] | select(.t == "import" and .f == $f)] | sort_by(.l)
    | reduce .[] as $i ([]; if length > 0 and .[-1].src == $i.src and $i.l - .[-1].e <= 1
                            then .[-1].e = ([.[-1].e, $i.e] | max) | .[-1].names += [$i.n // empty]
                            else . + [{l: $i.l, e: $i.e, src: ($i.src // ""), names: [$i.n // empty]}] end)
    | .[] | "\(.l)\t\(.e)\t\(.src | gsub("^[\"'"'"'`<]+|[\"'"'"'`>]+$"; ""))\t\(.names | unique | join(","))"' "$qtmp/facts.jsonl" > "$qtmp/imp.tsv"
  awk -F'\t' '
    FILENAME == ARGV[1] { n++; l[n] = $1; e[n] = $2; m[n] = $3; nm[n] = $4; next }   # (NR == FNR breaks on an empty list)
    { src[FNR] = $0 }
    END {
      for (i = 1; i <= n; i++) {
        s = l[i]
        if (m[i] != "" && index(src[s], m[i]) == 0)
          for (k = 1; k <= 20 && s - k >= 1; k++) if (index(src[s - k], m[i]) > 0) { s = s - k; break }
        t = src[s]; gsub(/^[ \t]+|[ \t\r]+$/, "", t)
        print s "\t" e[i] "\t" substr(t, 1, 140) "\t" nm[i]
      }
    }' "$qtmp/imp.tsv" "$root/$f" > "$qtmp/imptext.tsv"
  extra=$(jq -Rn --rawfile b "$qtmp/imptext.tsv" '
    {imports: [$b | split("\n")[] | select(length > 0) | split("\t")
               | {line: (.[0] | tonumber), endLine: (.[1] | tonumber), text: .[2],
                  names: ((.[3] // "") | split(",") | map(select(length > 0)))}]}')
fi

# changes / view --changed: what `git diff -U0 BASE` and the untracked files touch, by new-side line.
if [[ "$cmd" == changes || ( "$cmd" == view && "$changed" == true ) ]]; then
  [[ -n "$root" ]] || root=$(aa_root .)
  aa_need git
  [[ -n "$base" ]] || base=HEAD
  git -C "$root" rev-parse --verify --quiet "${base%%..*}^{commit}" >/dev/null 2>&1 || [[ "$base" == *..* ]] \
    || aa_die "not a commit: $base (a repository needs one commit to diff against)"
  git -C "$root" diff -U0 --no-color --no-ext-diff --no-renames --relative "$base" -- > "$qtmp/diff.txt" || aa_die "git diff $base failed"
  awk '
    /^diff --git / { path = ""; status = "modified"; next }
    /^--- / { old = substr($0, 5); next }
    /^\+\+\+ / {
      p = substr($0, 5)
      if (p == "/dev/null") { status = "deleted"; path = substr(old, 3); print path "\tdeleted\t1\t1" }
      else { path = substr(p, 3); if (old == "/dev/null") status = "new" }
      next }
    /^@@ / && path != "" && status != "deleted" {
      split($3, nw, ","); c = nw[1] + 0; sub(/^\+/, "", nw[1]); c = nw[1] + 0
      d = (nw[2] == "" ? 1 : nw[2] + 0)
      if (d == 0) { a = (c < 1 ? 1 : c); b = a } else { a = c; b = c + d - 1 }
      print path "\t" status "\t" a "\t" b }' "$qtmp/diff.txt" > "$qtmp/changes.tsv"
  git -C "$root" ls-files --others --exclude-standard 2>/dev/null | awk '{ print $0 "\tnew\t1\t1000000000" }' >> "$qtmp/changes.tsv"
  # aastack's own output (.aastack/out) is not a change to the code
  awk -F'\t' '$1 !~ /^\.aastack\//' "$qtmp/changes.tsv" > "$qtmp/changes.keep" && mv "$qtmp/changes.keep" "$qtmp/changes.tsv"
  # a stale graph would put the changed lines in the wrong symbols
  if [[ -z "$graph" && "$rebuild" == false ]]; then
    g="$(aa_out "$root")/graph.json"
    if [[ -f "$g" ]]; then
      while IFS=$'\t' read -r p _ _ _; do
        if [[ -f "$root/$p" && "$root/$p" -nt "$g" ]]; then rebuild=true; break; fi
      done < "$qtmp/changes.tsv"
    fi
  fi
  extra=$(jq -Rn --arg base "$base" --rawfile c "$qtmp/changes.tsv" '
    {base: $base, changes: ([$c | split("\n")[] | select(length > 0) | split("\t")
      | {path: .[0], status: .[1], r: [(.[2] | tonumber), (.[3] | tonumber)]}]
      | group_by(.path) | map({path: .[0].path, status: .[0].status, ranges: (map(.r) | unique)}))}')
fi
if [[ -z "$graph" ]]; then
  [[ -n "$root" ]] || root=$(aa_root .)
  $rebuild && [[ "$cmd" == changes || "$cmd" == view ]] && aa_info "the graph is older than the changed files: rebuilding it"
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
  --arg relations "$relations" --arg eco "$eco" --arg budget "$budget" --argjson extra "$extra" \
  --arg format "$format" --arg direction "$direction" --arg level "$level" '
  {json: $json}
  + (if $kind != "" then {kind: $kind} else {} end)
  + (if $lang != "" then {lang: $lang} else {} end)
  + (if $limit != "" then {limit: ($limit | tonumber)} else {} end)
  + (if $depth != "" then {depth: ($depth | tonumber)} else {} end)
  + (if $relations != "" then {relations: ($relations | split(",") | map(select(length > 0)))} else {} end)
  + (if $eco != "" then {eco: $eco} else {} end)
  + (if $budget != "" then {budget: ($budget | tonumber)} else {} end)
  + (if $format != "" then {format: $format} else {} end)
  + (if $direction != "" then {direction: $direction} else {} end)
  + (if $level != "" then {level: $level} else {} end)
  + $extra')

flags=(-r); $json && flags=()
rc=0
jq "${flags[@]}" --arg cmd "$cmd" --argjson args "$argsjson" --argjson opt "$opt" -f "$SKILL/lib/query.jq" "$graph" || rc=$?
exit "$rc"
