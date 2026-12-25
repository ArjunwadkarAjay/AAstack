#!/usr/bin/env bash
# evaluate.sh — score a run's predictions with the SWE-bench harness and normalise the results.
#
# Usage: evaluate.sh RUN [--local|--modal|--sb-cli] [options]
#        evaluate.sh RUN --import-report FILE --condition C --seed S
#   --local            python -m swebench.harness.run_evaluation on this machine (needs docker;
#                      ~120 GB disk for a full Verified run, fewer with --cache-level env)
#   --modal            the same harness on Modal (--modal true; needs `modal setup`)
#   --sb-cli           submit to the SWE-bench cloud API with sb-cli (needs SWEBENCH_API_KEY;
#                      supports swe-bench_lite / swe-bench_verified / swe-bench-m)
#   --dataset D        dataset name (fetch-dataset.sh --list) or HF id; default: from batch.json
#   --split S          split (default: from batch.json, else test)
#   --max-workers N    harness workers (default 4)
#   --condition C      only this condition; --seed S  only this seed
#   --timeout SEC      per-instance test timeout passed to the harness (default 1800)
#   --cache-level L    harness image cache level (default env)
#   --import-report F  skip running the harness: normalise an existing SWE-bench report JSON
#                      (keys resolved_ids, unresolved_ids, empty_patch_ids, error_ids, ...)
#
# Writes eval/runs/RUN/results.json: [{instance_id, repo, condition, seed, resolved, status}], where
# status is resolved | unresolved | empty_patch | error | not_evaluated. Entries of the same
# condition and seed are replaced, others kept, so conditions can be scored separately.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/eval-common.sh
. "$HERE/../lib/eval-common.sh"

run=""; mode=local; dataset=""; split=""; workers=4; only_cond=""; only_seed=""; tmo=1800; cache=env; report=""
while (($#)); do
  case "$1" in
    --local) mode=local; shift ;;
    --modal) mode=modal; shift ;;
    --sb-cli) mode=sbcli; shift ;;
    --dataset) dataset="$2"; shift 2 ;;
    --split) split="$2"; shift 2 ;;
    --max-workers) workers="$2"; shift 2 ;;
    --condition) only_cond="$2"; shift 2 ;;
    --seed) only_seed="$2"; shift 2 ;;
    --timeout) tmo="$2"; shift 2 ;;
    --cache-level) cache="$2"; shift 2 ;;
    --import-report) report="$2"; shift 2 ;;
    -h|--help) ev_usage "$0"; exit 0 ;;
    -*) aa_die "unknown option: $1" ;;
    *) run="$1"; shift ;;
  esac
done
[[ -n "$run" ]] || aa_die "usage: evaluate.sh RUN [--local|--modal|--sb-cli] (see --help)"
aa_need jq
rundir="$EVAL_RUNS/$run"
[[ -d "$rundir" ]] || aa_die "no such run: $rundir"
evaldir="$rundir/swebench"; mkdir -p "$evaldir"
results="$rundir/results.json"

