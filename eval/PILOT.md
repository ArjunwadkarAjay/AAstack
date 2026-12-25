# Pilot 1: does AAstack help a coding agent fix real issues?

This is the pre-registered protocol for the first paid A/B run. Everything is fixed here before any
attempt runs: the task sample, the arms, the caps, the scoring and the analysis. Changes after the
first paid attempt go in the "Deviations" section at the end, with the reason.

The plan behind it is [EVALUATION.md](../EVALUATION.md) (Phase 1). This file makes it concrete.

## Question

With the same agent, model and caps, does the AAstack plugin (skills, the edit hook, a rule set and
a prebuilt code graph) change the share of issues resolved, and what does it cost?

- **Primary outcome:** resolve rate (all FAIL_TO_PASS and PASS_TO_PASS tests pass), paired by task.
- **Secondary outcomes:** cost per attempt and per resolved task, turns, wall time, empty patches.
- **Hypothesis:** Δ = rate(aastack) − rate(baseline) > 0. A 50-task pilot can only detect a large
  effect (about 18–22 points, EVALUATION.md §2.4). Its main purpose is to measure the discordance
  rate and the cost, so the Phase 2 sample size is chosen from data and not guessed.

## Tasks

- **Source:** the SWE-rebench leaderboard set (Hugging Face `nebius/SWE-rebench-leaderboard`), splits
  `2026_01`, `2026_02` and `2026_03`. That is 215 Python tasks from 146 repositories, created from
  January to May 2026. Each task has a prebuilt docker image and its own test command.
- **Why not SWE-bench Verified:** its tasks are from 2023 and widely leaked into training data
  (EVALUATION.md §3). SWE-bench-Live's public data ends in September 2025.
- **Contamination caveat:** these tasks may still predate the evaluated model's training cutoff.
  Both arms see the same tasks, so it affects both rates, but it can shrink the measurable
  difference. Record the model's stated cutoff in the report. Redraw from newer months
  (`--after <cutoff>`) as soon as SWE-rebench publishes them.
- **Sample:** `make-pilot-set.sh --n 50 --seed 1`. The order is a hash of the seed and the instance id.
  Candidates are taken in that order. A task is kept only if its own gold patch passes in its image
  with the network off. Tasks that fail with their own fix (broken image, flaky or network-bound
  tests) can only add noise, so they are dropped, and every drop is recorded in
  `pilot-50.jsonl.validation.json`. The kept ids are committed in
  [`pilots/pilot-1/ids.txt`](pilots/pilot-1/ids.txt), and the validation record in
  [`pilots/pilot-1/validation.json`](pilots/pilot-1/validation.json).
- **Drawn sample:** 56 candidates checked to keep 50, from 47 repositories, created 2026-01-03 to
  2026-05-07. Six were dropped. Five fail some of their own PASS_TO_PASS tests with the network off
  (for example `ncar__geocat-comp-811` downloads data while collecting tests). One prints no pytest
  summary at all.

## Arms

| | baseline | aastack |
|---|---|---|
| Agent | Claude Code (`claude -p`), same version in both arms | same |
| Model | `claude-sonnet-5-6` | same |
| Caps per attempt | `--max-turns 100`, `--budget-usd 3`, 45 min timeout | same |
| Setup | clean clone at `base_commit` | clean clone + every rule pack (`sg-init --all`) + the prebuilt code graph + the plugin with all five skills and the edit hook (`--plugin-dir`) |
| Instructions | `conditions/baseline.md` | `conditions/aastack.md` |
| Seeds | 1, 2 | 1, 2 |

There are 50 tasks × 2 arms × 2 seeds = 200 attempts. Both arms run interleaved, task by task
(`run-batch.sh` orders jobs that way), so a rate limit or a model change mid-run hits both arms
alike. Run with `--unsafe` only inside a disposable VM or container; otherwise the agent cannot run
the project's tests (see eval/README.md).

## Budget

- **Hard cap:** 200 attempts × $3 = **$600**. No attempt can spend more than its cap.
- **Expected:** $76–$238 on Sonnet 5.6 (EVALUATION.md §6, light and typical token profiles).
- **Calibration first:** 5 tasks × 2 arms × 1 seed = 10 attempts (hard cap $30). If the mean cost
  per attempt is above $1.50, lower the pilot to 30 tasks before starting it, and record that here.

## Commands

Run from the AAstack checkout, with `EVAL_WORK` outside it (Claude Code reads parent `CLAUDE.md`
files, and `eval/data` holds the gold patches).

```bash
export EVAL_WORK=$HOME/aastack-eval-work
```

