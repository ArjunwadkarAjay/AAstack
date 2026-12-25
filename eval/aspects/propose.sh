#!/usr/bin/env bash
# propose.sh — two checks of aa-propose: (1) conformance accuracy: on implementations with a known
# answer (full, partial, unplanned extra work, nothing done) does propose-check score them right?
# (2) size: how many tokens a reviewer reads for the design-level proposal vs a CodeAtlas-style one
# that embeds the code diff of every change.
#
# Usage: propose.sh [--cases FILE] [--case NAME] [--codeatlas FILE] [--reading-cost] [--json OUT]
#   --cases FILE      cases TSV (default eval/aspects/propose-cases.tsv; columns documented there)
#   --case NAME       run one case
#   --codeatlas FILE  a real CodeAtlas-style proposal of the same feature to size as well
#                     (default skills/aa-propose/examples/codeatlas-proposal.json when present)
#   --reading-cost    sizes only: skip the conformance checker
#   --json OUT        default eval/runs/aspects/propose.json
# Environment: EVAL_PROPOSE_CHECK_CMD  checker command; the proposal path, --base REV and --format json
#                                      are appended (default: skills/aa-propose/scripts/propose-check.sh)
#
# Each case builds a temp git repo: the base tree is committed, the overlays are copied over it and left
# in the working tree (the checker's default head). Sizes use tokens ~ characters / 4 of compact JSON;
# the CodeAtlas-style size adds to each change the `git diff -U3` hunks of the file it names.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/eval-common.sh
. "$HERE/../lib/eval-common.sh"

cases="$HERE/propose-cases.tsv"; only=""; codeatlas=""; json=""; sizes_only=false
while (($#)); do
  case "$1" in
    --cases) cases="$2"; shift 2 ;;
    --case) only="$2"; shift 2 ;;
    --codeatlas) codeatlas="$2"; shift 2 ;;
    --reading-cost) sizes_only=true; shift ;;
    --json) json="$2"; shift 2 ;;
    -h|--help) ev_usage "$0"; exit 0 ;;
    *) aa_die "unknown argument: $1 (see --help)" ;;
  esac
done
aa_need jq git awk
[[ -f "$cases" ]] || aa_die "cases file not found: $cases"
[[ -n "$codeatlas" ]] || { [[ -f "$AASTACK_HOME/skills/aa-propose/examples/codeatlas-proposal.json" ]] && codeatlas="$AASTACK_HOME/skills/aa-propose/examples/codeatlas-proposal.json"; }
[[ -n "$json" ]] || json="$EVAL_RUNS/aspects/propose.json"
mkdir -p "$(dirname "$json")"
check_cmd="${EVAL_PROPOSE_CHECK_CMD:-bash $AASTACK_HOME/skills/aa-propose/scripts/propose-check.sh}"
aa_tmpdir tmp

