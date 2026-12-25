#!/usr/bin/env bash
# collect-predictions.sh — turn a run's result files into SWE-bench predictions files.
#
# Usage: collect-predictions.sh RUN [--condition C] [--seed S] [--out DIR] [--strip-tests]
#   RUN             run name (eval/runs/RUN)
#   --condition C   only this condition (default: all)
#   --seed S        only this seed (default: all)
#   --out DIR       output directory (default: eval/runs/RUN/predictions)
#   --strip-tests   drop diff sections of test files (tests/, test_*.py, *_test.go, *.spec.ts, ...):
#                   the harness applies the hidden test_patch after the model patch, and edits to the
#                   same files can make that fail
#
# Writes DIR/<condition>__s<seed>.jsonl with one {instance_id, model_name_or_path, model_patch} line
# per attempt (empty patches included, so they count as unresolved), sorted by instance_id.
# model_name_or_path = aastack-eval__<agent>__<model>__<condition>__s<seed>. Prints the files written.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/eval-common.sh
. "$HERE/../lib/eval-common.sh"

run=""; only_cond=""; only_seed=""; out=""; strip=false
while (($#)); do
  case "$1" in
    --condition) only_cond="$2"; shift 2 ;;
    --seed) only_seed="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    --strip-tests) strip=true; shift ;;
    -h|--help) ev_usage "$0"; exit 0 ;;
    -*) aa_die "unknown option: $1" ;;
    *) run="$1"; shift ;;
  esac
done
[[ -n "$run" ]] || aa_die "usage: collect-predictions.sh RUN (see --help)"
aa_need jq
rundir="$EVAL_RUNS/$run"
[[ -d "$rundir" ]] || aa_die "no such run: $rundir"
[[ -n "$out" ]] || out="$rundir/predictions"
mkdir -p "$out"

written=0
for cdir in "$rundir"/*/; do
  cond=$(basename "$cdir")
  case "$cond" in logs|predictions|swebench|_*) continue ;; esac
  [[ -z "$only_cond" || "$cond" == "$only_cond" ]] || continue
  for sdir in "$cdir"s*/; do
    [[ -d "$sdir" ]] || continue
    seed=$(basename "$sdir"); seed=${seed#s}
    [[ "$seed" =~ ^[0-9]+$ ]] || continue
    [[ -z "$only_seed" || "$seed" == "$only_seed" ]] || continue
    files=()
    for f in "$sdir"*.json; do [[ -f "$f" ]] && files+=("$f"); done
    ((${#files[@]})) || continue
    dest="$out/${cond}__s${seed}.jsonl"
    jq -c --argjson strip "$strip" '
      def strip_tests:
        if . == "" then . else
          ("\n" + .) | split("\ndiff --git ") | .[1:]
          | map(select((split("\n")[0]) | test("(^|/)(tests?|testing)/|(^|/)test_[^/ ]*\\.py( |$)|_test\\.(py|go)( |$)|\\.(test|spec)\\.[cm]?[jt]sx?( |$)|(^|/)conftest\\.py( |$)") | not))
          | map("diff --git " + .) | join("\n")
          | if . == "" or endswith("\n") then . else . + "\n" end
        end;
      select(.format == "aastack.eval-result/v1")
      | {instance_id,
         model_name_or_path: (["aastack-eval", .agent, (.model // "default"), .condition, ("s" + (.seed | tostring))]
                              | map(tostring | gsub("[^A-Za-z0-9._-]"; "-")) | join("__")),
         model_patch: ((.model_patch // "") | if $strip then strip_tests else . end)}' "${files[@]}" \
      | jq -s -c 'sort_by(.instance_id) | .[]' > "$dest.tmp"
    mv "$dest.tmp" "$dest"
    written=$((written + 1))
    aa_info "$(wc -l < "$dest" | tr -d ' ') predictions -> $dest"
    printf '%s\n' "$dest"
  done
done
((written > 0)) || aa_die "no result files found under $rundir"
