#!/usr/bin/env bash
# localization.sh — does the code graph help find the code a fix must change? (no LLM, deterministic)
#
# Usage: localization.sh --data FILE [--limit N] [--ids FILE] [--seeds M] [--alpha A] [--json OUT]
#        localization.sh --data FILE --coverage [...]               (graph coverage of gold edits only)
#        localization.sh --gold-only --patch FILE --graph FILE      (print gold files/functions)
#   --data FILE     SWE-bench style JSONL (instance_id, repo, base_commit, problem_statement, patch)
#   --limit N       first N instances; --ids FILE: only these instance ids
#   --repo-dir DIR  use this checkout (single-instance runs; skips cloning)
#   --graph FILE    use this graph.json instead of building one
#   --seeds M       top lexical files whose graph neighbours are boosted (default 5)
#   --alpha A       weight of the graph boost (default 0.5)
#   --json OUT      write the summary JSON here (default eval/runs/aspects/localization.json)
#   --coverage      skip the ranking; report how many changed lines of the gold patches fall inside a
#                   graph symbol (function, method, class, ...) span, the graph's coverage of real fixes
#
# Per instance: clone at base_commit (cached in $EVAL_WORK/_localization/ID), build the aa-graph, take
# gold files from the gold patch and gold functions by mapping changed old lines to the innermost
# enclosing function/method of the base graph. Rank files two ways: lexical = BM25 of issue terms
# over file contents and path tokens; graph = lexical plus a boost for graph neighbours (imports,
# calls, instantiates, extends) of the top lexical files. Functions are ranked by their file's score
# plus a name match. Reports Acc@k = share of instances whose gold set is entirely inside the top k
# (files: k = 1, 5, 10; functions: k = 5, 10), plus the looser "any gold in top k" in the JSON.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/eval-common.sh
. "$HERE/../lib/eval-common.sh"
L="$HERE/lib"

data=""; limit=""; ids=""; repo_dir=""; graph=""; seeds=5; alpha=0.5; json=""; gold_only=false; patch=""; coverage=false
while (($#)); do
  case "$1" in
    --data) data="$2"; shift 2 ;;
    --limit) limit="$2"; shift 2 ;;
    --ids) ids="$2"; shift 2 ;;
    --repo-dir) repo_dir="$2"; shift 2 ;;
    --graph) graph="$2"; shift 2 ;;
    --seeds) seeds="$2"; shift 2 ;;
    --alpha) alpha="$2"; shift 2 ;;
    --json) json="$2"; shift 2 ;;
    --gold-only) gold_only=true; shift ;;
    --coverage) coverage=true; shift ;;
    --patch) patch="$2"; shift 2 ;;
    -h|--help) ev_usage "$0"; exit 0 ;;
    *) aa_die "unknown argument: $1 (see --help)" ;;
  esac
done
aa_need jq awk git

# gold FILE_WITH_PATCH GRAPH -> JSON {files, functions, changed_lines}
gold() {
  local lines
  lines=$(awk -f "$L/patch-lines.awk" "$1")
  if [[ -n "$2" && -f "$2" ]]; then
    jq -c --arg lines "$lines" -f "$L/gold.jq" "$2"
  else
    printf '%s\n' "$lines" | awk -F'\t' '$1 == "F" { print $2 }' | jq -R -s -c '{files: (split("\n") | map(select(length > 0))), functions: [], changed_lines: null}'
  fi
}

if $gold_only; then
  [[ -f "$patch" ]] || aa_die "--gold-only needs --patch FILE"
  gold "$patch" "$graph"
  exit 0
fi

[[ -n "$data" && -f "$data" ]] || aa_die "--data FILE is required"
[[ -n "$json" ]] || json="$EVAL_RUNS/aspects/localization.json"
mkdir -p "$(dirname "$json")"
aa_tmpdir tmp

jq -r .instance_id "$data" > "$tmp/ids.txt"
if [[ -n "$ids" ]]; then grep -F -x -f "$ids" "$tmp/ids.txt" > "$tmp/i2" || true; mv "$tmp/i2" "$tmp/ids.txt"; fi
if [[ -n "$limit" ]]; then head -n "$limit" "$tmp/ids.txt" > "$tmp/i2"; mv "$tmp/i2" "$tmp/ids.txt"; fi
: > "$tmp/per-instance.jsonl"

