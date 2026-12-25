#!/usr/bin/env bash
# propose-check.sh — conformance: does the implementation do what the proposal planned, and nothing else?
#
# Usage: propose-check.sh FILE [options]
#   --base REV        revision the proposal was written against (default: its base.rev, else HEAD)
#   --head REV        implemented revision (default: the working tree)
#   --root DIR        repository, or a sub-directory of one (default: git top-level of the current directory)
#   --base-graph G    use this graph for the base instead of building it from REV
#   --head-graph G    use this graph for the head instead of building it
#   --strict          exit 1 when a change is missing, partial or stale, or a symbol or edge is unplanned
#   --format F        text (default), json or md
#   --out FILE        write the report to FILE as well as stdout
#   --keep DIR        keep base.json, head.json, hunks.diff and diff.json in DIR
#
# How: the base graph is built from `git archive REV`, the head graph from the working tree (or --head REV);
# graph-diff.sh compares them with the `git diff -U0` hunks mapped to symbol spans. Each change gets a status
# (done | partial | missing | stale | n/a, see references/conformance.md); changed non-test symbols that no change
# covers and new edges that no change plans are listed as unplanned. Score = done / checkable changes.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SKILL=$(cd -P "$HERE/.." && pwd)
GRAPH_SCRIPTS=$(cd "$SKILL/../aa-graph/scripts" && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
# shellcheck source=../lib/propose.sh
. "$SKILL/lib/propose.sh"

usage() { sed -n '2,19p' "$0"; }
file=""; base=""; headrev=""; root=""; bgraph=""; hgraph=""; strict=false; format="text"; out=""; keep=""
while (($#)); do
  case "$1" in
    --base) base="$2"; shift 2 ;;
    --head) headrev="$2"; shift 2 ;;
    --root) root="$2"; shift 2 ;;
    --base-graph) bgraph="$2"; shift 2 ;;
    --head-graph) hgraph="$2"; shift 2 ;;
    --strict) strict=true; shift ;;
    --format) format="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    --keep) keep="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    -*) aa_die "unknown option: $1 (see --help)" 2 ;;
    *) [[ -z "$file" ]] || aa_die "one proposal at a time" 2; file="$1"; shift ;;
  esac
done
[[ -n "$file" ]] || { usage >&2; exit 2; }
case "$format" in text|json|md) ;; *) aa_die "--format must be text, json or md" 2 ;; esac
aa_need jq git tar awk
ap_check_json "$file"
file=$(aa_abspath "$file")
root=$(ap_root "$root")
aa_tmpdir tmp
isgit=false; git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1 && isgit=true

# ------------------------------------------------------------------ revisions
if [[ -z "$base" && -z "$bgraph" ]]; then
  base=$(jq -r '.base.rev // .base.index_rev // empty' "$file")
  if [[ -n "$base" ]] && $isgit && ! git -C "$root" rev-parse --verify --quiet "$base^{commit}" >/dev/null; then
    aa_die "base revision $base of the proposal is not in this repository: pass --base REV"
  fi
  [[ -n "$base" ]] || base=HEAD
fi
if [[ -n "$base" ]]; then
  $isgit || aa_die "$root is not a git repository: pass --base-graph and --head-graph"
  git -C "$root" rev-parse --verify --quiet "$base^{commit}" >/dev/null || aa_die "unknown revision: $base"
  base=$(git -C "$root" rev-parse --short "$base^{commit}")
fi
if [[ -n "$headrev" ]]; then
  git -C "$root" rev-parse --verify --quiet "$headrev^{commit}" >/dev/null || aa_die "unknown revision: $headrev"
  headrev=$(git -C "$root" rev-parse --short "$headrev^{commit}")
fi
prefix=""; $isgit && prefix=$(git -C "$root" rev-parse --show-prefix)

# Graph of a revision: git archive of the root's tree, then graph-build.
graph_of_rev() { # rev out
  local rev="$1" dest="$tmp/src-$1" treeish="$1"
  if [[ -n "$prefix" ]]; then treeish="$rev:${prefix%/}"; fi
  mkdir -p "$dest"
  git -C "$root" archive --format=tar "$treeish" | tar -x -C "$dest" || aa_die "git archive $treeish failed"
  "$GRAPH_SCRIPTS/graph-build.sh" "$dest" --out "$2.tmp" --quiet >/dev/null || aa_die "graph build of $rev failed"
  jq --arg rev "$rev" --arg root "$root" '.meta.rev = $rev | .meta.root = $root | .meta.name = ($root | split("/")[-1]) | .meta.dirty = false' "$2.tmp" > "$2"
}

# ------------------------------------------------------------------ graphs
if [[ -n "$bgraph" ]]; then [[ -f "$bgraph" ]] || aa_die "no such graph: $bgraph"; cp "$bgraph" "$tmp/base.json"
else aa_info "building the base graph at $base"; graph_of_rev "$base" "$tmp/base.json"; fi
if [[ -n "$hgraph" ]]; then [[ -f "$hgraph" ]] || aa_die "no such graph: $hgraph"; cp "$hgraph" "$tmp/head.json"
elif [[ -n "$headrev" ]]; then aa_info "building the head graph at $headrev"; graph_of_rev "$headrev" "$tmp/head.json"
else aa_info "building the head graph from the working tree"
  "$GRAPH_SCRIPTS/graph-build.sh" "$root" --out "$tmp/head.json" --quiet >/dev/null || aa_die "graph build of the working tree failed"