1. Tasks (no model, about 1–2 hours, mostly docker pulls; needs about 60 GB of free disk at peak):

```bash
for m in 2026_01 2026_02 2026_03; do eval/bin/fetch-dataset.sh --hf nebius/SWE-rebench-leaderboard --split $m --name rebench-$m --out eval/data/rebench-$m.jsonl; done
```

```bash
eval/bin/make-pilot-set.sh --n 50 --seed 1 --out eval/data/pilot-50.jsonl eval/data/rebench-2026_0*.jsonl
```

```bash
diff <(jq -r .instance_id eval/data/pilot-50.jsonl) eval/pilots/pilot-1/ids.txt && echo "same sample as pre-registered"
```

2. Calibration (10 attempts, ≤ $30):

```bash
eval/bin/run-batch.sh --data eval/data/pilot-50.jsonl --limit 5 --run pilot1-cal --conditions baseline,aastack --seeds 1 --model claude-sonnet-5-6 --max-turns 100 --budget-usd 3 --timeout 2700 --parallel 2 --unsafe
```

```bash
jq -s 'map(.metrics.cost_usd // 0) | {attempts: length, mean: (add / length), max: max}' eval/runs/pilot1-cal/*/s1/*.json
```

3. Pilot (200 attempts, ≤ $600):

```bash
eval/bin/run-batch.sh --data eval/data/pilot-50.jsonl --run pilot1 --conditions baseline,aastack --seeds 1,2 --model claude-sonnet-5-6 --max-turns 100 --budget-usd 3 --timeout 2700 --parallel 2 --unsafe
```

4. Scoring (no model; each task's image, network off, the same check that validated the sample):

```bash
eval/bin/collect-predictions.sh pilot1
```

```bash
for c in baseline aastack; do for s in 1 2; do eval/bin/score-images.sh --data eval/data/pilot-50.jsonl --predictions eval/runs/pilot1/predictions/${c}__s$s.jsonl --network none --logs eval/runs/pilot1/score-logs/${c}__s$s --out eval/runs/pilot1/score-${c}__s$s.json && eval/bin/evaluate.sh pilot1 --import-report eval/runs/pilot1/score-${c}__s$s.json --condition $c --seed $s; done; done
```

```bash
eval/bin/compare.sh pilot1
```

The report is `eval/runs/pilot1/report.md`.

## Analysis (fixed before the run)

- **Primary:** Δ resolve rate, aastack − baseline, per seed and averaged over the two seeds, with the
  exact McNemar test per seed and a task-level bootstrap CI for the averaged Δ (`compare.sh`).
- **Report every attempt.** Errors, timeouts and empty patches count as unresolved. Nothing is rerun
  except attempts that never started (infrastructure failures in `logs/failed.tsv`), and those reruns
  are listed.
- **Go to Phase 2 (300 tasks)** if Δ ≥ 0 and the cost per resolved task is at most 1.5× baseline's.
  Size Phase 2 from the observed discordance rate (EVALUATION.md §2.4).
- **Stop and fix the harness first** if more than 10% of attempts fail to start, or if any arm's empty
  patch rate is above 30% (that points at a setup problem, not at the agent).
- **Not a claim:** a 50-task result is a pilot. Report it as such, with the CIs, the contamination
  caveat and the per-repository table.

## Validation done before any paid run

- **Scorer rules:** test ids are read from the `-rA` summary the same way as `parse_log_pytest` in
  SWE-bench (the second word of a PASSED, FAILED, ERROR, XFAIL or SKIPPED line), since the tasks' test
  lists were made that way. A task is resolved when every FAIL_TO_PASS and PASS_TO_PASS test is
  PASSED or XFAIL. `uv run` test commands use the environment baked into the image
  (`UV_NO_SYNC=1 UV_OFFLINE=1`), because a sync fails with the network off.
- **Scorer:** `score-images.sh` on a real SWE-rebench image (`pgmpy__pgmpy-3137`). The gold patch
  scores resolved (1/1 FAIL_TO_PASS, 66/66 PASS_TO_PASS), a harmless edit unresolved (0/1), and an
  empty patch as an empty patch. An offline test with a stub docker also runs in `eval/tests/run.sh`.
- **Pipeline dry run:** 2 tasks × 2 arms with a stand-in `claude` that makes no model call. It
  covered `run-batch.sh` (clone at base, `aastack` setup: rules and graph in 11 s),
  `collect-predictions.sh`, `score-images.sh`, `evaluate.sh --import-report` and `compare.sh`. The
  stand-in applied the gold fix only in the aastack arm, and the report showed baseline 0/2 and
  aastack 1/2, with the paired table and cost columns filled in.

## Deviations

None yet.
