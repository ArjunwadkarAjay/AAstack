# AAstack evaluation harness

Scripts to measure whether AAstack makes a coding agent better, and whether each part does what it
claims. [EVALUATION.md](../EVALUATION.md) is the plan: which benchmarks, which statistics, and where to
get free credits. This folder is the tooling it refers to.

There are two kinds of measurement:

1. **Agent A/B runs.** The same agent and model solve the same benchmark tasks (SWE-bench and
   compatible datasets) with and without AAstack. Results are scored with the official SWE-bench
   harness and compared with paired statistics. These runs cost model usage.
2. **Aspect checks.** Deterministic measurements of one part of AAstack each: localization,
   graph-edge precision, rules, the docs drift check, VAPT and proposals. Most of them need no model.

## The pre-registered pilot

[PILOT.md](PILOT.md) is the protocol for the first paid run: recent SWE-rebench tasks (January to May
2026), validated so every task passes with its own gold patch, both arms, caps, the exact commands,
and the analysis fixed in advance. Use it rather than the quick start below for anything you report.

- `bin/make-pilot-set.sh` draws a reproducible sample and keeps only tasks whose gold patch passes
  in their image.
- `bin/score-images.sh` scores predictions in each task's prebuilt image (SWE-rebench, SWE-bench-Live)
  without the SWE-bench harness, and writes a report that `evaluate.sh --import-report` reads.

## Quick start: a pilot of 50 tasks × 2 conditions

```bash
pip install -r eval/requirements.txt
```

```bash
eval/bin/fetch-dataset.sh swebench-verified --limit 50 --seed 1 --out eval/data/verified-50.jsonl
```

```bash
EVAL_WORK=$HOME/aastack-eval-work eval/bin/run-batch.sh --data eval/data/verified-50.jsonl --run pilot \
  --conditions baseline,aastack --model claude-sonnet-5-6 --max-turns 100 --budget-usd 3 --parallel 2
```

```bash
eval/bin/evaluate.sh pilot --local
```

```bash
eval/bin/compare.sh pilot
```

The report is written to `eval/runs/pilot/report.md`, with a summary in `report.json` next to it.

Before the pilot, calibrate on 5 tasks (`--limit 5`) and read `metrics.cost_usd` in the result files.
Then size the pilot from that.

## Prerequisites

| Need | For | Notes |
|---|---|---|
| bash, git, jq, awk, curl, tar | everything | The scripts are bash 3.2 compatible, so they run on macOS and Linux. |
| ast-grep | rules, graph, docs and propose checks | `npm i -g @ast-grep/cli` |
| `claude` CLI, logged in or with `ANTHROPIC_API_KEY` | `run-agent.sh --agent claude`, `aspects/rules.sh` generation | Claude Code 2.1 or later. |
| docker, about 120 GB of disk | `evaluate.sh --local` | Or use `--modal` or `--sb-cli`. |
| python ≥ 3.10 with `requirements.txt` | `fetch-dataset.sh` (pyarrow), `evaluate.sh` | |
| optional: `codex`, `mini` (mini-swe-agent) | `--agent codex` / `--agent mini` | Best effort: these agents cannot load the plugin, so only the `aastack` CLI on PATH and the condition text apply. |
| optional: trivy, scip-typescript / scip-python + scip | `aspects/vapt.sh` scans, `aspects/graph-precision.sh` indexing | |

## Cost and safety warnings

- **Agent runs spend real money or plan usage.** One SWE-bench attempt with a frontier model costs
  roughly $0.5–3. The pilot above is 100 attempts. Always set `--budget-usd` and `--max-turns`, and
  use the same caps in every condition.
- **Use `--unsafe` only in a disposable VM or container.** Without it, claude runs with
  `--permission-mode acceptEdits` and the allow-list in `conditions/allowed-tools.txt`, and every
  other tool is denied. That is safer, but the agent cannot run the project's tests. With `--unsafe`
  the agent can run any command on the machine.