fi

# ------------------------------------------------------------------ hunks and graph diff
: > "$tmp/hunks.diff"
if $isgit && [[ -n "$base" ]]; then
  git -C "$root" diff -U0 --no-color --no-ext-diff --src-prefix=a/ --dst-prefix=b/ --relative "$base" ${headrev:+"$headrev"} -- . \
    > "$tmp/hunks.diff" || aa_die "git diff failed"
else
  aa_warn "no git revisions: body edits that keep a symbol's signature and length are not seen"
fi
"$GRAPH_SCRIPTS/graph-diff.sh" "$tmp/base.json" "$tmp/head.json" --hunks "$tmp/hunks.diff" > "$tmp/diff.json"

ap_jq -n -f "$SKILL/lib/check.jq" --slurpfile prop "$file" --slurpfile diff "$tmp/diff.json" \
  --slurpfile base "$tmp/base.json" --slurpfile head "$tmp/head.json" > "$tmp/result.json" 2>"$tmp/jq.err" \
  || { cat "$tmp/jq.err" >&2; aa_die "conformance check failed to run"; }
if [[ -n "$keep" ]]; then mkdir -p "$keep"; cp "$tmp/base.json" "$tmp/head.json" "$tmp/hunks.diff" "$tmp/diff.json" "$tmp/result.json" "$keep/"; fi

# ------------------------------------------------------------------ report
case "$format" in
  json) cp "$tmp/result.json" "$tmp/report" ;;
  text) jq -r '
    def target: if .node then "\(.node)\(if .to then " -> \(.to)" else "" end) (\(.kind // "?"))"
                else "\(.edge.from) \(.edge.relation) \(.edge.to)" end;
    def pct: if . == null then "n/a" else "\(. * 100 | round)%" end;
    "Conformance of \(.proposal.id // "?") \"\(.proposal.title // "")\": base \(.base.rev // "?") -> \(if .head.dirty then "working tree" else (.head.rev // "?") end)",
    (.changes[] | "  \(.seq // "-" | tostring | . + "    " | .[0:4]) \(.status + "        " | .[0:8]) \(.op + "            " | .[0:12]) \(target)"
       + (if (.notes | length) > 0 and .status != "done" then "\n         " + (.notes | join("; ")) else "" end)
       + ([.planned[] | select(.check == "unverified")] | if length > 0 then "\n         unverified targets: " + (map(.target) | join(", ")) else "" end)),
    (if (.unplanned | length) > 0 then "Unplanned symbols (\(.unplanned | length)):", (.unplanned[] | "  \(.change + "        " | .[0:8]) \(.kind // "?") \(.id)\(if .reasons then " (\(.reasons | join(", ")))" else "" end)") else empty end),
    (if (.unplanned_edges | length) > 0 then "Unplanned edges (\(.unplanned_edges | length)):", (.unplanned_edges[] | "  + \(.from) \(.relation) \(.to)\(if .source_changed then "" else " (source unchanged: name resolution)" end)") else empty end),
    "Score: \(.counts.done)/\(.counts.planned) done (\(.score | pct)), \(.counts.partial) partial, \(.counts.missing) missing, \(.counts.stale) stale, \(.counts.na) n/a, \(.counts.unplanned) unplanned symbol(s), \(.counts.unplanned_edges) unplanned edge(s)"' \
    "$tmp/result.json" > "$tmp/report" ;;
  md) jq -r '
    def cell: tostring | gsub("\\|"; "\\|") | gsub("\n"; " ");
    def target: if .node then "`\(.node)`\(if .to then " → `\(.to)`" else "" end)" else "`\(.edge.from)` \(.edge.relation) `\(.edge.to)`" end;
    def icon: {done: "✅ done", partial: "🟡 partial", missing: "❌ missing", stale: "⚠️ stale", "n/a": "➖ n/a"}[.] // .;
    "## Conformance: \(.proposal.id // "?") — \(.proposal.title // "" | cell)", "",
    "Base `\(.base.rev // "?")` → \(if .head.dirty then "working tree" else "`\(.head.rev // "?")`" end). **Score \(.counts.done)/\(.counts.planned)**"
      + " · \(.counts.partial) partial · \(.counts.missing) missing · \(.counts.stale) stale · \(.counts.unplanned) unplanned symbol(s) · \(.counts.unplanned_edges) unplanned edge(s)", "",
    "| Seq | Status | Op | Target | Notes |", "|---|---|---|---|---|",
    (.changes[] | "| \(.seq // "") | \(.status | icon) | \(.op) | \(target | cell) | \(.notes | join("; ") | cell) |"),
    (if (.unplanned | length) > 0 then "", "### Unplanned symbols", "", (.unplanned[] | "- \(.change) \(.kind // "") `\(.id)`\(if .reasons then " (\(.reasons | join(", ")))" else "" end)") else empty end),
    (if (.unplanned_edges | length) > 0 then "", "### Unplanned edges", "", (.unplanned_edges[] | "- `\(.from)` \(.relation) `\(.to)`\(if .source_changed then "" else " — source unchanged (name resolution)" end)") else empty end)' \
    "$tmp/result.json" > "$tmp/report" ;;
esac
cat "$tmp/report"
[[ -z "$out" ]] || cp "$tmp/report" "$out"
if $strict && [[ "$(jq -r '.ok' "$tmp/result.json")" != "true" ]]; then exit 1; fi
exit 0
