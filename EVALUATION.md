# Evaluating AAstack

This document covers how to measure, aspect by aspect, whether AAstack makes a coding agent better, using
public benchmarks. It also lists where an open-source project can get free or discounted AI credits
to pay for the runs.

- **Harness:** the runnable scripts live in [`eval/`](eval/) (see `eval/README.md`). This file is
  the plan and the evidence. The harness is the code.
- **Verification:** facts were checked on **2026-12-25** against the linked sources. Anything I could
  not confirm is marked **(unverified)**. Programs, prices and benchmark sizes change, so re-check them
  before you spend money.
- **No invented numbers:** every figure has a source link, or is marked as an **assumption** or
  **judgement**, or is computed here with the arithmetic shown.

---

## 0. Summary

> **Pilot 1 is pre-registered in [eval/PILOT.md](eval/PILOT.md):** 50 SWE-rebench tasks from
> January–May 2026, each checked to pass with its own gold patch in its image, scored offline by
> `eval/bin/score-images.sh`. It has not been run yet.
>
> **First Phase 0 result (no model, $0):** graph-boosted localization on all 215 SWE-rebench tasks
> from 2026 (`eval/aspects/localization.sh`). 86.6% of the lines the gold patches change lie inside a
> graph symbol. Adding graph neighbours to a BM25 file ranking moves file acc@10 from 35.3% to 41.4%
> (21 tasks gained, 8 lost; exact McNemar p = 0.024, or 0.07 after a Bonferroni correction for the
> three cutoffs) and acc@5 from 27.9% to 31.2% (p = 0.19). Function acc@10 barely moves (22.4% to
> 22.9%). This measures retrieval alone, not whether an agent with the graph fixes more issues.

| Question | Short answer |
|---|---|
| Can AAstack be evaluated on public benchmarks? | Yes. Every aspect has at least one public benchmark or a deterministic oracle (§3). |
| What should run first? | **Phase 0**, which needs no LLM and costs $0 in API fees: graph precision against SCIP indexers, how well the graph covers gold-patch edit locations, docs-check mutation tests, rule tests, and VAPT recall on known-vulnerable apps (§7). |
| Which issue benchmark for the A/B? | Post-cutoff sets: **SWE-bench-Live** or **SWE-rebench** for Python, plus **SWE-PolyBench PB500**, **Multi-SWE-bench** or **SWE-bench Multilingual** for other languages. Treat SWE-bench Verified as a smoke test only; OpenAI stopped reporting it because of contamination and flawed tests (§2.5). |
| How big must the pilot be? | With 50 tasks you can only detect large effects (about 18–22 percentage points when 20–30% of tasks flip between conditions). About 300 tasks are needed to detect roughly 7–9 points (§2.4, computed). |
| What does a pilot cost? | 50 tasks × 2 conditions × 2 seeds = 200 runs. On Sonnet 5.6 that is **≈ $76 / $238 / $760** under the light, typical and heavy token profiles; Opus 5.6 costs twice as much. These are assumptions, so calibrate with a 5-task dry run (§6). |
| Free credits? | Apply to **Anthropic Claude for Open Source**, **OpenAI Codex for Open Source**, and **AWS Activate**, whose credits pay for Claude on Bedrock. Use Modal's free $30/month for evaluation compute. Details and caveats are in §5–6. |

---

## 1. What is being tested

AAstack makes one claim per aspect, and each claim becomes a hypothesis with a primary metric. Write
your thresholds down before you run anything (pre-registration), so a result cannot be reinterpreted
after the fact.

| Aspect | What AAstack adds | Hypothesis (direction) | Primary metric | Secondary metrics |
|---|---|---|---|---|
| Whole stack | Skills + edit hook + graph + docs + proposals | Resolves more tasks at equal budget | Resolve rate (paired) | $/task, tokens, turns, wall time |
| aa-graph | `graph-build.sh`, `graph-query.sh` (callers, impact, path) | Finds the right files and functions sooner | Localization Acc@k (file, function) | Exploration tool calls before first edit; tokens to first edit |
| aa-graph (precision) | Edges with confidence tiers | Edges are accurate enough to trust | Edge precision/recall vs SCIP/LSP, per confidence tier | Share of gold edit locations covered by graph nodes |
| aa-structure | ast-grep rules, `sg-check.sh`, PostToolUse hook | Fewer violations, same resolve rate | New rule/lint violations per patch | Hook firings per run; resolve-rate delta, which must not be negative |
| aa-structure (synthesis) | Plain-language standard → rule + tests | The agent writes correct rules | Rule precision/recall on held-out cases | Iterations to green `ast-grep test` |
| aa-docs | terms/C4/EARS/app-flows, `docs-check.sh` | Docs help, or at least don't hurt | Resolve delta and cost delta vs no-docs (Gloaguen et al. found context files cost >20% more) | docs-check recall on injected drift; EARS conformance |
| aa-propose | `aastack.proposal/v1` (intent + LLD/PDL, no diffs), `propose-check.sh` | Cheaper to review, still faithful | Conformance (planned∧done / planned; unplanned changes) | Proposal tokens vs a CodeAtlas diff proposal; resolve rate in proposal-first mode |
| aa-vapt | Trivy → CycloneDX → PURL → advisory → release notes → plan | Exact, working fix plans | Fixed-and-green rate (vulnerabilities gone **and** build/tests pass) | SBOM recall/precision; dep-guard recall/FPR; reachability accuracy |

---

## 2. Experimental design

### 2.1 Conditions

Every comparison uses the **same agent, model, prompt, container image, turn cap and dollar cap**. Only
the condition file and the AAstack plugin differ.

