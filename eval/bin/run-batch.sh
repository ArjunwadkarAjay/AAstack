#!/usr/bin/env bash
# run-batch.sh — prepare and run many (instance × condition × seed) attempts, in parallel, resumably.
#
# Usage: run-batch.sh --data FILE --run RUN [options] [-- run-agent options]
#   --conditions LIST   comma separated (default: baseline,aastack)
#   --agent A           claude (default) | codex | mini
#   --seeds LIST        attempt numbers, comma separated (default: 1)
#   --parallel N        concurrent jobs (default: 2). One job = one instance × condition; its seeds run
#                       one after another because they share the work dir.
#   --limit N           only the first N instances of FILE
#   --ids FILE          only the instance ids listed in FILE
#   --force             rerun attempts that already have a result
#   --dry-run           print the job list and exit
# These run-agent.sh options are passed through: --model --max-turns --budget-usd --effort --timeout
#   --hints --isolation --unsafe (and anything after `--`).
#
# Jobs are ordered instance by instance (all conditions of an instance next to each other), so an
# interrupted batch still holds paired data. Attempts with a result file are skipped (resumable).
# Logs: eval/runs/RUN/logs/<condition>/<id>.log; failures are appended to eval/runs/RUN/logs/failed.tsv.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/eval-common.sh
. "$HERE/../lib/eval-common.sh"

# ---------------------------------------------------------------- worker mode (called by xargs)
if [[ "${1:-}" == "--job" ]]; then
  cond="$2"; id="$3"
  args=()
  while IFS= read -r -d '' a; do args+=("$a"); done < "$EV_B_ARGS_FILE"
  logdir="$EVAL_RUNS/$EV_B_RUN/logs/$cond"; mkdir -p "$logdir"
  log="$logdir/$(ev_slug "$id").log"
  for seed in $(printf '%s' "$EV_B_SEEDS" | tr ',' ' '); do
    res=$(ev_result_file "$EV_B_RUN" "$cond" "$seed" "$id")
    if [[ -f "$res" && "$EV_B_FORCE" != true ]]; then continue; fi
    st=0
    {
      printf '=== %s %s seed %s %s\n' "$id" "$cond" "$seed" "$(aa_now)"
      force_arg=(); [[ "$EV_B_FORCE" == true ]] && force_arg=(--force)
      "$HERE/run-agent.sh" --data "$EV_B_DATA" --id "$id" --condition "$cond" --run "$EV_B_RUN" \
        --agent "$EV_B_AGENT" --seed "$seed" ${force_arg[@]+"${force_arg[@]}"} ${args[@]+"${args[@]}"}
    } >> "$log" 2>&1 || st=$?
    if [[ "$st" != 0 ]]; then
      printf '%s\t%s\t%s\t%s\t%s\n' "$id" "$cond" "$seed" "$st" "$(aa_now)" >> "$EVAL_RUNS/$EV_B_RUN/logs/failed.tsv"
      printf 'FAIL %s %s s%s (exit %s, see %s)\n' "$id" "$cond" "$seed" "$st" "$log" >&2
    else
      printf 'ok   %s %s s%s\n' "$id" "$cond" "$seed" >&2
    fi
  done
  exit 0
fi

data=""; run=""; conditions="baseline,aastack"; agent=claude; seeds=1; parallel=2; limit=""; ids=""
force=false; dry=false; pass=()
while (($#)); do
  case "$1" in
    --data) data="$2"; shift 2 ;;
    --run) run="$2"; shift 2 ;;
    --conditions) conditions="$2"; shift 2 ;;
    --agent) agent="$2"; shift 2 ;;
    --seeds) seeds="$2"; shift 2 ;;
    --parallel) parallel="$2"; shift 2 ;;
    --limit) limit="$2"; shift 2 ;;
    --ids) ids="$2"; shift 2 ;;
    --force) force=true; shift ;;
    --dry-run) dry=true; shift ;;
    --model|--max-turns|--budget-usd|--effort|--timeout|--isolation) pass+=("$1" "$2"); shift 2 ;;
    --hints|--unsafe) pass+=("$1"); shift ;;
    --) shift; pass+=("$@"); break ;;
    -h|--help) ev_usage "$0"; exit 0 ;;
    *) aa_die "unknown argument: $1 (see --help)" ;;
  esac
