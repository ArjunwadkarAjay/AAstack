#!/usr/bin/env bash
# compare.sh — A/B report of a run: resolve rates, paired significance, cost/time/turns.
#
# Usage: compare.sh RUN [--a baseline] [--b aastack] [--boot N] [--rng-seed S] [--out FILE] [--results FILE]
#   --a, --b         the two conditions to compare (default baseline vs aastack)
#   --boot N         bootstrap resamples (default 2000)
#   --rng-seed S     bootstrap seed (default 12345; same seed, same report)
#   --out FILE       report path (default eval/runs/RUN/report.md; also writes report.json next to it)
#   --results FILE   scored results (default eval/runs/RUN/results.json from evaluate.sh)
#
# Report: resolve % per condition with 95% Wilson intervals; paired table per seed (both / only A = b /
# only B = c / neither) with the exact two-sided McNemar p; mean cost_usd, wall_seconds, num_turns,
# output/input tokens and tool calls per condition with 95% percentile-bootstrap CIs (awk, seeded
# Park–Miller LCG, reproducible) plus the paired B−A difference; a per-repository breakdown.
# Works before scoring too (resolve columns stay empty, cost/time are still compared).
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/eval-common.sh
. "$HERE/../lib/eval-common.sh"

run=""; a=baseline; b=aastack; boot=2000; rseed=12345; out=""; results=""
while (($#)); do
  case "$1" in
    --a) a="$2"; shift 2 ;;
    --b) b="$2"; shift 2 ;;
    --boot) boot="$2"; shift 2 ;;
    --rng-seed) rseed="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    --results) results="$2"; shift 2 ;;
    -h|--help) ev_usage "$0"; exit 0 ;;
    -*) aa_die "unknown option: $1" ;;
    *) run="$1"; shift ;;
  esac
done
[[ -n "$run" ]] || aa_die "usage: compare.sh RUN (see --help)"
aa_need jq awk
rundir="$EVAL_RUNS/$run"
[[ -d "$rundir" ]] || aa_die "no such run: $rundir"
[[ -n "$results" ]] || results="$rundir/results.json"
[[ -n "$out" ]] || out="$rundir/report.md"
aa_tmpdir tmp

# Attempt metrics from the result files (one compact line each).
: > "$tmp/attempts.jsonl"
for f in "$rundir"/*/s*/*.json; do
  [[ -f "$f" ]] || continue
  jq -c 'select(.format == "aastack.eval-result/v1")
         | {instance_id, repo, condition, seed,
            cost: .metrics.cost_usd, seconds: .wall_seconds, turns: .metrics.num_turns,
            out: .metrics.usage.output_tokens,
            inp: (if .metrics.usage then ((.metrics.usage.input_tokens // 0) + (.metrics.usage.cache_read_input_tokens // 0)
                                         + (.metrics.usage.cache_creation_input_tokens // 0)) else null end),
            tools: .metrics.tool_calls_total, empty: ((.model_patch // "") == "")}' "$f" >> "$tmp/attempts.jsonl" 2>/dev/null || true
done
[[ -f "$results" ]] && cp "$results" "$tmp/results.json" || printf '[]' > "$tmp/results.json"

jq -r -s --slurpfile r "$tmp/results.json" '
  def na: if . == null then "NA" else tostring end;
  def key: (.condition | tostring) + "\u0001" + (.seed | tostring) + "\u0001" + (.instance_id | tostring);
  (map({key: key, value: .}) | from_entries) as $att
  | ($r[0] | map({key: key, value: .}) | from_entries) as $res
  | (($att | keys) + ($res | keys) | unique)[] as $k
  | ($att[$k] // {}) as $x | ($res[$k] // {}) as $y
  | ($x.instance_id // $y.instance_id) as $id
  | [ $id,
      ($x.repo // $y.repo // ($id | sub("-[0-9]+$"; "") | sub("__"; "/"))),
      ($x.condition // $y.condition), (($x.seed // $y.seed) | tostring),
      (if $y.resolved == true then "1" elif $y.resolved == false then "0" else "NA" end),
      ($x.cost | na), ($x.seconds | na), ($x.turns | na), ($x.out | na), ($x.inp | na), ($x.tools | na),
      (if $x.empty == true then "1" elif $x.empty == false then "0" else "NA" end) ]
  | @tsv' "$tmp/attempts.jsonl" > "$tmp/rows.tsv"

[[ -s "$tmp/rows.tsv" ]] || aa_die "nothing to compare in $rundir (no result files, no results.json)"
mkdir -p "$(dirname "$out")"
json="${out%.md}.json"
awk -v A="$a" -v B="$b" -v BOOT="$boot" -v RSEED="$rseed" -v RUN="$run" -v JSON="$json" \
  -f "$EVAL_HOME/lib/stats.awk" -f "$EVAL_HOME/lib/compare.awk" "$tmp/rows.tsv" > "$out"
aa_ok "report: $out (summary: $json)"
printf '%s\n' "$out"
