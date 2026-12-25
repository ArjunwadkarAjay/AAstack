#!/usr/bin/env bash
# graph-diff.sh — compare two code graphs (aastack.graph/v1) and say which symbols and relations changed.
#
# Usage: graph-diff.sh BASE.json HEAD.json [options]
#   --hunks FILE     `git diff -U0` output ("-" for stdin); maps changed lines to the symbols around them
#   --git RANGE      compute the hunks with git instead: REV (vs the working tree) or A..B
#   --root DIR       repository for --git (default: the current directory)
#   --format F       json (default) or text
#   --out FILE       write there instead of stdout
#
# Output (json): aastack.graph-diff/v1 — {format, base, head, summary, nodes: {added, removed, changed},
# edges: {added, removed}}; changed nodes carry reasons: kind | parent | signature | span | hunk.
# Without hunks, body edits that keep a symbol's signature and line count are not seen.
# Examples:
#   graph-diff.sh base.json .aastack/out/graph.json --git HEAD~1 --format text
#   git diff -U0 main | graph-diff.sh main.json head.json --hunks -
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SKILL=$(cd -P "$HERE/.." && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"

usage() { sed -n '2,18p' "$0"; }
base=""; head=""; hunks=""; range=""; root="."; format="json"; out=""
while (($#)); do
  case "$1" in
    --hunks) hunks="$2"; shift 2 ;;
    --git) range="$2"; shift 2 ;;
    --root) root="$2"; shift 2 ;;
    --format) format="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    -*) aa_die "unknown option: $1 (see --help)" ;;
    *) if [[ -z "$base" ]]; then base="$1"; elif [[ -z "$head" ]]; then head="$1"; else aa_die "too many arguments"; fi; shift ;;
  esac
done
[[ -n "$base" && -n "$head" ]] || { usage >&2; exit 2; }
[[ -f "$base" ]] || aa_die "no such graph: $base"
[[ -f "$head" ]] || aa_die "no such graph: $head"
case "$format" in json|text) ;; *) aa_die "--format must be json or text" ;; esac
[[ -z "$hunks" || -z "$range" ]] || aa_die "use either --hunks or --git"
aa_need jq awk
aa_tmpdir tmp

# ------------------------------------------------------------------ hunks -> JSON
: > "$tmp/diff.txt"
if [[ -n "$range" ]]; then
  aa_need git
  if [[ "$range" == *..* ]]; then
    git -C "$root" diff -U0 --no-color --no-ext-diff --src-prefix=a/ --dst-prefix=b/ --relative "${range%%..*}" "${range##*..}" -- . > "$tmp/diff.txt" \
      || aa_die "git diff $range failed in $root"
  else
    git -C "$root" diff -U0 --no-color --no-ext-diff --src-prefix=a/ --dst-prefix=b/ --relative "$range" -- . > "$tmp/diff.txt" \
      || aa_die "git diff $range failed in $root"
  fi
elif [[ "$hunks" == "-" ]]; then
  cat > "$tmp/diff.txt"
elif [[ -n "$hunks" ]]; then
  [[ -f "$hunks" ]] || aa_die "no such diff file: $hunks"
  cp "$hunks" "$tmp/diff.txt"
fi
# One TSV row per hunk: old-path new-path old-start old-count new-start new-count.
awk '
function path(s) {
  sub(/\t.*$/, "", s)                       # git appends a tab after names with spaces
  if (s ~ /^".*"$/) s = substr(s, 2, length(s) - 2)
  if (s == "/dev/null") return ""
  sub(/^[ab]\//, "", s); return s
}
/^diff --git / { old = ""; new = ""; next }
/^--- /  { old = path(substr($0, 5)); next }
/^\+\+\+ / { new = path(substr($0, 5)); next }
/^@@ / {
  n1 = split($2, o, ","); n2 = split($3, w, ",")
  a = substr(o[1], 2) + 0; b = (n1 > 1 ? o[2] + 0 : 1)
  c = substr(w[1], 2) + 0; d = (n2 > 1 ? w[2] + 0 : 1)
  printf "%s\t%s\t%d\t%d\t%d\t%d\n", old, new, a, b, c, d
}' "$tmp/diff.txt" > "$tmp/hunks.tsv"
jq -R -s 'split("\n") | map(select(length > 0) | split("\t")
  | {old: .[0], new: .[1], a: (.[2] | tonumber), b: (.[3] | tonumber), c: (.[4] | tonumber), d: (.[5] | tonumber)})' \
  "$tmp/hunks.tsv" > "$tmp/hunks.json"

# ------------------------------------------------------------------ diff
jq -n -f "$SKILL/lib/diff.jq" --slurpfile base "$base" --slurpfile head "$head" --slurpfile hunks "$tmp/hunks.json" \
  > "$tmp/out.json" 2>"$tmp/jq.err" || { cat "$tmp/jq.err" >&2; aa_die "graph diff failed (are both files aastack.graph/v1?)"; }

if [[ "$format" == "text" ]]; then
  jq -r '
    def k: .kind // "node";
    "graph diff \(.base.rev // "?") -> \(.head.rev // "?")\(if .head.dirty then " (dirty)" else "" end): "
      + "nodes +\(.summary.nodesAdded) -\(.summary.nodesRemoved) ~\(.summary.nodesChanged), "
      + "edges +\(.summary.edgesAdded) -\(.summary.edgesRemoved), \(.summary.hunks) hunks",
    (.nodes.added[] | "+ \(k) \(.id)"),
    (.nodes.removed[] | "- \(k) \(.id)"),
    (.nodes.changed[] | "~ \(k) \(.id) (\(.reasons | join(", ")))"),
    (.edges.added[] | "+ \(.relation) \(.from) -> \(.to)"),
    (.edges.removed[] | "- \(.relation) \(.from) -> \(.to)")' "$tmp/out.json" > "$tmp/out.txt"
  if [[ -n "$out" ]]; then cp "$tmp/out.txt" "$out"; else cat "$tmp/out.txt"; fi
else
  if [[ -n "$out" ]]; then cp "$tmp/out.json" "$out"; else cat "$tmp/out.json"; fi
fi