abs() { case "$1" in /*) printf '%s' "$1" ;; *) printf '%s/%s' "$AASTACK_HOME" "$1" ;; esac; }
expect_ok() { # VALUE EXPR -> 0 when VALUE satisfies EXPR (=1, <1, >=1, -)
  [[ "$2" == "-" || -z "$2" ]] && return 0
  [[ "$1" == "null" || -z "$1" ]] && return 1
  awk -v v="$1" -v e="$2" 'BEGIN {
    op = e; sub(/[0-9.]+$/, "", op); x = substr(e, length(op) + 1) + 0; v += 0
    ok = (op == "=" || op == "==") ? (v == x) : (op == "<") ? (v < x) : (op == "<=") ? (v <= x) : (op == ">") ? (v > x) : (op == ">=") ? (v >= x) : 0
    exit(ok ? 0 : 1) }'
}
tokens() { jq -c . "$1" | awk '{ n += length($0) } END { printf "%d", (n + 3) / 4 }'; }
# the file a change is about: node id (string or {id}), else the edge's from, before any "::Symbol"
tf='def tfile: ((if (.node | type) == "object" then .node.id elif .node then .node elif .edge then .edge.from else .id end) // "")
  | tostring | (split("::")[0] // "");'


: > "$tmp/rows.jsonl"; : > "$tmp/sizes.jsonl"
while IFS="$(printf '\t')" read -r name base overlays proposal escore eunpl; do
  case "$name" in ""|\#*) continue ;; esac
  [[ -z "$only" || "$name" == "$only" ]] || continue
  b=$(abs "$base"); p=$(abs "$proposal")
  if [[ ! -d "$b" || ! -f "$p" ]]; then aa_warn "$name: base or proposal missing; skipped"; continue; fi
  w="$tmp/case-$name"; mkdir -p "$w"; cp -R "$b/." "$w/"
  (cd "$w" && git init -q . && git add -A && git -c user.email=eval@example.invalid -c user.name=aastack-eval commit -q -m base)
  rev=$(git -C "$w" rev-parse HEAD)
  missing_overlay=false
  if [[ "$overlays" != "-" && -n "$overlays" ]]; then
    for o in $(printf '%s' "$overlays" | tr ',' ' '); do
      od=$(abs "$o"); [[ -d "$od" ]] || { missing_overlay=true; break; }
      cp -R "$od/." "$w/"
    done
  fi
  $missing_overlay && { aa_warn "$name: overlay $o missing; skipped"; continue; }
  st=0
  if $sizes_only; then printf '{"skipped": true}\n' > "$tmp/$name.json"; else
  # shellcheck disable=SC2086  # the checker command is split on purpose
  (cd "$w" && $check_cmd "$p" --base "$rev" --format json) > "$tmp/$name.json" 2> "$tmp/$name.err" || st=$?
  fi
  if $sizes_only; then :
  elif ! jq -e 'type == "object"' "$tmp/$name.json" >/dev/null 2>&1; then
    aa_warn "$name: checker gave no JSON (exit $st): $(head -c 300 "$tmp/$name.err")"
    jq -n -c --arg n "$name" --argjson st "$st" '{case: $n, ok: false, error: "checker failed", exit_status: $st}' >> "$tmp/rows.jsonl"
    continue
  fi
  if ! $sizes_only; then
    score=$(jq -r '.score // "null"' "$tmp/$name.json"); unpl=$(jq -r '(.counts.unplanned // (.unplanned | length?) // "null")' "$tmp/$name.json")
    ok=true; expect_ok "$score" "$escore" || ok=false; expect_ok "$unpl" "$eunpl" || ok=false
    # recall = planned and done / planned; precision = planned and done / everything done (planned + unplanned)
    jq -c --arg n "$name" --arg es "$escore" --arg eu "$eunpl" --argjson ok "$ok" --argjson st "$st" \
      '(.counts // {}) as $k
       | {case: $n, ok: $ok, exit_status: $st, expect: {score: $es, unplanned: $eu}, score: .score, counts: .counts,
          recall: (if ($k.planned // 0) == 0 then null else (($k.done // 0) / $k.planned) end),
          precision: (if (($k.done // 0) + ($k.unplanned // 0)) == 0 then null else (($k.done // 0) / (($k.done // 0) + ($k.unplanned // 0))) end),
          statuses: [(.changes // [])[] | .status] | group_by(.) | map({key: .[0], value: length}) | from_entries}' "$tmp/$name.json" >> "$tmp/rows.jsonl"
    aa_info "$name: score $score, unplanned $unpl -> $($ok && echo as expected || echo UNEXPECTED)"
  fi

  # size: the proposal as written vs the same proposal with the code diff of every change embedded
  git -C "$w" add -A >/dev/null 2>&1
  jq -r "$tf"' [(.changes // [])[] | tfile | select(length > 0)] | unique | .[]' "$p" > "$tmp/$name.files"
  : > "$tmp/$name.diffs.jsonl"
  while IFS= read -r f; do
    git -C "$w" diff --cached -U3 --no-renames "$rev" -- "$f" > "$tmp/$name.d" 2>/dev/null || true
    jq -n -c --arg f "$f" --rawfile d "$tmp/$name.d" '{key: $f, value: $d}' >> "$tmp/$name.diffs.jsonl"
  done < "$tmp/$name.files"
  jq -s 'from_entries' "$tmp/$name.diffs.jsonl" > "$tmp/$name.diffs.json"
  jq --slurpfile d "$tmp/$name.diffs.json" "$tf"' .changes = [(.changes // [])[] | . + {code_diff: ($d[0][tfile] // "")}]' "$p" > "$tmp/$name.embedded.json"
  jq -n -c --arg n "$name" --argjson a "$(tokens "$p")" --argjson e "$(tokens "$tmp/$name.embedded.json")" \
    '{case: $n, aastack_tokens: $a, diff_embedded_tokens: $e, ratio: (if $a == 0 then null else ($e / $a) end)}' >> "$tmp/sizes.jsonl"
done < "$cases"
[[ -s "$tmp/rows.jsonl" || ( $sizes_only && -s "$tmp/sizes.jsonl" ) ]] || aa_die "no case ran (missing fixtures? see $cases)"

ca='null'; [[ -n "$codeatlas" && -f "$codeatlas" ]] && ca=$(jq -n -c --arg f "${codeatlas#"$AASTACK_HOME"/}" --argjson t "$(tokens "$codeatlas")" '{file: $f, tokens: $t}')
jq -n --slurpfile rows "$tmp/rows.jsonl" --slurpfile sizes "$tmp/sizes.jsonl" --argjson ca "$ca" --arg cmd "$check_cmd" '
  {format: "aastack.eval-aspect/v1", aspect: "propose", checker: $cmd, cases: ($rows | length),
   conformance_accuracy: (if ($rows | length) == 0 then null else (($rows | map(select(.ok)) | length) / ($rows | length)) end),
   failed: [$rows[] | select(.ok | not) | .case], per_case: $rows, sizes: $sizes, codeatlas_example: $ca}' > "$json"
jq -r 'def p2: if . == null then "–" else ((. * 100 | round) / 100 | tostring) end;
  (if .cases > 0 then "| case | expected score | score | expected unplanned | unplanned | recall | precision | as expected |", "|---|---|---:|---|---:|---:|---:|---|",
  (.per_case[] | "| \(.case) | \(.expect.score // "–") | \(.score // "–") | \(.expect.unplanned // "–") | \(.counts.unplanned // "–") | \(.recall | p2) | \(.precision | p2) | \(if .ok then "yes" else "NO" end) |"),
  "" else empty end), "| case | aastack proposal tokens | with code diffs embedded | ratio |", "|---|---:|---:|---:|",
  (.sizes[] | "| \(.case) | \(.aastack_tokens) | \(.diff_embedded_tokens) | \(if .ratio == null then "–" else ((.ratio * 100 | round) / 100 | tostring) + "x" end) |"),
  (if .codeatlas_example then "", "CodeAtlas example \(.codeatlas_example.file): \(.codeatlas_example.tokens) tokens" else empty end),
  (if .conformance_accuracy == null then empty else "", "conformance accuracy: \(.conformance_accuracy * 100 | round)% of \(.cases) case(s)" end)' "$json"
aa_ok "details: $json"