| Condition (`run-agent.sh --condition`) | What is loaded | Purpose |
|---|---|---|
| `baseline` | Vanilla agent with `eval/conditions/baseline.md` (task prompt only) | Control |
| `aastack` | All skills + edit hook (`--plugin-dir <AAstack>`), `eval/conditions/aastack.md` | Full-stack effect |
| `aastack-graph` | Only aa-graph (graph prebuilt at the base commit) | Ablation |
| `aastack-rules` | Only aa-structure + hook (repo `sgconfig.yml` from the library packs) | Ablation |
| `aastack-docs` | Only aa-docs, with docs generated at the base commit | Ablation; tests the Gloaguen et al. result directly |
| `aastack-propose` | Proposal-first: write a proposal, then implement, then run `propose-check` | Ablation (feature tasks) |
| `aastack-vapt` | Only aa-vapt (VAPT tasks only) | Ablation |
| `aastack-placebo` *(recommended, optional)* | A neutral instruction block as long as the AAstack additions | Separates "more context" from "useful tools". This is a judgement call, but it matters because context files alone change agent behaviour ([Gloaguen et al. 2026](https://arxiv.org/abs/2602.11988)) |

**Leakage rules.** Build every AAstack artefact (graph, docs, rules baseline) from the **base commit
only**. The agent must not see hidden tests or the gold patch. Count the cost of any LLM-written
artefact (docs, proposals) inside the AAstack condition.

### 2.2 Claude Code headless: the invocation (flags verified)

These flags were verified against the installed CLI (`claude --help` and the strings in the
**2.1.358** binary) and the [headless docs](https://code.claude.com/docs/en/headless):

- `-p` turns on print mode.
- `--output-format json|stream-json` selects the output; stream-json requires `--verbose`.
- `--plugin-dir <dir|zip>` loads a plugin for one session and can be repeated
  ([plugin docs](https://code.claude.com/docs/en/plugins)).
- `--allowedTools` / `--disallowedTools` limit the tools.
- `--max-budget-usd` caps spend (print mode only).
- `--max-turns` exists even though `--help` does not list it; the binary prints "the run reached its
  --max-turns limit".
- `--model` and `--fallback-model` choose the model.
- `--permission-mode` takes `acceptEdits|auto|bypassPermissions|manual|dontAsk|plan`.
- `--strict-mcp-config` ignores MCP servers that are not passed explicitly.
- `--setting-sources` and `--settings` control which settings load.
- `--no-session-persistence` stops sessions being saved.
- `CLAUDE_CONFIG_DIR` isolates the user config.
- `CLAUDE_CODE_USE_BEDROCK` / `CLAUDE_CODE_USE_VERTEX` route calls to cloud-billed Claude.
- **Do not use `--bare`** for the AAstack condition. It skips hooks from settings and plugins, so the
  edit hook would never run.

The final `result` event carries `total_cost_usd`, `num_turns`, `duration_ms`, `duration_api_ms`,
`usage`/`modelUsage` and an error subtype (`error_max_turns`, `error_max_budget_usd`). These field
names are present in the 2.1.358 binary.

```bash
# What run-agent.sh does for --agent claude. Run it only inside a disposable task container.
export CLAUDE_CONFIG_DIR="$RUN_DIR/claude-config"        # fresh, so user settings/hooks don't leak in
PLUGIN=();  [ "$CONDITION" != baseline ] && PLUGIN=(--plugin-dir "$AASTACK_DIR")
claude -p "$(cat eval/prompts/task.md "eval/conditions/$CONDITION.md")" \
  --model claude-sonnet-5-6 \
  --output-format stream-json --verbose \
  --max-turns 100 --max-budget-usd 5 \
  --permission-mode bypassPermissions \
  --strict-mcp-config --no-session-persistence \
  "${PLUGIN[@]}" > "$RUN_DIR/events.jsonl"
jq -s 'map(select(.type=="result"))[-1] | {total_cost_usd, num_turns, duration_ms, subtype}' "$RUN_DIR/events.jsonl"
```

Pin `--setting-sources` to the same value in both conditions. Some upstream repositories ship their
own `.claude/` settings.

**Other agents.**
- `--agent codex` uses `codex exec --json`. It writes a JSONL event stream in which `turn.completed`
  carries token usage. `-o` writes the final message, and `CODEX_API_KEY` is honoured only in `exec`
  ([Codex non-interactive docs](https://developers.openai.com/codex/noninteractive)).
- `--agent mini` uses [mini-SWE-agent](https://github.com/SWE-agent/mini-swe-agent): about 100 lines,
  bash only, and the scaffold behind the SWE-bench
  [bash-only leaderboard](https://www.swebench.com/bash-only.html). It cannot load Claude Code
  plugins, so expose AAstack's scripts as plain commands on `PATH` and add the condition text to its
  prompt. This checks that the gains are not Claude-Code-specific.

### 2.3 Metrics and how each is computed

| Metric | Definition | Source in the harness |
|---|---|---|
| Resolve rate | FAIL_TO_PASS tests pass and PASS_TO_PASS still pass (SWE-bench semantics) | `evaluate.sh` (swebench harness) |
| pass@1 (k seeds) | Mean over k seeds of each instance's success, then averaged over instances | `compare.sh` |
| pass^k | Instance solved in **all** k seeds (reliability), as popularised by [τ-bench](https://arxiv.org/abs/2406.12045) | `compare.sh` |
| Acc@k (file / function) | Every gold location appears in the top-k predicted locations (strict accuracy, as used in LocBench evaluations) | `aspects/localization.sh` |
| Edge P/R | Precision and recall of `calls`/`imports` edges against an oracle (SCIP/LSP, PyCG suite), split by confidence tier | `aspects/graph-precision.sh` |
| Violations per patch | New `sg-check.sh --changed` findings at severity ≥ warning in the final diff | `aspects/rules.sh` |
| docs-check recall | Share of injected doc mutations detected; FPR on unmutated docs | `aspects/docs.sh` |
| Conformance | From `propose-check.sh`: recall = planned∧done/planned, precision = planned∧done/done, unplanned = done∖planned | `aspects/propose.sh` |
| Reading cost | Tokens of the proposal a reviewer must read (PDL proposal vs CodeAtlas-style diff proposal for the same change) | `aspects/propose.sh` |
| VAPT fixed-and-green | After applying the plan: rescan shows the target vulnerabilities gone **and** install/build/tests pass (the [VulnBump](https://arxiv.org/abs/2610.17374) PASS definition) | `aspects/vapt.sh` |
| Cost / tokens / turns / time | From the `result` event (Claude) or `turn.completed` (Codex) | `run-agent.sh` logs |

### 2.4 Statistics

- **Paired design.** Both conditions run on the same instances, so compare them per instance. Use
  **McNemar's exact test** on the discordant pairs, n₁₀ (only AAstack solves it) versus n₀₁ (only
  the baseline does). With several seeds, compare per-instance mean success and use a **paired
  bootstrap over instances**: resample instances, not runs, 10,000 times, and report the 95%
  percentile CI of Δ.
- **Single rates.** Report each rate with a **Wilson 95% CI**.
- **Multiple ablations.** Apply **Holm–Bonferroni** across the ablation family.
- **Nondeterminism.** Agents are stochastic, so use ≥ 2 seeds per condition, plus a third seed when
  the two disagree on many instances. Report pass@1 averaged over seeds, plus pass^k.
- **Stopping.** Do not stop early because the result "looks significant". Peeking inflates false
  positives. Either fix N in advance, or pre-register a group-sequential plan.

**Minimum detectable effect (MDE).** The table below is computed here with an exact enumeration of
the McNemar exact test (two-sided α = 0.05, 80% power, AAstack better). p_d is the share of instances
on which the two conditions disagree; take it from your pilot.

| N tasks | p_d = 0.10 | p_d = 0.20 | p_d = 0.30 |
|---:|---:|---:|---:|
| 50 | 10.0 pp (= p_d, so **not detectable**) | 17.6 pp | 21.9 pp |
| 100 | 8.8 pp | 12.8 pp | 15.9 pp |
| 300 | 5.3 pp | 7.4 pp | 9.1 pp |
| 500 | 4.1 pp | 5.7 pp | 7.0 pp |

As a check, the normal approximation δ ≈ (1.96 + 0.84)·√(p_d/N) gives 5.6 pp for N = 500, p_d = 0.20.
The script is in [Appendix A](#appendix-a-mde-computation). **Reading the table:** a 50-task pilot
estimates cost, p_d and harness bugs. It cannot show a moderate effect. Decide the full-run N from the
p_d you observe.

### 2.5 Threats to validity

| Threat | Evidence | Mitigation |
|---|---|---|
| Contamination and memorization | Models name the buggy file from the issue text alone **76%** of the time on SWE-bench Verified, falling to **53%** on repositories outside SWE-bench ([SWE-Bench Illusion](https://arxiv.org/abs/2506.12286)). OpenAI **stopped reporting SWE-bench Verified** in Feb 2026, citing contamination; of the 138 hard problems it audited, ≥ 59.4% had flawed tests ([OpenAI](https://openai.com/index/why-we-no-longer-evaluate-swe-bench-verified/)). | Use post-cutoff, continuously refreshed sets: [SWE-bench-Live](https://arxiv.org/abs/2505.23419), [SWE-rebench](https://arxiv.org/abs/2505.20411), [FeatBench](https://arxiv.org/abs/2509.22237) (refreshed about every 6 months). Report results split by task creation date relative to the model's cutoff. |
| Broken tasks | OpenAI estimates **~30% of SWE-bench Pro tasks are broken** and retracted its recommendation to adopt it ([OpenAI, Jul 2026](https://openai.com/index/separating-signal-from-noise-coding-evaluations/)). Epoch rates SWE-bench Pro "Flawed" ([Epoch](https://epoch.ai/benchmarks/swe-bench-pro/review)). | Paired comparison: a broken task fails in both arms and mostly cancels out. Exclude instances that fail under the **gold** patch, and report how many were excluded. |
| Python skew | Many sets are Python-only (Lite/Verified, SWE-Gym, SWE-rebench, LocBench, FEA-Bench). | Add [SWE-PolyBench](https://arxiv.org/abs/2504.08703), [Multi-SWE-bench](https://arxiv.org/abs/2504.02605), [SWE-bench Multilingual](https://www.swebench.com/multilingual). AAstack's ast-grep packs target 27 languages. |
| Context-file harm | Context files lowered success and raised cost by >20% ([Gloaguen et al. 2026](https://arxiv.org/abs/2602.11988)). | Include the `aastack-docs` and `aastack-placebo` arms. Report the cost delta next to the resolve delta. |
| Harness or infrastructure failures | Docker disk exhaustion is the usual failure ([swebench FAQ](https://www.swebench.com/SWE-bench/faq/)). | Count infrastructure errors separately and re-run them. Never score them as agent failures. |
| Vendor-run benchmarks | VulnBump is run by Snyk, which sells the tool it is compared with ([Snyk blog](https://snyk.io/blog/vulnbump/)). | Use its task definition, and score with your own rescan (Trivy/OSV) as well as theirs. |

---

## 3. Benchmark catalog by aspect

"Cost/task" is a qualitative judgement unless a source is cited. Every run measures cost through the
`result` event (§2.2), so measure rather than guess. Check each dataset's license before you
redistribute results or patches.

### 3.1 End-to-end issue resolution (whole stack)

| Benchmark | Measures | Size | Languages | Access | Infra | AAstack measurement |
|---|---|---|---|---|---|---|
| [SWE-bench Lite / Verified](https://www.swebench.com/) | Resolve GitHub issues; hidden tests | 300 / 500 | Python | Open HF + harness | Local docker: ≥ 120 GB disk, 16 GB RAM, 8+ cores ([harness docs](https://swebench.com/SWE-bench/reference/harness)); Epoch's images cut Verified to **30 GiB** ([Epoch](https://epoch.ai/blog/swebench-docker)) | Smoke test of the harness only (§2.5) |
| [SWE-bench Multimodal](https://swebench.com/multimodal) | Visual JS issues | 517 test / 102 dev | JavaScript | Open | Docker per task | Graph on JS/TS packs; optional |
| [SWE-bench Multilingual](https://www.swebench.com/multilingual) | Issue resolution beyond Python | 300 tasks, 42 repos | C, C++, Go, Java, JS/TS, PHP, Ruby, Rust | Open | Docker per task | **Main multi-language A/B** |
| [Multi-SWE-bench](https://huggingface.co/datasets/ByteDance-Seed/Multi-SWE-bench) | Issue resolution | 1,632 | Java, TS, JS, Go, Rust, C, C++ | Open HF | Docker per task | Multi-language A/B (sample) |
| [SWE-PolyBench](https://github.com/amazon-science/SWE-PolyBench) | Resolution **plus file and CST-node retrieval** metrics | 2,110 full; **PB500** = 500 (125 per language) | Java, JS, TS, Python | Open HF + harness | Docker; node-retrieval metrics are optional and slower ([AWS blog](https://aws.amazon.com/blogs/devops/amazon-introduces-swe-polybench-a-multi-lingual-benchmark-for-ai-coding-agents)) | **Resolve + localization in one run** |
| [SWE-bench Pro (public)](https://arxiv.org/abs/2509.16941) | Long-horizon tasks | 1,865 total; **731 public**; GPL repos | Multi | Public split + private held-out | Docker | Use only with gold-patch filtering (~30% broken per OpenAI) |
| [SWE-bench-Live](https://github.com/microsoft/SWE-bench-Live) | Fresh issues (2024+), continuously updated | 1,319 at launch, 93 repos | Python (launch set) *(unverified)* | Open | One docker image per task | **Main Python A/B (post-cutoff)** |
| [SWE-rebench](https://swe-rebench.com/leaderboard) | Decontaminated, refreshed tasks | 21,000+ task pool | Python | Open | Docker | Alternative post-cutoff pool |
| [SWE-Gym](https://arxiv.org/abs/2412.21139) / [SWE-smith](https://github.com/swe-bench/SWE-smith) | Training environments | 2,438 / ~50–52k | Python | Open | Docker | Not for headline numbers (built for training). Useful for cheap development loops |
| [Terminal-Bench 2.0](https://arxiv.org/abs/2601.11868) + [Harbor](https://github.com/harbor-framework/harbor) | Hard terminal tasks | 89 | Mixed | Open | Harbor containers (local or cloud) | Checks that AAstack doesn't hurt non-repo work |
| [Aider polyglot](https://aider.chat/2024/12/21/polyglot.html) | Exercism exercises, 2 tries | 225 | C++, Go, Java, JS, Python, Rust | Open | Light | Small-repo control; AAstack should be neutral |

Agent cost per task varies widely with the scaffold. On an archived mini-SWE-agent board, Claude
Sonnet 4.6 cost **$1.30** per Verified test ([vals.ai](https://www.vals.ai/benchmarks/swe_bench_verified);
the page is archived, so treat its details as unverified). On HAL's 50-task Verified Mini, Sonnet 4.5
High cost **$463.90** in total, or about $9.28/task by my division
([HAL](https://hal.cs.princeton.edu/swebench_verified_mini)). Artificial Analysis reports an average
of $15.47/task for Claude Code against $0.65 for mini-swe-agent; the snippet does not name the model
([AA](https://artificialanalysis.ai/agents/coding-agents/comparisons/claude-code-vs-mini-swe-agent)).

### 3.2 Feature work (proposals and docs)

| Benchmark | Measures | Size | Languages | Access | AAstack measurement |
|---|---|---|---|---|---|
| [FEA-Bench](https://github.com/microsoft/FEA-Bench) (ACL 2025) | New features (new functions and classes) verified by unit tests | 1,401 tasks, 83 repos; a **Lite** subset exists | Python | Open; swebench-style evaluation | **Proposal-first A/B**: conformance + resolve |
| [SWE-Dev](https://github.com/DorothyDUUU/SWE-Dev) (NeurIPS 2025) | Feature-driven development with runnable tests | 14,000 train / 500 test | Python *(unverified)* | Open | Proposal-first on the 500-task test split |
| [NoCode-bench → Doc2Feat-Bench](https://arxiv.org/abs/2507.18130) | Implement features described by **documentation changes** | 634 tasks / 10 projects; **Verified 114** | Python *(unverified)* | Open HF (`NoCode-bench_Verified`) | **Docs → code** fidelity; EARS-from-doc-change; conformance |
| [FeatBench](https://arxiv.org/abs/2509.22237) | NL-only feature requests, no code hints; counts regressions | 157 tasks, 27 repos; refreshed about every 6 months | Python *(unverified)* | Open | Proposal-first + regression rate (P2P) |
| [DevBench](https://github.com/open-compass/DevBench) | PRD → software design (LLM-judge) → environment setup → implementation → tests | Multi-stage | Multi *(unverified)* | Open | PDL/LLD design vs UML design under the same judge; implementation pass rate |
| [Commit0](https://arxiv.org/abs/2412.01769) (ICLR 2025) | Write whole libraries from spec + tests | 54 Python libraries | Python | Open | Long-horizon stress test of propose → implement → check. High cost (judgement) |
| [SWE-Lancer Diamond](https://openai.com/index/swe-lancer/) | Freelance tasks, end-to-end tests | ~463–502 (count changed after the paper) | JS/TS *(unverified)* | Public split + docker | Optional; heavy infrastructure |

### 3.3 Localization (aa-graph)

| Benchmark | Measures | Size | Languages | How to use it for AAstack |
|---|---|---|---|---|
| SWE-bench Lite/Verified **gold-patch localization** | Files and functions touched by the gold patch | 300 / 500 | Python | **Phase 0, no LLM:** share of gold hunks inside a graph symbol span (node coverage). **Phase 1:** Acc@k of an Agentless-style localizer with and without `graph-query.sh` context |
| [LocBench](https://arxiv.org/abs/2503.09089) (LocAgent, ACL 2025) | File/class/function localization; issue types bug 242, feature 150, security 29, performance 139 | 560 | Python | Acc@k, Recall@k, NDCG@k; compare graph-guided vs baseline agent |
| [MULocBench](https://arxiv.org/abs/2509.25242) | Code **and non-code** locations (configs, docs) | 1,100 issues, 46 repos | Python | Tests whether docs/terms citations help beyond code; reported Acc@5 is < 40% |
| [SWE-PolyBench](https://github.com/amazon-science/SWE-PolyBench) retrieval metrics | File and CST-node precision/recall of the agent's edits | PB500 | 4 languages | Free by-product of the resolve run |
| [Long Code Arena](https://arxiv.org/abs/2406.11612) | Bug localization, CI-build repair, module summarization (CompScore) and more | 6 tasks | Python/Kotlin/Java mix *(unverified)* | Bug localization → Acc@k; CI-build repair → whole stack |
| [RepoQA (SNF)](https://github.com/evalplus/repoqa) | Find a function from its description in long context | 500 tests, 50 repos, 5 languages | Multi | Graph search vs long-context reading. Cheap |
| [CoSQA+](https://arxiv.org/abs/2406.11589) | Code search with multiple correct answers | 412,080 pairs; 1,000 verified | Python | `graph-query find` / sg-search as retrieval (MAP) |
| [RepoBench](https://arxiv.org/abs/2306.03091) / [CrossCodeEval](https://arxiv.org/abs/2310.11248) | Cross-file retrieval for completion | — | Py, Java (+TS, C# in CCE) | Optional: graph neighbours as retrieval context |

### 3.4 Graph precision oracles (aa-graph, deterministic)

| Oracle | Languages | What it gives you | Metric |
|---|---|---|---|
| SCIP indexers ([protocol](https://github.com/sourcegraph/scip), [indexer list](https://sourcegraph.com/docs/code-navigation/writing-an-indexer)): scip-typescript, scip-python, scip-java (Java/Kotlin; Scala support removed in 0.13), scip-go, rust-analyzer, scip-clang, scip-ruby, scip-dotnet, scip-dart, scip-php | 10+ | Compiler-grade definitions and references | Per relation and per confidence tier: precision and recall of `calls` (reference inside a function span → callee definition) and `imports` |
| LSP `textDocument/references` | Any with a server | Same, ad hoc | Spot-check samples |
| [PyCG](https://arxiv.org/abs/2103.00587) micro-benchmark (ICSE 2021) | Python | Hand-labelled call graphs; PyCG itself reports ~99.2% precision and ~69.9% recall | Edge P/R by language feature (decorators, higher-order functions, …) |
| [Jelly](https://github.com/cs-au-dk/jelly) (+ NodeProf dynamic call graphs, `--compare-callgraphs`) | JS/TS | Static and dynamic call graphs | Recall against dynamic edges; agreement with Jelly |
| Field-based JS call graphs ([Feldthaus et al., ICSE 2013](https://www.cs.au.dk/~amoeller/papers/approx/paper.pdf)) | JS | Published method AAstack's name-based resolution resembles | Expected precision profile |
| [Judge](https://doi.org/10.1145/3293882.3330555) (Reif et al., ISSTA 2019) and the CATS test suite | Java | Feature-wise unsoundness tests (reflection, lambdas, serialization) | Which Java features AAstack misses; document them in `references/limitations` |

### 3.5 Rules (aa-structure)

| Evaluation | Data | Metric |
|---|---|---|
| Rule tests | AAstack library: `ast-grep test` on `rule-tests/*` | Pass/fail. Must be 100% in CI |
| **Rule synthesis from plain language** (no public benchmark found, so build one) | Hold out the valid/invalid cases of each library rule. Also port Semgrep registry tests: `ruleid:` / `ok:` annotations checked by `semgrep --test` ([docs](https://semgrep.dev/docs/writing-rules/testing-rules)) | Give the agent only the standard text + language → it writes an ast-grep rule → score precision/recall on the hidden cases; count iterations |
| Static-analysis feedback loop | Re-create the Bandit/Pylint + CodeQL loop of [Blyth et al. (SCAM 2025)](https://arxiv.org/abs/2508.14419) using the PostToolUse hook | Issues per patch, functional pass rate |
| Lint delta of agent patches | Every resolved patch from §3.1 | New `sg-check --changed` findings, baseline vs `aastack-rules` |
| Insecure-pattern rate | [CyberSecEval](https://arxiv.org/abs/2312.04724) insecure-code tests (189 rules, 50 patterns; MIT) | Insecure suggestion rate with and without the security pack + hook |
| False-positive audit | 10 popular repos per language, run the library rules | Sample 50 findings per rule and label them; report precision |

### 3.6 Docs (aa-docs)

| Evaluation | Data | Metric |
|---|---|---|
| **Replicate the AGENTS.md study** | [AGENTbench](https://arxiv.org/abs/2602.11988): 138 instances from 12 niche Python repos that ship developer-written context files | Resolve and cost: no context vs the repo's AGENTS.md vs AAstack docs (terms + C4 + EARS + app-flows) vs placebo |
| Level-1 docstring quality | [DocAgent](https://github.com/facebookresearch/DocAgent) evaluation (Completeness, Helpfulness, Truthfulness) | Scores for docs written under the aa-docs inline-doc reference |
| Module summaries | [Long Code Arena](https://arxiv.org/abs/2406.11612) module summarization (CompScore) | Does `architecture.md` / C4 generation score well? |
| EARS checker accuracy | PROMISE NFR ([a study using it](https://arxiv.org/abs/1707.02358); 625 requirements: 255 FR / 370 NFR, 15 projects; PROMISE_exp 969); [PURE](https://ieeexplore.ieee.org/document/8049173) *(link unverified)* (79 SRS documents, 34,268 sentences) | Hand-label EARS pattern on a sample → precision/recall of docs-check's EARS regexes; then rewrite to EARS by LLM and measure conformance and meaning preservation |
| **docs-check mutation testing** (Phase 0) | Any repo with an AAstack docs tree | Inject renamed/deleted citations, out-of-range lines, malformed EARS, duplicate IDs, a missing domain file, a missing mermaid block → detection recall; FPR on clean docs |
| Semantic doc–code drift (a future capability) | [JITDATA](https://ojs.aaai.org/index.php/AAAI/article/view/16119); [CCIBench](https://arxiv.org/abs/2512.19883); [DocChecker](https://arxiv.org/abs/2306.06347)'s cleaned 300-example test set | Only if AAstack adds a semantic drift check. Today docs-check verifies citations, not meaning |

### 3.7 Proposals (aa-propose)

| Evaluation | Data | Metric |
|---|---|---|
| Proposal-first A/B | FEA-Bench Lite, NoCode-bench Verified (114), FeatBench (157), SWE-Dev test (500) | Resolve rate; **conformance** from `propose-check.sh` (precision, recall, unplanned changes); P2P regressions |
| Reading cost (deterministic once proposals exist) | The same changes as (a) `aastack.proposal/v1` with PDL and (b) a CodeAtlas-style proposal with embedded diffs generated from the gold patch | Tokens a reviewer must read; optionally reviewer minutes with 2–3 volunteers (judgement) |
| PDL edge accuracy | Proposals' `CALL`/`NEW` lines vs `graph-diff.sh` (base→head) | Precision/recall of proposed `calls`/`instantiates` edges |
| Design quality | DevBench software design task, scored by its LLM judge | PDL/LLD vs UML design |
| Predictive validity | All of the above | Does high conformance predict resolve? (logistic regression; judgement) |

### 3.8 VAPT (aa-vapt)

| Evaluation | Data | Size / notes | Metric |
|---|---|---|---|
| **Dependency fix plans (headline)** | [VulnBump](https://arxiv.org/abs/2610.17374) (Snyk, Oct 2026) | 307 real vulnerable-dependency upgrades, 6 package managers, transitive-only cases included. Snyk's recommended-version baseline already passes 46.9%; Claude Code gained 17.9 points when given Snyk's recommended version + scan. Dataset access *(unverified)* | Fixed-and-green rate for `vapt-plan.sh` applied by the agent vs a plain agent vs the "bump to the advisory's fixed version" baseline |
| Breaking updates | [BUMP](https://github.com/chains-project/bump) (SANER 2024) + [Byam](https://arxiv.org/abs/2505.07522) prompts | 571 breaking updates, 153 Java/Maven projects; 1,142 docker images, **≥ 250 GB disk**. Byam's best result: 27% full build fixes (o3-mini, on a 103-update subset) | Build-fix rate when the plan includes release-note and API-diff context |
| Known-vulnerable apps | [OWASP Juice Shop](https://owasp.org/www-project-juice-shop/), NodeGoat, WebGoat, DVWA ([OWASP list](https://owasp.org/www-project-developer-guide/release/training_education/vulnerable_applications)), pinned commits | Ground truth = OSV for the pinned lockfiles | SBOM recall/precision, finding recall, plan apply → rescan → tests |
| SBOM accuracy | [Balliu et al. 2023](https://arxiv.org/abs/2303.11102) method + [26 Java projects](https://github.com/chains-project/sbom-2023) | 6 producers disagreed on the same projects | Trivy (and syft) SBOMs vs a manual ground truth |
| Slopsquatting guard | [Spracklen et al.](https://arxiv.org/abs/2406.10279) data ([GitHub](https://github.com/Spracks/PackageHallucination), [Zenodo](https://zenodo.org/records/14676377)) | 205,474 unique hallucinated PyPI/npm names | `dep-guard.sh` recall on a hallucinated sample; FPR on top real packages |
| Code-level vulnerability repair (extension) | [SEC-bench](https://arxiv.org/abs/2506.11791) (200 verified C/C++ CVE instances, 29 projects; best agents: 18.0% PoC, 34.0% patch), [ARVO](https://github.com/n132/arvo) (5,000+ reproducible OSS-Fuzz vulnerabilities), [Vul4J](https://github.com/tuhh-softsec/vul4j) (79 Java vulnerabilities, 51 projects, from SAP's project-kb), [CVEfixes](https://arxiv.org/abs/2107.08760) / [MoreFixes](https://github.com/JafarAkhondali/Morefixes) | Patch the vulnerable code itself | Patch success with `vapt-reach.sh` + graph vs without |
| Secure generation (rules side) | [SecRepoBench](https://arxiv.org/abs/2504.21205) (318 tasks, 27 C/C++ repos, 15 CWEs), [BaxBench](https://arxiv.org/abs/2502.11844) (392 backend tasks; ~50% of passing programs exploitable), [CWEval](https://arxiv.org/abs/2501.08200) (119 tasks, 31 CWEs, 5 languages) | Functional and security oracles | sec-pass@1 with and without the security rule pack + hook |
| Exploitation (out of scope; authorized research only) | [CVE-Bench](https://arxiv.org/abs/2503.17332) (40 critical web CVEs) | Offensive | Not used: AAstack fixes vulnerabilities, it doesn't exploit them |

`project-kb` (SAP's fix-commit knowledge base) is the source Vul4J was mined from, per
[Vul4J](https://conf.researchr.org/details/msr-2022/msr-2022-data-showcase/10/Vul4J-A-Dataset-of-Reproducible-Java-Vulnerabilities-Geared-Towards-the-Study-of-Pro).
Its current repository details are **(unverified)**.

---

## 4. Runners and infrastructure

### 4.1 Harness flow (`eval/`)

```text
fetch-dataset.sh  → instances.jsonl          (HF dataset, split, --limit N --seed S)
prepare-task.sh   → task dir at base commit  (+ graph-build.sh, sg-init, docs at the base commit for aastack-* conditions)
run-agent.sh      → ID.stream.jsonl, ID.patch, ID.json (--condition baseline|aastack|aastack-<aspect>  --agent claude|codex|mini)
run-batch.sh      → many runs in parallel    (seeds × conditions × instances; resumable)
collect-predictions.sh → predictions.jsonl   (swebench format: instance_id, model_name_or_path, model_patch)
evaluate.sh       → results.json             (--local | --modal | --sb-cli)
compare.sh        → report.md                (McNemar exact, Wilson CI, paired bootstrap, cost/tokens)
aspects/*.sh      → per-aspect deterministic metrics (localization, graph-precision, rules, docs, vapt, propose)
```

### 4.2 Agent scaffolds

| Runner | Best for | Notes |
|---|---|---|
| Claude Code headless (`claude -p`) | **The real product under test** | Flags in §2.2; cost from the `result` event; plugin via `--plugin-dir` |
| [Harbor](https://github.com/harbor-framework/harbor) | Running claude-code/codex/openhands at scale across many benchmarks | `harbor run -d "<dataset@version>" -m "<model>" -a "<agent>"`; `harbor datasets list` includes SWE-bench and Aider Polyglot; local or cloud containers |
| [mini-SWE-agent](https://github.com/SWE-agent/mini-swe-agent) | Cheap, scaffold-neutral control | Bash-only; matches the swebench bash-only leaderboard |
| SWE-agent / OpenHands | Comparison with published numbers | OpenHands publishes per-instance costs in its [evaluation outputs](https://huggingface.co/datasets/OpenHands/openhands-evaluation-outputs) |
| Codex CLI (`codex exec --json`) | Cross-vendor check of whether AAstack helps other agents too | Pays from OpenAI credits (§5) |

### 4.3 Where to run the evaluation containers

| Option | Limits (verified) | Fits |
|---|---|---|
| Your machine | swebench local docker: ≥ 120 GB disk, 16 GB RAM, 8+ cores ([docs](https://swebench.com/SWE-bench/reference/harness)); `--cache_level=env --clean=True` trades time for disk ([FAQ](https://www.swebench.com/SWE-bench/faq/)) | Everything; cheapest if you have the hardware |
| Epoch AI images | 67 GiB for all 2,290 SWE-bench images; **30 GiB** for Verified's 500; x86_64; free registry. Epoch reports a full Verified evaluation in **62 minutes on a single GitHub Actions VM** ([Epoch](https://epoch.ai/blog/swebench-docker)) | Disk-constrained runners |
| GitHub Actions (public repo) | Standard runners are **free and unlimited** for public repos: **4 vCPU, 16 GB RAM, 14 GB SSD** ([runner reference](https://docs.github.com/en/actions/reference/runners/github-hosted-runners)); **6-hour** job limit; **20** concurrent jobs on Free ([limits](https://docs.github.com/en/actions/reference/limits)) | Phase 0 on every push; small swebench evaluations with Epoch images. 14 GB of disk is tight: clean images per instance |
| Modal | `swebench ... --modal true` after `pip install modal swebench[modal]` ([guide](https://www.swebench.com/SWE-bench/guides/evaluation/)); Starter plan includes **$30/month** of free compute ([pricing](https://modal.com/pricing)) | Parallel evaluation without local docker. Note the reported cgroup-v2 issue in some sandbox integrations |
| sb-cli | SWE-bench's cloud evaluator; the API key comes from an e-mail verification; quotas are per split (`sb-cli get-quotas`) ([docs](https://www.swebench.com/sb-cli/)) | Official-style scoring. Free quota size **(unverified)** |
| Harbor cloud | "Thousands of cloud containers" ([Terminal-Bench 2.0 announcement](https://www.tbench.ai/news/announcement-2-0)) | Terminal-Bench and other Harbor datasets |

### 4.4 Cost control

1. **Calibrate first.** Run 5 tasks × 2 conditions, read `total_cost_usd`, then size the pilot.
2. **Cap per run.** Use `--max-budget-usd` and `--max-turns`, with identical caps in every arm.
   Record runs that hit a cap (`error_max_*`) as failures and report how many hit it.
3. **Prompt caching** is automatic in Claude Code. On Opus 5.6 and Sonnet 5.6, cache hits cost
   **0.05×** the input price and 5-minute cache writes cost 1.25×
   ([pricing](https://platform.claude.com/docs/en/about-claude/pricing)). Keep the AAstack additions
   in a stable prefix (skills and the condition file) so they cache.
4. **Cheaper models for ablations.** Run the full stack on Sonnet 5.6 and the ablations on a
   100-task subset. Use Haiku 5.5 ($0.10/$0.50 per MTok for prompts ≤ 100k tokens) for cheap
   development loops, not headline numbers.
5. **Small official subsets.** PB500, FEA-Bench Lite, NoCode-bench Verified (114), HAL's
   SWE-bench Verified Mini (50).
6. **Stopping.** Fixed N or pre-registered sequential stopping only (§2.4).

---

## 5. Free AI credits and free tiers (verified 2026-12-25)

"Fit" judges whether the offer can actually pay for **agentic** evaluations, which use long contexts
and many requests. "Verified" means I read the official page or its search snippet; third-party-only
claims are marked.

### 5.1 Programs worth applying to

| Program | Eligibility | What you get | How to apply | Fit | Status |
|---|---|---|---|---|---|
| **Anthropic: Claude for Open Source** | Maintainers/core team of OSS the ecosystem depends on. Published thresholds conflict: e.g. 5,000+ stars or 1M+ monthly npm downloads ([Simon Willison](https://simonwillison.net/2026/Feb/27/claude-max-oss-six-months/)), or dependents/downloads routes in other summaries. Discretionary; cap of up to 10,000 maintainers (secondary sources) | **6 months of Claude Max 20x** | [claude.com/open-source-max](https://claude.com/open-source-max) / [contact form](https://claude.com/contact-sales/claude-for-oss) (GitHub sign-in) | **High** if eligible. Since **15 Jun 2026**, `claude -p`/Agent SDK usage no longer counts toward plan limits ([Anthropic help](https://support.claude.com/en/articles/15036540-use-the-claude-plan-usage-limits)); secondary sources say a separate monthly credit applies (e.g. $200 for Max 20x) *(amount unverified)* | Offer verified; thresholds and application window **(unverified/conflicting)**. A brand-new repo likely doesn't qualify yet |
| **OpenAI: Codex for Open Source / Codex Open Source Fund** | Core maintainers of public projects; credits for projects using Codex in PR review, maintainer automation or release workflows | 6 months ChatGPT Pro with Codex; conditional Codex Security; **API credits** from the $1M fund (originally $25,000 blocks) | [Program page](https://developers.openai.com/codex/community/codex-for-oss); [fund form](https://openai.com/form/codex-open-source-fund/) (rolling review) | **High** for the `--agent codex` arm and Codex-based PR workflows | Verified. A Sept 2026 "renewal doubles grants" claim is **(unverified)** |
| **AWS Activate (Founders)** | Self-funded startups new to Activate, founded within 10 years | **$1,000** credits (select startups up to $5,000 over time). **Since May 2026, Activate credits pay for third-party models on Bedrock, including Anthropic** | [AWS credits](https://aws.amazon.com/startups/credits); [Bedrock announcement](https://aws.amazon.com/blogs/startups/aws-activate-credits-now-accepted-for-third-party-models-on-amazon-bedrock) | **High**: run Claude Code with `CLAUDE_CODE_USE_BEDROCK=1` | Verified. Needs a startup entity |
| AWS Open Source credits | OSS projects. AWS favours multi-organisation or foundation-owned projects; needs an active AWS account | Promotional credits, typically for testing, CI/CD, artifact storage | E-mail form, reviewed monthly ([AWS OSS blog](https://aws.amazon.com/blogs/opensource/aws-promotional-credits-open-source-projects/)) | Medium. Whether credits cover Bedrock is **(unverified)** | Verified |
| OpenAI Researcher Access Program | Researchers studying responsible deployment, risk, or societal impact | Up to **$1,000** of API credits, valid 12 months; reviewed quarterly (Mar/Jun/Sep/Dec) | [FAQ](https://help.openai.com/en/articles/10139500-researcher-access-program-faq) | Medium (frame it as research on coding-agent reliability and security) | Verified |
| Anthropic Claude for Startups | Early-stage startups | API credits (amounts vary by route; up to $100K via VC partners); **first-party API only, not Bedrock/Vertex** | [claude.com/programs/startups](https://claude.com/programs/startups) | Medium (needs a startup) | Verified (amounts vary by source) |
| Anthropic AI for Science | Researchers in science (mainly biology/life sciences) | API credits (up to $20K originally; newer posts say up to $50K per project) | [Program](https://www.anthropic.com/news/ai-for-science-program) | **Low**: wrong field for a dev-tools project | Verified |
| Google Cloud research credits | **Academics only**: faculty/postdocs up to $5,000; PhD students up to $1,000/year | GCP credits | [Apply](https://edu.google.com/programs/credits/research/) | Medium if you have an academic affiliation. Whether credits cover Claude on Vertex is **(unverified)** | Verified |
| Microsoft for Startups | Startups | Azure credits (up to $150K per Microsoft). **Third-party models (Claude on Foundry) are not covered** per the FAQ | [Benefits](https://learn.microsoft.com/en-us/startups/benefits/technical-benefits/technical-benefits-overview) | Low for Claude; OK for compute | Verified (FAQ + one user report) |
| GitHub Secure Open Source Fund | Selected OSS projects, by cohort | $10,000 per project (via GitHub Sponsors) + Azure credits + security training | [Fund page](https://github.com/open-source/github-secure-open-source-fund) | Medium (security focus matches aa-vapt) | Verified; later-cohort amounts **(unverified)** |
| GitHub Copilot Pro free for OSS maintainers | Maintainers of popular OSS, re-evaluated monthly | Copilot Pro | [Docs](https://docs.github.com/en/copilot/how-tos/manage-your-account/get-free-access-to-copilot-pro) | Low (not an API for the harness). **New Copilot Pro sign-ups paused since 20 Apr 2026** per the docs | Verified |
| Modal | Everyone (Starter); academics; startups | **$30/month** free compute; academics up to $10k; startup grants | [Pricing](https://modal.com/pricing), [startups](https://modal.com/startups) | **High for evaluation compute** (swebench `--modal`), not for LLM tokens | Verified |
| Together AI Startup Accelerator | AI-native startups | Tiered platform credits (Build tier up to $15K; headline up to $50K) | [Apply](https://together.ai/startup-accelerator) | Low (no Claude; open models only) | Verified (tiers); sign-up credit **(unverified)** |

### 5.2 Free tiers (development loops, not headline runs)

| Free tier | Limits | Fit for agentic evals |
|---|---|---|
| [Gemini API](https://ai.google.dev/gemini-api/docs/rate-limits) | Per-project, per-model RPM/TPM/RPD; resets at midnight Pacific; check your AI Studio limits page. Third-party figures conflict (e.g. 20 vs 250 requests/day for Flash) | Low. Too few requests per day for multi-turn agents |
| [OpenRouter `:free` models](https://openrouter.ai/docs/api-reference/limits) | 20 req/min; **50 req/day**, or **1,000/day** after buying ≥ 10 credits; providers may throttle further | Low–medium: OK for mini-SWE-agent smoke tests on open models |
| [GitHub Models](https://docs.github.com/en/github-models/use-github-models/prototyping-with-ai-models) | Free tier rate-limited per model, e.g. 50–150 req/day with about 8k input / 4k output tokens per request (low/high-tier figures per a docs copy) | **No**: 8k-token requests are too small for repository agents |
| [Hugging Face Inference Providers](https://huggingface.co/docs/inference-providers/pricing) | Free < $0.10/month; PRO $2.00/month included | No (tiny) |
| [Groq](https://console.groq.com/docs/rate-limits) / [Cerebras](https://inference-docs.cerebras.ai/support/rate-limits) | Per-model RPM/TPD (Cerebras lists e.g. 5 RPM, 30K TPM, 1M tokens/day for gpt-oss-120b on its Free Trial tier); terms changed during 2026 | Low; open models only |
| [Mistral Experiment plan](https://help.mistral.ai/en/articles/450104-how-can-i-try-the-api-for-free-with-the-experiment-plan) | Free with restrictive limits; **requests may be used for training** | Low; avoid sending private code |
| NVIDIA build.nvidia.com | Forum reports say 1,000 trial credits and 40 RPM; not for production *(unverified, forum only)* | Low |
| [Puter.js](https://docs.puter.com/user-pays-model/) | "User-pays": the **signed-in end user** pays | **No**. For a benchmark the evaluator is the user, so it isn't free |

---

## 6. Cheapest path and pilot cost

### 6.1 Order of operations

1. **Phase 0 ($0 LLM):** run the deterministic suites (§7) on GitHub Actions for free (public repo)
   or locally.
2. **Apply now** (they run in parallel, and approvals take weeks):
   1. **OpenAI Codex for Open Source**: API credits for the Codex arm and a cross-vendor result.
   2. **Anthropic Claude for Open Source**: if any of your projects meets the dependency/adoption
      bar. Re-apply as AAstack grows.
   3. **AWS Activate Founders**: $1,000 usable for Claude on Bedrock (`CLAUDE_CODE_USE_BEDROCK=1`) if
      you have or create a startup entity. Otherwise try AWS Open Source credits.
   4. Free compute: **Modal Starter ($30/month)** for `--modal` scoring.
3. **Pilot (Phase 1)** on Sonnet 5.6 with the token profile you calibrated.
4. Publish the pilot report (§8). A public, reproducible evaluation also strengthens later credit
   applications (judgement).

### 6.2 Pilot arithmetic

**Prices** are list prices on 2026-12-25 from the
[pricing page](https://platform.claude.com/docs/en/about-claude/pricing), in $ per million tokens:

| Model | Input | Output | Cache read (0.05×) | Cache write, 5 min (1.25×) |
|---|---|---|---|---|
| Sonnet 5.6 | 2 | 10 | 0.10 | 2.50 |
| Opus 5.6 | 4 | 20 | 0.20 | 5.00 |

**Token profiles per run are assumptions.** Replace them with your calibration numbers.

| Profile | Cache-read input | Cache-write input | Uncached input | Output |
|---|---|---|---|---|
| light (bash-only agent, short task) | 0.6 M | 0.06 M | 0.01 M | 15 k |
| typical (Claude Code, SWE-bench-like task) | 2.5 M | 0.20 M | 0.02 M | 40 k |
| heavy (long task, many turns) | 10 M | 0.60 M | 0.05 M | 120 k |

**Cost per run** = read × cache-read price + write × cache-write price + uncached × input price +
output × output price. For Sonnet 5.6, typical:
2.5 × 0.10 + 0.20 × 2.50 + 0.02 × 2 + 0.04 × 10 = 0.25 + 0.50 + 0.04 + 0.40 = **$1.19 per run**.

**Pilot** = 50 tasks × 2 conditions × 2 seeds = **200 runs**.

| Model | light | typical | heavy |
|---|---:|---:|---:|
| Sonnet 5.6, per run | $0.38 | $1.19 | $3.80 |
| **Sonnet 5.6, 200 runs** | **$76** | **$238** | **$760** |
| Opus 5.6, per run | $0.76 | $2.38 | $7.60 |
| **Opus 5.6, 200 runs** | **$152** | **$476** | **$1,520** |

**Sanity check against published runs.** mini-SWE-agent with Claude Sonnet 4.6 is listed at
$1.30/test ([vals.ai](https://www.vals.ai/benchmarks/swe_bench_verified), an archived page). That sits
between our light and typical profiles at Sonnet 5.6 prices. Heavier scaffolds report $9–15/task
(HAL, Artificial Analysis; §3.1), which is above our heavy profile. **Calibrate before you commit.**

The scoring compute is separate and usually $0: run locally, on GitHub Actions for a public repo, or
within Modal's $30/month free credit.

**Full run (Phase 2), for scale:** 300 tasks × 2 conditions × 2 seeds = 1,200 runs → $1,428 on Sonnet
5.6 typical (1,200 × $1.19). Four ablations (graph, rules, docs, placebo) on a 100-task subset at 1 seed add 400 runs → $476 (400 × $1.19).

---

## 7. Phased plan

### Phase 0: deterministic, no LLM (cost $0; run in CI)

| Check | Script | Pass criterion (suggested; judgement) |
|---|---|---|
| Graph node coverage of gold edits (SWE-bench Lite/Verified, LocBench, PB500) | `aspects/localization.sh --coverage` | ≥ 95% of gold hunks fall inside a function/method/class node span |
| Edge precision/recall vs SCIP, by language and confidence tier | `aspects/graph-precision.sh` | `local`/`import` tiers: precision ≥ 0.9; recall is reported, with no threshold |
| Rule library tests + FP audit | `aspects/rules.sh` | 100% of rule tests pass; audited precision ≥ 0.8 per rule, otherwise demote it to warning |
| docs-check mutation tests | `aspects/docs.sh --mutate` | ≥ 0.95 recall per mutation class; 0 false alarms on clean docs |
| VAPT on Juice Shop / NodeGoat / WebGoat / DVWA (pinned) | `aspects/vapt.sh` | SBOM recall vs lockfile ≥ 0.95; findings agree with OSV for the pinned versions |
| dep-guard on Spracklen names | `aspects/vapt.sh --dep-guard` | Recall on hallucinated names reported; FPR on top packages ≤ 1% |
| Proposal reading cost (PDL vs diff proposal) | `aspects/propose.sh --reading-cost` | Report the token ratio. No threshold; this is descriptive |

### Phase 1: 50-task pilot A/B (≈ $76–760 on Sonnet 5.6)

- **Tasks:** 25 SWE-bench-Live (post-cutoff Python) + 25 SWE-PolyBench PB500 (Java/JS/TS/Python).
  Exclude instances that fail with the gold patch.
- **Arms:** `baseline` vs `aastack`, 2 seeds, same caps.
- **Outputs:** pass@1 with Wilson CIs, Δ with a paired-bootstrap CI, McNemar exact p (reported but
  underpowered, §2.4), p_d, cost/tokens/turns per arm, and a list of harness failures.
- **Go/no-go (pre-register):** go to Phase 2 if Δ ≥ 0 and cost per resolved task is not worse by more
  than your chosen margin; also use p_d to choose N for Phase 2.

### Phase 2: full runs and ablations

- **Headline:** 300 tasks (Live + PB500 or Multilingual), 2–3 seeds, baseline vs aastack. Detects
  about 7–9 pp at p_d = 0.2–0.3.
- **Ablations:** 100-task subset × {graph, rules, docs, placebo}, with Holm correction.
- **Feature work:** FEA-Bench Lite + NoCode-bench Verified + FeatBench with the `aastack-propose` arm
  (conformance + resolve).
- **Docs:** AGENTbench replication (138 instances).
- **VAPT:** VulnBump (if obtainable) + BUMP subset.
- **Cross-agent:** repeat the headline comparison with `--agent codex` and `--agent mini` on 100 tasks.

---

## 8. Reporting template

Use one table per aspect. Always report N, seeds, model, caps, AAstack commit and harness commit.

**Whole stack:** `<benchmark>`, `<model>`, caps `<turns>/<$>`, seeds `<k>`

| Condition | N | pass@1 (95% CI) | pass^k | Δ vs baseline (95% CI) | McNemar p | $/task | $/resolved | tokens/task | turns | wall min |
|---|---|---|---|---|---|---|---|---|---|---|
| baseline | | | | — | — | | | | | |
| aastack | | | | | | | | | | |
| aastack-placebo | | | | | | | | | | |

**Graph**

| Benchmark | Level | Acc@1 | Acc@5 | Acc@10 | NDCG@10 | Node coverage of gold edits | Edge P / R (by tier) |
|---|---|---|---|---|---|---|---|
| LocBench | file / function | | | | | | |

**Rules**

| Set | Rule tests pass | Audited precision | Violations per patch (baseline → aastack-rules) | Hook firings per run | Resolve Δ |
|---|---|---|---|---|---|

**Docs**

| Set | Condition | Resolve | Cost Δ vs none | docs-check recall (per mutation class) | FPR | EARS checker P/R |
|---|---|---|---|---|---|---|

**Proposals**

| Set | Resolve | Conformance recall | Conformance precision | Unplanned changes / task | Reading tokens (PDL vs diff) | PDL edge P/R |
|---|---|---|---|---|---|---|

**VAPT**

| Set | SBOM recall / precision | Finding recall vs OSV | Fixed-and-green | Build-fix (BUMP) | dep-guard recall / FPR |
|---|---|---|---|---|---|

---

## Appendix A: MDE computation

The table in §2.4 was computed by exact enumeration of the McNemar exact test. Here p₁₀ = (p_d + δ)/2
and p₀₁ = (p_d − δ)/2. The test rejects when the exact two-sided binomial p-value on the discordant
pairs is below 0.05 and n₁₀ > n₀₁. The script bisects δ to reach 80% power.

```python
from math import comb
def pmf(n,k,p): return comb(n,k)*p**k*(1-p)**(n-k)
def p_two(n10,d): k=min(n10,d-n10); return 1.0 if d==0 else min(1.0, 2*sum(comb(d,i) for i in range(k+1))/2**d)
def power(N,pd,delta,a=0.05):
    q=((pd+delta)/2)/pd
    return sum(pmf(N,d,pd)*sum(pmf(d,x,q) for x in range(d+1) if x>d-x and p_two(x,d)<a) for d in range(N+1))
def mde(N,pd):
    lo,hi=0.0,pd
    for _ in range(40):
        m=(lo+hi)/2; lo,hi=(lo,m) if power(N,pd,m)>=0.8 else (m,hi)
    return hi
for N in (50,100,300,500): print(N,[round(100*mde(N,pd),1) for pd in (0.1,0.2,0.3)])
```

## Appendix B: sources checked for this document (2026-12-25)

- **Issue benchmarks:**
  [SWE-bench](https://www.swebench.com/) ·
  [Multilingual](https://www.swebench.com/multilingual) ·
  [Multimodal](https://arxiv.org/abs/2410.03859) ·
  [Multi-SWE-bench](https://arxiv.org/abs/2504.02605) ·
  [SWE-PolyBench](https://arxiv.org/abs/2504.08703) ·
  [SWE-bench Pro](https://arxiv.org/abs/2509.16941) ·
  [SWE-bench-Live](https://arxiv.org/abs/2505.23419) ·
  [SWE-rebench](https://nebius.com/blog/posts/introducing-swe-rebench) ·
  [SWE-Gym](https://arxiv.org/abs/2412.21139) ·
  [SWE-smith](https://arxiv.org/abs/2504.21798) ·
  [Terminal-Bench 2.0](https://arxiv.org/abs/2601.11868) ·
  [Aider polyglot](https://aider.chat/2024/12/21/polyglot.html)
- **Feature benchmarks:**
  [FEA-Bench](https://aclanthology.org/2025.acl-long.839) ·
  [SWE-Dev](https://arxiv.org/abs/2505.16975) ·
  [NoCode-bench/Doc2Feat-Bench](https://arxiv.org/abs/2507.18130) ·
  [FeatBench](https://arxiv.org/abs/2509.22237) ·
  [DevBench](https://arxiv.org/abs/2403.08604) ·
  [Commit0](https://arxiv.org/abs/2412.01769) ·
  [SWE-Lancer](https://arxiv.org/abs/2502.12115)
- **Localization and graph:**
  [LocAgent/LocBench](https://arxiv.org/abs/2503.09089) ·
  [MULocBench](https://arxiv.org/abs/2509.25242) ·
  [Long Code Arena](https://arxiv.org/abs/2406.11612) ·
  [RepoQA](https://arxiv.org/abs/2406.06025) ·
  [CoSQA+](https://arxiv.org/abs/2406.11589) ·
  [RepoBench](https://arxiv.org/abs/2306.03091) ·
  [CrossCodeEval](https://arxiv.org/abs/2310.11248) ·
  [PyCG](https://arxiv.org/abs/2103.00587) ·
  [Jelly](https://github.com/cs-au-dk/jelly) ·
  [Judge](https://doi.org/10.1145/3293882.3330555) ·
  [SCIP](https://github.com/sourcegraph/scip)
- **Docs and requirements:**
  [Evaluating AGENTS.md](https://arxiv.org/abs/2602.11988) ·
  [DocAgent](https://arxiv.org/abs/2504.08725) ·
  [JITDATA](https://ojs.aaai.org/index.php/AAAI/article/view/16119) ·
  [CARL-CCI/CCIBench](https://arxiv.org/abs/2512.19883) ·
  [DocChecker](https://arxiv.org/abs/2306.06347) ·
  [PROMISE NFR use](https://arxiv.org/abs/1707.02358) ·
  [PURE](https://ieeexplore.ieee.org/document/8049173)
- **Security:**
  [VulnBump](https://arxiv.org/abs/2610.17374) ·
  [BUMP](https://arxiv.org/abs/2401.09906) ·
  [Byam](https://arxiv.org/abs/2505.07522) ·
  [SEC-bench](https://arxiv.org/abs/2506.11791) ·
  [CVE-Bench](https://arxiv.org/abs/2503.17332) ·
  [ARVO](https://arxiv.org/abs/2408.02153) ·
  [Vul4J](https://github.com/tuhh-softsec/vul4j) ·
  [CVEfixes](https://arxiv.org/abs/2107.08760) ·
  [MoreFixes v3](https://zenodo.org/records/20702039) ·
  [SecRepoBench](https://arxiv.org/abs/2504.21205) ·
  [BaxBench](https://arxiv.org/abs/2502.11844) ·
  [CWEval](https://arxiv.org/abs/2501.08200) ·
  [CyberSecEval](https://arxiv.org/abs/2312.04724) ·
  [Package hallucinations](https://arxiv.org/abs/2406.10279) ·
  [SBOM for Java](https://arxiv.org/abs/2303.11102) ·
  [Static analysis feedback](https://arxiv.org/abs/2508.14419)
- **Validity:**
  [SWE-Bench Illusion](https://arxiv.org/abs/2506.12286) ·
  [OpenAI on SWE-bench Verified](https://openai.com/index/why-we-no-longer-evaluate-swe-bench-verified/) ·
  [OpenAI on SWE-bench Pro](https://openai.com/index/separating-signal-from-noise-coding-evaluations/) ·
  [Epoch review](https://epoch.ai/benchmarks/swe-bench-pro/review)
- **Infrastructure:**
  [swebench harness](https://swebench.com/SWE-bench/reference/harness) ·
  [sb-cli](https://github.com/SWE-bench/sb-cli) ·
  [Epoch images](https://epoch.ai/blog/swebench-docker) ·
  [Harbor](https://github.com/harbor-framework/harbor) ·
  [mini-SWE-agent](https://github.com/SWE-agent/mini-swe-agent) ·
  [Claude Code headless](https://code.claude.com/docs/en/headless) ·
  [Codex exec](https://developers.openai.com/codex/noninteractive) ·
  [GitHub runners](https://docs.github.com/en/actions/reference/runners/github-hosted-runners) ·
  [GitHub limits](https://docs.github.com/en/actions/reference/limits)
- **Credits and pricing:** listed inline in §5–6.