done
[[ -n "$data" && -n "$run" ]] || aa_die "--data and --run are required"
[[ -f "$data" ]] || aa_die "dataset not found: $data"
[[ "$parallel" =~ ^[0-9]+$ && "$parallel" -ge 1 ]] || aa_die "--parallel must be a positive number"
aa_need jq xargs
for c in $(printf '%s' "$conditions" | tr ',' ' '); do ev_need_condition "$c"; done
for s in $(printf '%s' "$seeds" | tr ',' ' '); do [[ "$s" =~ ^[0-9]+$ ]] || aa_die "bad seed '$s'"; done

rundir="$EVAL_RUNS/$run"; mkdir -p "$rundir/logs"
aa_tmpdir tmp
jq -r '.instance_id' "$data" > "$tmp/ids.txt"
if [[ -n "$ids" ]]; then
  [[ -f "$ids" ]] || aa_die "--ids file not found: $ids"
  grep -F -x -f "$ids" "$tmp/ids.txt" > "$tmp/ids2.txt" || true
  mv "$tmp/ids2.txt" "$tmp/ids.txt"
fi
if [[ -n "$limit" ]]; then head -n "$limit" "$tmp/ids.txt" > "$tmp/ids2.txt"; mv "$tmp/ids2.txt" "$tmp/ids.txt"; fi
: > "$tmp/jobs.txt"
while IFS= read -r i; do
  for c in $(printf '%s' "$conditions" | tr ',' ' '); do printf '%s %s\n' "$c" "$i" >> "$tmp/jobs.txt"; done
done < "$tmp/ids.txt"
njobs=$(wc -l < "$tmp/jobs.txt" | tr -d ' ')
ninst=$(wc -l < "$tmp/ids.txt" | tr -d ' ')

if $dry; then
  printf '# %s instances x [%s] x seeds [%s] = %s jobs, parallel %s\n' "$ninst" "$conditions" "$seeds" "$njobs" "$parallel"
  cat "$tmp/jobs.txt"
  exit 0
fi

# Provenance of the batch (read by evaluate.sh and compare.sh).
meta="$data.meta.json"; [[ -f "$meta" ]] || meta=""
pass_json=$(printf '%s\n' ${pass[@]+"${pass[@]}"} | jq -R -s -c 'split("\n") | map(select(length > 0))')
jq -n --arg data "$(aa_abspath "$data" 2>/dev/null || printf '%s' "$data")" --arg conditions "$conditions" --arg agent "$agent" \
  --arg seeds "$seeds" --argjson parallel "$parallel" --argjson n "$ninst" --argjson pass "$pass_json" \
  --arg at "$(aa_now)" --arg rev "$(aa_rev "$AASTACK_HOME")" --slurpfile meta "${meta:-/dev/null}" \
  '{format: "aastack.eval-batch/v1", data: $data, dataset: ($meta[0] // null), conditions: ($conditions | split(",")),
    agent: $agent, seeds: ($seeds | split(",") | map(tonumber)), parallel: $parallel, instances: $n,
    run_agent_args: $pass, started_at: $at, aastack_rev: $rev}' > "$rundir/batch.json"

: > "$rundir/.batch-args"
if ((${#pass[@]})); then printf '%s\0' "${pass[@]}" > "$rundir/.batch-args"; fi
export EV_B_ARGS_FILE="$rundir/.batch-args" EV_B_DATA="$data" EV_B_RUN="$run" EV_B_AGENT="$agent" \
       EV_B_SEEDS="$seeds" EV_B_FORCE="$force" EVAL_WORK EVAL_RUNS EVAL_DATA
aa_info "running $njobs jobs ($ninst instances x [$conditions], seeds [$seeds]) with $parallel in parallel"
xargs -P "$parallel" -n 2 "$0" --job < "$tmp/jobs.txt" || true

done_n=$(find "$rundir" -path "$rundir/logs" -prune -o -name '*.json' -path '*/s[0-9]*/*' -print 2>/dev/null | grep -c . || true)
failed_n=0; [[ -f "$rundir/logs/failed.tsv" ]] && failed_n=$(grep -c . "$rundir/logs/failed.tsv" || true)
aa_ok "batch finished: $done_n result files in $rundir ($failed_n failures logged in logs/failed.tsv)"