code_re='\.(py|pyi|js|jsx|mjs|cjs|ts|tsx|mts|cts|java|kt|kts|scala|go|rb|php|rs|c|h|cc|cpp|cxx|hpp|hh|cs|swift|m|mm|lua|ex|exs|hs|dart|sol|sh|bash|pl|r|jl)$'

while IFS= read -r id; do
  [[ -n "$id" ]] || continue
  T="$tmp/$(ev_slug "$id")"; mkdir -p "$T"
  ev_task_json "$data" "$id" > "$T/task.json"
  jq -r '.patch // ""' "$T/task.json" > "$T/gold.patch"
  jq -r '.problem_statement // ""' "$T/task.json" > "$T/issue.txt"

  repo="$repo_dir"; g="$graph"; cache="$EVAL_WORK/_localization/$(ev_slug "$id")"
  if [[ -z "$repo" ]]; then
    repo="$cache/repo"
    if [[ ! -d "$repo/.git" ]]; then
      aa_info "[$id] cloning $(jq -r .repo "$T/task.json")"
      ev_clone_at "$(jq -r .repo "$T/task.json")" "$(jq -r .base_commit "$T/task.json")" "$repo" > "$T/clone.log" 2>&1 \
        || { aa_warn "[$id] clone failed (see $T/clone.log); skipped"; continue; }
    fi
  fi
  if [[ -z "$g" ]]; then
    g="$cache/graph.json"
    if [[ ! -s "$g" ]]; then
      mkdir -p "$cache"
      aa_info "[$id] building graph"
      bash "$AASTACK_HOME/skills/aa-graph/scripts/graph-build.sh" "$repo" --out "$g" --quiet > "$T/graph.log" 2>&1 \
        || { aa_warn "[$id] graph build failed (see $T/graph.log): graph mode = lexical, no function gold"; g=""; }
    fi
  fi

  gold "$T/gold.patch" "$g" > "$T/gold.json"
  if $coverage; then
    jq -c --arg id "$id" '{instance_id: $id, gold_files: .files, gold_functions: .functions, changed_lines, covered_lines}' "$T/gold.json" >> "$tmp/per-instance.jsonl"
    aa_info "[$id] $(jq -r '"\(.covered_lines // 0)/\(.changed_lines // 0)"' "$T/gold.json") changed lines inside graph symbols"
    continue
  fi
  awk -f "$L/query-terms.awk" "$T/issue.txt" | LC_ALL=C sort -u > "$T/q.txt"
  git -C "$repo" ls-files | grep -E -i "$code_re" > "$T/files.txt" || true
  (cd "$repo" && tr '\n' '\0' < "$T/files.txt" | xargs -0 awk -v QF="$T/q.txt" -f "$L/bm25-docs.awk") > "$T/docs.tsv" 2>/dev/null || true
  awk -F'\t' -f "$L/bm25-score.awk" "$T/docs.tsv" | LC_ALL=C sort -t "$(printf '\t')" -k2,2nr -k1,1 > "$T/lex.tsv"
  if [[ -n "$g" && -s "$g" ]]; then
    jq -r -f "$L/expand.jq" "$g" > "$T/adj.tsv"
    awk -v LEX="$T/lex.tsv" -v M="$seeds" -v ALPHA="$alpha" -f "$L/expand.awk" < "$T/adj.tsv" \
      | LC_ALL=C sort -t "$(printf '\t')" -k2,2nr -k1,1 > "$T/graph.tsv"
    jq -c --rawfile lex "$T/lex.tsv" --rawfile comb "$T/graph.tsv" --rawfile q "$T/q.txt" -f "$L/rank-functions.jq" "$g" > "$T/fns.json"
  else
    cp "$T/lex.tsv" "$T/graph.tsv"; printf '{"lexical":[],"graph":[]}\n' > "$T/fns.json"
  fi
  jq -n -c --arg id "$id" --slurpfile gold "$T/gold.json" --slurpfile fns "$T/fns.json" \
    --rawfile lex "$T/lex.tsv" --rawfile gr "$T/graph.tsv" --argjson nq "$(grep -c . "$T/q.txt" || true)" '
    def top($s): $s | split("\n") | map(select(length > 0) | split("\t")[0]) | .[:20];
    {instance_id: $id, query_terms: $nq, gold_files: $gold[0].files, gold_functions: $gold[0].functions,
     changed_lines: $gold[0].changed_lines, covered_lines: $gold[0].covered_lines,
     lexical_files: top($lex), graph_files: top($gr), lexical_functions: $fns[0].lexical, graph_functions: $fns[0].graph}' \
    >> "$tmp/per-instance.jsonl"
  aa_info "[$id] gold files $(jq '.files | length' "$T/gold.json"), functions $(jq '.functions | length' "$T/gold.json")"
done < "$tmp/ids.txt"

[[ -s "$tmp/per-instance.jsonl" ]] || aa_die "no instance could be processed"
coverage_jq='{changed_lines: (map(.changed_lines // 0) | add), covered_lines: (map(.covered_lines // 0) | add)}
  | . + {rate: (if .changed_lines == 0 then null else .covered_lines / .changed_lines end)}'
if $coverage; then
  jq -s "{format: \"aastack.eval-aspect/v1\", aspect: \"graph-coverage\", instances: length,
          instances_fully_covered: ([.[] | select((.changed_lines // 0) > 0 and .covered_lines == .changed_lines)] | length),
          coverage: ($coverage_jq), per_instance: .}" "$tmp/per-instance.jsonl" > "$json"
  jq -r '"graph coverage of gold edits: \(.coverage.covered_lines)/\(.coverage.changed_lines) changed lines inside a symbol span (\(if .coverage.rate == null then "–" else ((.coverage.rate * 1000 | round) / 10 | tostring) + "%" end)); \(.instances_fully_covered)/\(.instances) instances fully covered"' "$json"
  aa_ok "details: $json"
  exit 0
fi
jq -s '
  def acc($gold; $ranked; $k; $mode):
    ($ranked[:$k]) as $top
    | if ($gold | length) == 0 then null
      elif $mode == "all" then (if all($gold[]; . as $g | $top | index($g)) then 1 else 0 end)
      else (if any($gold[]; . as $g | $top | index($g)) then 1 else 0 end) end;
  def rate($xs): ($xs | map(select(. != null))) as $v | if ($v | length) == 0 then null else (($v | add) / ($v | length)) end;
  . as $rows
  | {format: "aastack.eval-aspect/v1", aspect: "localization", instances: length,
     with_function_gold: ([.[] | select((.gold_functions | length) > 0)] | length),
     coverage: ('"$coverage_jq"'),
     files: ([1, 5, 10] | map(. as $k | {key: ("acc@" + ($k | tostring)), value: {
               lexical: rate($rows | map(acc(.gold_files; .lexical_files; $k; "all"))),
               graph: rate($rows | map(acc(.gold_files; .graph_files; $k; "all"))),
               lexical_any: rate($rows | map(acc(.gold_files; .lexical_files; $k; "any"))),
               graph_any: rate($rows | map(acc(.gold_files; .graph_files; $k; "any")))}}) | from_entries),
     functions: ([5, 10] | map(. as $k | {key: ("acc@" + ($k | tostring)), value: {
               lexical: rate($rows | map(acc(.gold_functions; .lexical_functions; $k; "all"))),
               graph: rate($rows | map(acc(.gold_functions; .graph_functions; $k; "all"))),
               lexical_any: rate($rows | map(acc(.gold_functions; .lexical_functions; $k; "any"))),
               graph_any: rate($rows | map(acc(.gold_functions; .graph_functions; $k; "any")))}}) | from_entries),
     per_instance: $rows}' "$tmp/per-instance.jsonl" > "$json"

jq -r '
  def p: if . == null then "–" else ((. * 1000 | round) / 10 | tostring) + "%" end;
  "localization over \(.instances) instances (\(.with_function_gold) with function-level gold)\n",
  "| level | metric | lexical | lexical + graph |", "|---|---|---:|---:|",
  (.files | to_entries[] | "| file | \(.key) | \(.value.lexical | p) | \(.value.graph | p) |"),
  (.functions | to_entries[] | "| function | \(.key) | \(.value.lexical | p) | \(.value.graph | p) |")' "$json"
jq -c 'del(.per_instance)' "$json"
aa_ok "details: $json"