# normalise PRED_FILE REPORT_FILE CONDITION SEED -> merges into results.json
normalise() {
  local pred="$1" rep="$2" c="$3" s="$4" ids
  ids=$(if [[ -f "$pred" ]]; then jq -c -s 'map(.instance_id)' "$pred"; else printf 'null'; fi)
  [[ -f "$results" ]] || printf '[]\n' > "$results"
  jq --slurpfile r "$rep" --argjson ids "$ids" --arg c "$c" --argjson s "$s" '
    $r[0] as $rep
    | def set($k): ($rep[$k] // []) | map({key: tostring, value: true}) | from_entries;
    set("resolved_ids") as $res | set("unresolved_ids") as $unres | set("empty_patch_ids") as $empty
    | set("error_ids") as $err | set("incomplete_ids") as $inc
    | ($ids // ($rep.submitted_ids // $rep.completed_ids // ($res + $unres + $empty + $err | keys))) as $all
    | [ $all[] | tostring | {instance_id: ., repo: (sub("-[0-9]+$"; "") | sub("__"; "/")), condition: $c, seed: $s,
          status: (if $res[.] then "resolved" elif $empty[.] then "empty_patch" elif $err[.] then "error"
                   elif $unres[.] then "unresolved" else "not_evaluated" end)}
        | . + {resolved: (.status == "resolved")} ] as $new
    | map(select((.condition == $c and .seed == $s) | not)) + $new
    | sort_by(.instance_id, .condition, .seed)' "$results" > "$results.tmp"
  mv "$results.tmp" "$results"
  aa_ok "$(jq --arg c "$c" --argjson s "$s" '[.[] | select(.condition == $c and .seed == $s and .resolved)] | length' "$results") resolved ($c s$s) -> $results"
}

if [[ -n "$report" ]]; then
  [[ -f "$report" && -n "$only_cond" && -n "$only_seed" ]] || aa_die "--import-report needs an existing FILE plus --condition and --seed"
  normalise "$rundir/predictions/${only_cond}__s${only_seed}.jsonl" "$report" "$only_cond" "$only_seed"
  exit 0
fi

# Dataset id and split: explicit, or from the batch provenance written by run-batch.sh.
if [[ -z "$dataset" && -f "$rundir/batch.json" ]]; then dataset=$(jq -r '.dataset.hf // empty' "$rundir/batch.json"); fi
if [[ -z "$split" && -f "$rundir/batch.json" ]]; then split=$(jq -r '.dataset.split // empty' "$rundir/batch.json"); fi
[[ -n "$split" ]] || split=test
[[ -n "$dataset" ]] || aa_die "cannot tell which dataset this run used: pass --dataset (e.g. swebench-verified)"
if [[ "$dataset" != */* ]]; then
  dataset=$("$HERE/fetch-dataset.sh" "$dataset" --dry-run | jq -r .hf) || aa_die "unknown dataset name"
fi

"$HERE/collect-predictions.sh" "$run" ${only_cond:+--condition "$only_cond"} ${only_seed:+--seed "$only_seed"} > "$evaldir/pred-files.txt"

case "$mode" in
  local|modal) command -v python3 >/dev/null 2>&1 || aa_die "python3 is required"
               python3 -c 'import swebench' 2>/dev/null || aa_die "swebench is not installed: pip install -r $EVAL_HOME/requirements.txt"
               [[ "$mode" == modal ]] || docker info >/dev/null 2>&1 || aa_die "docker daemon not reachable (use --modal or --sb-cli)" ;;
  sbcli) command -v sb-cli >/dev/null 2>&1 || aa_die "sb-cli is not installed: pip install sb-cli"
         [[ -n "${SWEBENCH_API_KEY:-}" ]] || aa_die "SWEBENCH_API_KEY is not set (sb-cli gen-api-key <email>)" ;;
esac

while IFS= read -r pred; do
  [[ -n "$pred" ]] || continue
  base=$(basename "$pred" .jsonl); cond=${base%__s*}; seed=${base##*__s}
  rid=$(ev_slug "${run}__${cond}__s${seed}")
  aa_info "evaluating $cond seed $seed ($mode, $dataset/$split, run id $rid)"
  rep=""
  case "$mode" in
    local|modal)
      extra=(); [[ "$mode" == modal ]] && extra=(--modal true)
      (cd "$evaldir" && python3 -m swebench.harness.run_evaluation --dataset_name "$dataset" --split "$split" \
         --predictions_path "$pred" --max_workers "$workers" --run_id "$rid" --timeout "$tmo" \
         --cache_level "$cache" ${extra[@]+"${extra[@]}"}) || aa_warn "harness exited non-zero for $rid"
      rep=$(ls -t "$evaldir"/*."$rid".json 2>/dev/null | head -n 1 || true) ;;
    sbcli)
      case "$dataset" in
        *Verified*) subset=swe-bench_verified ;; *Lite*) subset=swe-bench_lite ;; *Multimodal*) subset=swe-bench-m ;;
        *) aa_die "sb-cli supports Lite, Verified and Multimodal only (dataset: $dataset)" ;;
      esac
      (cd "$evaldir" && sb-cli submit "$subset" "$split" --predictions_path "$pred" --run_id "$rid") \
        || aa_warn "sb-cli submit failed for $rid"
      (cd "$evaldir" && sb-cli get-report "$subset" "$split" "$rid" -o "$evaldir") || aa_warn "sb-cli get-report failed for $rid"
      rep=$(ls -t "$evaldir"/*"$rid"*.json 2>/dev/null | head -n 1 || true) ;;
  esac
  if [[ -n "$rep" && -f "$rep" ]]; then normalise "$pred" "$rep" "$cond" "$seed"
  else aa_warn "no report found for $rid (look in $evaldir)"; fi
done < "$evaldir/pred-files.txt"