- **Set `EVAL_WORK` outside this checkout.** Claude Code reads `CLAUDE.md` files in parent folders, and
  `eval/data` holds the gold patches. `run-agent.sh` warns when it finds a context file above the
  task repo.
- **Local SWE-bench evaluation pulls one docker image per task repository version**, which is many
  gigabytes. `--cache-level env` keeps less on disk.

## How a run works

```text
fetch-dataset.sh   HF parquet → eval/data/NAME.jsonl (+ NAME.jsonl.meta.json)      --limit N --seed S
prepare-task.sh    clone at base_commit (future never fetched) + condition setup → $EVAL_WORK/RUN/C/ID
run-agent.sh       one attempt → eval/runs/RUN/C/sSEED/ID.json (+ .stream.jsonl .patch .prompt.md)
run-batch.sh       instances × conditions × seeds, xargs -P, resumable, logs/failed.tsv
collect-predictions.sh  → eval/runs/RUN/predictions/C__sSEED.jsonl (SWE-bench format)
evaluate.sh        --local | --modal | --sb-cli | --import-report → eval/runs/RUN/results.json
compare.sh         → report.md / report.json
```

**Leakage guards**

- The base commit is fetched by its id, so commits after it (where the gold fix lives) are never
  downloaded.
- The task repo has no remote, tags, branches or reflog.
- The agent never sees `patch`, `test_patch` or `FAIL_TO_PASS`.
- The plugin snapshot contains only the skills of the condition, and never `eval/`.
- Files the condition setup creates (the graph, `sgconfig.yml`, docs) are listed in
  `.git/info/exclude`. They stay out of `model_patch`.
- Each seed starts again from the prepared state.

**Conditions** (`conditions/conditions.tsv`; the prompt addition for each is in `conditions/<name>.md`)

| Condition | What the agent gets |
|---|---|
| `baseline` | Nothing extra: no plugin and no setup. |
| `aastack` | All skills, the edit hook, the rule library and a prebuilt code graph. |
| `aastack-graph` | The code graph only. |
| `aastack-rules` | The rules and the edit hook. |
| `aastack-docs` | Intent docs and the graph. |
| `aastack-propose` | Write a proposal first, then the conformance check. |
| `aastack-vapt` | Dependency security only. Use it for VAPT tasks. |
| `aastack-placebo` | A neutral note about as long as `aastack.md`. It separates "more context" from "useful tools". |

Isolation:

- `--isolation clean` is the default. It adds `--setting-sources project --strict-mcp-config`, so your
  user settings, plugins and MCP servers do not leak into any condition.
- Do not use `--isolation bare` for AAstack conditions: it can skip plugin hooks.

Every result file also records:

- `metrics.hook_events`, `metrics.skills_invoked` and `metrics.aastack_commands`, so you can check that
  an AAstack condition actually used AAstack.
- Cost, tokens, turns, duration and tool calls by tool.

## Reading the report

`compare.sh` shows:

- The resolve rate per condition, with a 95% Wilson interval.
- A paired table per seed: both resolved, only A, only B, neither. It also gives the exact two-sided
  McNemar p.
- Mean cost, time, turns, tokens and tool calls, each with a seeded percentile-bootstrap CI and the
  paired difference.
- A per-repository breakdown.

With 50 pairs a difference has to be about 15 points before it can reach p < 0.05. Treat the pilot as
a calibration step, not a result: [EVALUATION.md](../EVALUATION.md) gives the sample sizes for a real
claim. Empty patches count as unresolved.

## Aspect checks

Each prints a table and writes JSON (format `aastack.eval-aspect/v1`) to `eval/runs/aspects/`.

| Script | Measures | Needs |
|---|---|---|
| `aspects/localization.sh --data F` | File acc@1/5/10 and function acc@5/10 (all gold locations in the top k), BM25 vs BM25 plus graph neighbours. `--coverage` gives the share of gold changed lines inside a graph symbol. | Clones the task repos; no model. |
| `aspects/graph-precision.sh --repo D --lang typescript\|python` | Precision and recall of `calls`, `instantiates` and `imports` edges against a SCIP index, split by confidence tier. `--scip-json` scores an existing index. | scip-typescript or scip-python, and scip. |
| `aspects/rules.sh` | Rule synthesis: does an LLM turn a plain-language standard into an ast-grep rule that passes the library's held-out tests? It compares the standard alone (plain) with the skill docs added (skill). `--dry-run` checks the library itself; `--candidates DIR` scores rules from elsewhere. `--violations RUN` counts the new rule findings each agent patch introduces, per condition. | ast-grep; claude for generation. |
| `aspects/docs.sh` | Mutation test of the docs drift check: 10 kinds of drift injected into `fixtures/docs-drift`, and the share caught. | aa-docs. |
| `aspects/vapt.sh` | Advisory recall and whether the fix version is exact, safe or insufficient, on `fixtures/vuln-node` (lodash 4.17.15, minimist 1.2.5). `--findings F` scores an existing file. `--dep-guard` gives recall and FPR of the dependency guard on hallucinated vs real package names. | trivy and aa-vapt for scans. |
| `aspects/propose.sh` | Conformance accuracy of propose-check on implementations with a known answer (full, partial, unplanned, none), with recall and precision. `--reading-cost` compares proposal tokens with the same proposal carrying code diffs, which is CodeAtlas style. | aa-propose, ast-grep. |

Caveats:

- The ground truth in `fixtures/vuln-node/expected.json` (4 advisories for lodash 4.17.15 and
  minimist 1.2.5) was checked against the OSV records. It does not claim to list every advisory
  for those versions; add new ones as they are published.
- The docs and propose fixtures were written by the same project as the checkers. Read them as
  regression tests, not as independent evidence. For independent numbers, mutate docs and proposals
  that other people wrote.

## Tests

```bash
eval/tests/run.sh
```

The tests run offline, with no network, docker or model calls. A stub `claude` that refuses prompts
is put first on PATH, so a mistake in the tests cannot spend usage. They cover:

- Syntax and `--help` of every script.
- The statistics: Wilson 15/30 = [0.3315, 0.6685], exact McNemar b=10, c=2 gives p = 0.0386, and the
  seeded bootstrap.
- `compare.sh` on a synthetic paired run, `collect-predictions.sh`, and `evaluate.sh --import-report`.
- `prepare-task.sh` against a local bare repository: HEAD is the base commit, there is no remote, the
  future commit object is absent, and setup files stay out of `git status`.
- `run-agent.sh --dry-run` for the baseline and aastack conditions, and the `fetch-dataset.sh`
  argument handling.
- Every aspect script on fixtures.

## Layout

```text
bin/         the pipeline scripts above
aspects/     aspect checks; aspects/lib/ holds their awk/jq helpers; propose-cases.tsv
conditions/  conditions.tsv, <condition>.md prompt additions, allowed-tools.txt
prompts/     task.md (the task prompt template)
lib/         eval-common.sh, stats.awk + compare.awk, stream-metrics.jq, parquet2jsonl.py, yaml-get.awk
fixtures/    docs-drift, vuln-node, dep-guard
tests/       run.sh and its fixtures (rules, scip)
data/ work/ runs/   generated (git-ignored); override with EVAL_DATA, EVAL_WORK, EVAL_RUNS
```

Other environment variables:

- `EVAL_REPO_URL_TEMPLATE` points clones at mirrors, for example
  `file:///mirrors/{owner}__{name}.git`.
- `EVAL_CLONE_DEPTH` is the history kept before the base commit (default 500).
- `EVAL_PROPOSE_CHECK_CMD` and `EVAL_DEPGUARD_CMD` swap the checkers.
- `HF_TOKEN` is needed for gated datasets.
