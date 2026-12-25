# AAstack research review

What the evidence says about each idea in AAstack, what it does not say, and what we changed because of it.

Reviewed 2026-12-25 for AAstack 0.1.0.

## How to read this

Each idea has four parts:

- **Claim**: what AAstack assumes.
- **Evidence**: the paper, venue, year and the number it reports.
- **Caveats**: threats to validity, and what the evidence does not cover.
- **Design response**: what AAstack does about it.

Every statement carries a label:

- **[E]** is an empirical result from a peer-reviewed paper or a preprint.
- **[P]** is a practitioner or industry source: documentation, standards, or experience reports without a controlled comparison.
- **[J]** is engineering judgement: our reasoning, not a measured result.

Numbers are quoted from abstracts, publisher listings or repository pages checked during this review. Where versions of a paper disagree, both numbers are given. Anything not checked is marked *(unverified)* or *(from memory)*. In the reference list (§11), each entry is marked `[v]` (checked during this review), `[m]` (cited from memory, details unverified) or `[p]` (practitioner source).

"Design response" describes how AAstack 0.1.0 is meant to behave. Where a script does not do this yet, that is a bug to fix, not a claim.

## 1. Summary

| # | Idea | Verdict | Why | Where it lives |
|---|---|---|---|---|
| 1 | Structural search and ast-grep rules as code standards and architecture tests | **Adopt with changes** | Structure-aware tools help agents and people. Noisy or untested rules get ignored, so every rule needs tests, a severity and a baseline. | `skills/aa-structure` (`sg-init`, `sg-new-rule`, `sg-test`, `sg-check`, `sg-search`, `sg-explain`, `sg-standards`), `hooks/hooks.json` |
| 2a | Level 1: inline docs (JSDoc, docstrings) | **Adopt with changes** | Wrong docs hurt LLMs more than missing ones. Require docs on exported symbols and measure them; do not demand docs on everything. | `skills/aa-docs` (`docs-coverage`, which reads the graph's `doc` and `exported` flags) |
| 2b | Level 2: intent docs (`terms.md`, C4 L1/L2, `techstack.md`, `architecture.md`, `testcases.md`) | **Adopt with changes** | Traceability measurably helps maintenance. Long, always-loaded context hurts agents. So docs stay small, linked to code, linted, and read on demand. | `skills/aa-docs` (`docs-init`, `docs-add-domain`, `docs-check`, `docs-trace`) |
| 2c | `app-flows/<domain>.md`: Cockburn use cases with code citations | **Adopt** | Use cases written to a strict template can be turned into tests automatically. Code citations are checked against the graph. | `docs/app-flows/`, `docs-check` |
| 2d | `ears/<domain>.md`: EARS requirement tables | **Adopt** | EARS comes from industry, has five testable patterns and is already used by AI spec tools. Its IDs link requirements, tests and proposals. | `docs/ears/`, `docs-check`, `docs-trace` |
| 3 | AST code graph built with bash and ast-grep, plus a static viewer | **Adopt with changes** | Graph indexes improve code localization and cut cost. Name-based resolution is imprecise, so every edge carries a confidence tier and precise tools remain an escalation path. | `skills/aa-graph` (`graph-build`, `graph-query`, `graph-check`, `graph-diff`, `graph-serve`, `viewer/`) |
| 3b | CodeAtlas proposals with embedded code diffs | **Replace** | Diffs duplicate the implementation, go stale and get reviewed twice. Plan-then-code research favours structured pseudocode, contracts and tests, checked after the fact. | `skills/aa-propose` (`propose-new`, `propose-validate`, `propose-impact`, `propose-check`, `propose-md`) |
| 4 | VAPT: Trivy → CycloneDX → PURL → advisory → upstream notes → exact fix | **Adopt with changes** | SBOMs disagree, naive vulnerability counts overstate risk, and upgrades break builds. Add triage, reachability, semver-aware fix plans and VEX. | `skills/aa-vapt` (`vapt-sbom`, `vapt-scan`, `vapt-triage`, `purl.sh`, `purl-repo.sh`, `vapt-advisory`, `vapt-notes`, `vapt-reach`, `vapt-plan`, `vapt-vex`, `dep-guard`) |
| 5 | Extras: edit-time hook, mutation-guided tests, ADRs, dep-guard, codemods, metrics | **Adopt** (the evidence varies; see §7) | Each one closes a gap that the research points to. | §7 |

## 2. Idea 1: structural search and rules as architectural tests

**Claim.** The user states a standard in plain words, such as "no `console.log` in `src/`" or "the UI must not import the database layer". The agent writes an ast-grep rule and its tests. The rule then does three jobs:

- a **search** that understands code structure;
- a **lint** check;
- an **architecture test** that runs in CI and after every edit.

**Evidence.**

- Agent tools that understand code structure beat a raw shell. [E]
  - **SWE-agent** (NeurIPS 2024):
    - It designed an "agent-computer interface" of search, view and edit commands.
    - Its edit command lints every edit. An edit that introduces a syntax error is reverted, and the agent sees the error with a before/after snippet.
    - With GPT-4 Turbo it solved 12.47% of the 2,294 SWE-bench tasks. It solved 10.7 percentage points more instances than a baseline agent that had only a Linux shell.
    - Its ablations report that without the error type agents misdiagnose their mistake, and without the snippet they repeat the same command more often. The exact ablation deltas were not re-checked.
  - **AutoCodeRover** (ISSTA 2024) gives the LLM AST-level search APIs (classes, methods, methods inside a class) instead of a file view. It reports 19% on SWE-bench Lite at about $0.43 per issue. Earlier preprints reported 22%.
  - **Agentless** (FSE 2025) narrows down in a fixed pipeline: file, then class or function, then the edit location. It reported 32.00% on SWE-bench Lite (96 fixes) at $0.70 per issue in its v2 preprint. Its v1 preprint reported 27.33%.
- LLMs can write checkers, but those checkers are noisy. [E] **KNighter** (SOSP 2025) had an LLM synthesize static-analysis checkers from 61 historical Linux patches.
  - 37 checkers were kept as high quality.
  - Their false-positive rate was about 35%.
  - The latest preprint reports 92 new kernel bugs found: 77 confirmed and 57 fixed.
- Static-analysis feedback improves generated code beyond "the tests pass". [E] Blyth et al. (SCAM 2025) fed Bandit and Pylint findings back to the model in a loop on Python tasks. They report gains in security, readability and reliability; their exact percentages were not re-checked.
- Noise decides whether people use a checker at all. [E]
  - Johnson et al. (ICSE 2013) found that false positives and poorly presented warnings are the main reasons developers do not use static analysis tools *(from memory)*.
  - Google's **Tricorder** (ICSE 2015) and its CACM follow-up (2018) define an *effective false positive* as any finding that developers do not act on. Tricorder tracks a "not useful" rate for each analyzer. Later papers report its target as below about 10%; the primary wording was not re-checked.
- Architecture rules are a reflexion model. [E] Murphy, Notkin and Sullivan (FSE 1995) map source entities onto an intended high-level model, then report where code and model agree, where they diverge and what is absent *(from memory)*. AAstack's `layers.json`, checked by `graph-check`, applies that idea to the code graph. ArchUnit is the practitioner precedent for "architecture as unit tests" [P].
- Structural rewriting scales. [E]
  - Coccinelle's semantic patches (EuroSys 2008) were built to apply "collateral evolutions" across Linux drivers *(from memory)*.
  - At Google (FSE 2025 industry track), three developers ran 39 migrations over twelve months. An LLM generated 74.45% of the 595 code changes and 69.46% of the edits, and developers estimated a 50% saving in total time compared with earlier manual migrations.
  - A companion Google report says the method combines AST-based techniques, heuristics and LLMs.

**Caveats.**

- SWE-bench is drawn from 12 Python repositories (Jimenez et al., ICLR 2024). Multi-SWE-bench exists because results do not carry over across languages automatically. Its v1 has 1,632 instances in Java, TypeScript, JavaScript, Go, Rust, C and C++. Its NeurIPS 2025 version adds Python, for 2,132 instances.
- ast-grep patterns are syntactic. They know nothing about types, aliasing or data flow, so they cannot soundly express "untrusted input never reaches SQL". That needs a taint engine such as CodeQL or Semgrep's dataflow mode [J].
- A plain-language standard can become the wrong rule, and a wrong rule can fail quietly. In ast-grep 0.51.4 we saw three such cases while building AAstack:
  - A rule that matches nothing reports nothing, which looks like a pass.
  - A duplicate rule id makes the scan exit 8 ("Duplicate rule id"), but piped into jq without `pipefail` the failure is silent and reads as "no findings". `--inline-rules` skips the duplicate check entirely.
  - One invalid node kind makes the whole configuration fail (exit 8).

**Design response.**

- **No rule without tests.** `sg-new-rule` creates the rule and a rule-test file with `valid:` and `invalid:` snippets. `sg-test` runs `ast-grep test`. If a rule does not match its `invalid` cases, the test fails, which catches the "matches nothing" case.
- **Three severities.**
  - `error` blocks edits and CI.
  - `warning` is reported but does not block.
  - `hint` is for search only.
  - A new rule starts as `warning` until its tests pass and a repo-wide scan looks clean [J].
- **Only new findings fail.**
  - `sg-check --baseline` records the findings that already exist, so only new ones fail.
  - `--changed` scans only the changed files.
  - This follows the Tricorder lesson: show findings people can act on, at the point of change. The exact mechanism is our judgement [J].
- **Edit-time feedback.** The PostToolUse hook runs `ast-grep scan` on the edited file only. It exits with code 2 and writes the findings to stderr, which Claude Code feeds back to the model after the edit. This is SWE-agent's guardrail without the revert. The hook does nothing when the project has no `sgconfig.yml`.
- **Loud failures.** `sg-check` validates the configuration (duplicate ids, invalid node kinds) before scanning, so a broken rule set fails loudly.
- **Two homes for rules.** Rules that span files live on the graph (`layers.json`, checked by `graph-check`). Single-file rules stay in ast-grep. One plain-language standard can produce both.
- **One source for the standard.** `sg-standards` generates `docs/standards.md` from rule metadata (id, message, note, severity). The readable standard and the enforced rule therefore come from the same place.
- **Codemods as rules.** Mechanical codemods use ast-grep `fix:` rules with tests rather than free-form LLM edits (§7.5).

## 3. Idea 2: two-level documentation

### 3.1 Level 1: inline docs

**Claim.** JSDoc, docstrings and their equivalents in other languages help both people and agents.

**Evidence.**

- Wrong docs are worse than no docs. [E] Macke and Doyle (Findings of NAACL 2024) asked LLMs to write unit tests for HumanEval functions under different documentation conditions. Incorrect documentation greatly hindered code understanding; incomplete or missing documentation had no significant effect.
- Names matter a lot. [E] Wang et al. (arXiv 2307.12488, 2023) show that LLM performance on code-analysis tasks drops sharply when identifiers are replaced or shuffled.
- Documentation problems are mostly about content. [E] Aghajani et al. (ICSE 2019) built a taxonomy of 162 documentation issue types from 878 artifacts. It covers:
  - what the docs say (for example correctness, completeness and up-to-dateness);
  - how it is presented;
  - the documentation process;
  - tool support.

**Caveats.** None of these studies compared agents editing real repositories with and without docstrings. The finding that missing docs matter little comes from small HumanEval functions. Its effect on large codebases is untested.

**Design response.**

- Require docs on **exported** symbols (the public API), not on everything. `docs-coverage` reports coverage per file and per domain from the graph's `exported` and `doc` flags.
- Treat a wrong docstring as a bug, not a style issue. Rules flag placeholder comments such as "TODO: document", because they look like docs and say nothing.
- Names follow the vocabulary in `terms.md`. Its Terms table is the shared glossary across repositories.
- `aa-docs` includes a per-language reference of the standard doc syntax, so the agent writes idiomatic docs:

  | Language | Doc syntax |
  |---|---|
  | TypeScript, JavaScript | JSDoc / TSDoc |
  | Python | PEP 257 docstrings |
  | Go | doc comments |
  | Java | Javadoc |
  | Kotlin | KDoc |
  | Scala | Scaladoc |
  | C# | XML doc comments |
  | Rust | rustdoc |
  | Swift | DocC markup |
  | Ruby | YARD |
  | PHP | PHPDoc |
  | C, C++ | Doxygen |
  | Elixir | `@moduledoc` / `@doc` |
  | Haskell | Haddock |
  | Lua | LDoc |
  | Dart | dartdoc |
  | Solidity | NatSpec |
  | Bash | a comment header (there is no standard) |

### 3.2 Level 2: intent docs

The intent docs live in `docs/`:

- `terms.md`
- `c4-l1-context.md` and `c4-l2-containers.md`
- `techstack.md`, `architecture.md` and `testcases.md`
- `app-flows/<domain>.md` and `ears/<domain>.md`
- ADRs and proposals

**Claim.** Intent docs say why the code exists, what it does and who it is for, which code cannot say. Linking them to code and tests keeps them useful.

**Evidence.**

- Traceability pays off. [E] In a controlled experiment, Mäder and Egyed (EMSE 2015) had 71 subjects do real maintenance tasks. With requirements-to-code traceability, subjects were on average 24% faster and produced 50% more correct solutions.
- People consult high-level docs even when they are stale. [E] Lethbridge, Singer and Forward (IEEE Software 2003) found that engineers rarely update documentation but still consult high-level, abstract documents *(from memory)*.
- Context given to agents must be minimal. [E] Gloaguen et al. (arXiv 2602.11988, 2026) evaluated repository context files (AGENTS.md or CLAUDE.md style) across several agents and models.
  - Compared with no repository context, context files tended to *reduce* task success and raised inference cost by more than 20%.
  - LLM-generated files hurt. Developer-written files helped only slightly.
  - Both kinds made agents explore more (more testing, more file traversal), and agents followed their instructions. Unnecessary requirements therefore made tasks harder.
  - The authors recommend that context files describe only minimal requirements.
- C4 is a practitioner model by Simon Brown [P]. We know of no controlled study of it. We use it because level 1 (system context) and level 2 (containers) are the two views people rarely get from the code itself.

**Caveats.** Mäder and Egyed measured people, not agents. Gloaguen et al. measured context files that are always loaded, not docs that an agent opens when needed. Their warning still applies: every extra instruction costs tokens and attention.

**Design response.**

- Docs are **not** loaded into the agent's context by default. A skill opens only the domain file the task needs: the `terms.md` row, then `ears/<domain>.md`, then `app-flows/<domain>.md`.
- The matrix in `testcases.md` is **generated**, not written by hand; the prose around it is. `docs-trace` builds the EARS-to-test matrix from the "Verified by" columns and the test files. It lists requirements that have no test and tests that have no requirement.
- `docs-check` lints the docs for drift. It checks that:
  - every domain in `terms.md` has an `app-flows/` file and an `ears/` file;
  - every EARS ID is unique and starts with its domain's code (for example `PAY-003`);
  - every requirement matches its EARS pattern (one regex per pattern);
  - every code citation `path::Symbol` resolves in `graph.json` (with a grep fallback when there is no graph);
  - every "Verified by" test exists;
  - the mandatory Cockburn fields are present;
  - each C4 file contains a Mermaid block.
- C4 diagrams use a Mermaid `flowchart`, which renders on GitHub without plugins, rather than the experimental `C4Context` syntax. Only levels 1 and 2 are written by hand. Component and code views come from the graph viewer, so they cannot drift.
- `techstack.md` and `architecture.md` stay short and point to ADRs for the "why".

### 3.3 App flows: Cockburn use cases

**Evidence.**

- [E] UMTG (Wang, Pastore, Goknil and Briand; IEEE TSE 2022) takes use cases written in a restricted template (RUCM) and processes them with NLP.
  - In two industrial case studies, it correctly translated 95% of use-case steps into the formal (OCL) constraints needed to generate test data.
  - It then generated acceptance tests, including tests for critical scenarios that experts had not considered.
- [P] Cockburn's "fully dressed" template (*Writing Effective Use Cases*, 2001) has these fields: goal level, primary actor, stakeholders and interests, preconditions, minimal and success guarantees, trigger, main success scenario, and extensions.

**Design response.**

- Each domain has one file.
- Each use case has:
  - an ID, such as `UC-PAY-01`;
  - the fully dressed fields;
  - numbered steps in the main scenario;
  - extensions keyed to the step they branch from (`3a.`).
- Business text stays plain. Code citations go in a separate "App logic" list for each step, so business readers can skip them and `docs-check` can verify them.
- Tests in proposals refer to use cases by ID.

### 3.4 EARS requirements

**Evidence.**

- [E] Mavin, Wilkinson, Harwood and Novak (RE 2009) introduced EARS at Rolls-Royce for aero-engine control requirements. EARS is a small set of sentence patterns that reduce ambiguity and make each requirement testable:
  - ubiquitous;
  - event-driven ("When");
  - state-driven ("While");
  - optional feature ("Where");
  - unwanted behaviour ("If … then").
- [P] Kiro, an AI coding tool, writes the `requirements.md` of its specs in EARS, followed by `design.md` and `tasks.md`.

**Caveats.** We found no controlled study showing that agents implement EARS requirements more correctly than free-form ones. The case for EARS is indirect: it is unambiguous, it can be checked with a regex, and it gives stable IDs for traceability [J].

**Design response.**

- Each table has the columns `ID | Pattern | Requirement | Rationale | Source | Verified by | Status`.
- Proposals cite EARS IDs in `intent.requirements`. Tests cite them in `verifies`. `docs-trace` closes the loop.

## 4. Idea 3: AST code graph

**Claim.** A graph of the repository helps agents find code and helps people see the impact of a change. It is built from bash with ast-grep and jq.

- **Nodes:** packages, directories, files, classes, interfaces, enums, types, functions, methods, fields, variables, constants and external packages.
- **Edges:** `imports`, `calls`, `instantiates`, `renders`, `extends`, `implements` and `depends_on`.

**Evidence.**

- [E] **LocAgent** (ACL 2025) indexes a repository as a directed graph of directories, files, classes and functions, with contain, import, invoke and inherit edges. Indexing takes seconds. It reports:
  - 92.7% accuracy in finding the right file;
  - a 12% gain in issue-resolution Pass@10;
  - a fine-tuned Qwen-2.5-Coder-Instruct-32B that matches proprietary models at about 86% lower cost.
- [E] **RepoGraph** (ICLR 2025) builds a dependency graph down to individual lines and retrieves the neighbourhood around a search term (a k-hop ego-graph). It was evaluated as a plug-in in four existing SWE-bench frameworks, and on CrossCodeEval for transfer. Its headline numbers were not re-checked.
- [E] **CodexGraph** (NAACL 2025) stores the code graph in a graph database and lets the agent write graph queries. It was evaluated on CrossCodeEval, SWE-bench and EvoCodeBench, for Python only.
- [E] **cAST** (Findings of EMNLP 2025) chunks code along AST boundaries, using tree-sitter, instead of by lines. This improves retrieval by 4.3 Recall@5 points on RepoEval and generation by 2.67 Pass@1 points on SWE-bench.
- [E] **Codebase-Memory** (arXiv 2603.27277, 2026) is a tree-sitter graph stored in SQLite, with 14 MCP query tools across 66 languages. On 31 repositories it reached 83% answer quality, against 92% for an agent that explores files directly. It used about a tenth of the tokens and 2.1 times fewer tool calls.

**Precision limits (read before you trust an edge).**

- AAstack resolves names, not types. If the type of `x` is unknown, a call `x.save()` can only be matched by the method name. Feldthaus et al. (ICSE 2013) made the same trade-off for JavaScript IDE services: their field-based call graph merges properties that share a name. It is unsound in theory, but it was fast and accurate enough in practice.
- Even dedicated analyzers miss calls.
  - PyCG (ICSE 2021), a Python-only call-graph generator, reports 99.2% precision but 69.9% recall on its benchmark.
  - Java static call graphs miss edges created by reflection, dynamic proxies and serialization (Sui et al., ICSE 2020; *from memory*).
  - Livshits et al. ("In Defense of Soundiness", CACM 2015; *from memory*) argue that practical analyses are unsound for dynamic features and should state which ones.
- Every edge in `graph.json` therefore carries a `confidence`:

  | Tier | Meaning | Safe use |
  |---|---|---|
  | `local` | The target is defined in the same file, or is a `this`/`self` member. | Anything. |
  | `import` | Resolved through an import of the target. | Anything. |
  | `scoped` | Same directory or package; no import needed. | Navigation and impact analysis. |
  | `unique` | The only definition with that name in the repository. | Navigation and impact analysis; verify before refactoring. |
  | `ambiguous` | 2 or 3 candidates, with one edge to each. | Impact analysis only, where over-approximating is the safer error. |

  Unresolved references are counted in `meta.counts.unresolvedRefs`, so each graph tells you how much it missed.
- Local variables inside functions are not nodes. They would multiply the size of the graph without helping navigation. Module-level variables and constants, and class fields, are nodes [J].
- Known blind spots:
  - dynamic dispatch through interfaces (the graph links a call to the interface method and adds `implements` edges, but it does not link each override);
  - dependency injection and reflection;
  - imports built from strings;
  - macros and generated code;
  - monkey-patching.
- When the stakes require it, escalate to precise tools [J]:
  - For large rename or move refactors, use the language server (LSP) or the compiler's own refactoring.
  - For cross-repository navigation at scale, use SCIP indexes or stack graphs. Stack graphs (Creager and van Antwerpen, EVCS 2023) are also built from syntax, but they encode each language's scoping rules. They resolve names precisely, file by file and incrementally, and they power GitHub's precise code navigation.
  - For a security claim that vulnerable code is *not* reachable, use a real call-graph or taint tool, not this graph (see §6).
- The graph format leaves room for a higher tier (for example `precise`) imported from SCIP or LSP. Version 0.1.0 does not implement it.

**Caveats.** Gains have been measured on localization and SWE-style benchmarks, mostly in Python. The Codebase-Memory result is the honest summary: a graph is a cheap first pass. It answers structural questions ("who calls this?", "what depends on that?") but does not replace reading the code.

**Design response.**

- The graph is built with bash 3.2, jq and ast-grep only. There are no runtime dependencies, so it runs unchanged on macOS and in Linux CI.
- Extraction rules come in per-language "packs". Each pack is validated against its grammar when the graph is built, and the result is cached. A rule with an invalid node kind is dropped with a warning instead of breaking the whole scan.
- External packages become `ext:<purl-type>/<name>` nodes that carry a PURL. The PURL is the join key for the reachability step in `aa-vapt`. Standard-library modules are dropped unless you pass `--std`.
- `graph-check` runs the cheap, well-understood checks:
  - import cycles at file, directory and package level (Tarjan's algorithm in jq; the shortest cycle is printed);
  - allowed and forbidden edges between layers in `layers.json` (the reflexion model);
  - fan-in and fan-out limits;
  - the share of unresolved imports.
  Orphans (symbols nothing references) are a `graph-query` heuristic and never fail a build.
- `graph-diff` compares two graphs (base and head). Proposals and their conformance check use it (§5).
- The viewer is a static HTML and JavaScript page with no dependencies.
  - You open the file and load `graph.json`.
  - You drill down from packages to symbols, filter by confidence, and overlay proposals.
  - Loading works by file picker, drag-and-drop or folder access. Folder access uses the File System Access API (`showDirectoryPicker`), which only Chromium-based browsers support; other browsers fall back to the file picker [P].

## 5. Idea 3b: proposals, a strict evaluation

### 5.1 What CodeAtlas proposals are

A `codeatlas.proposal/v1` file has two parts:

- A `plan`: summary, motivation, approach, steps, risks, testing, rollout, open questions and out of scope.
- A list of `changes`, each an operation on a node (add, modify, remove, move) or an edge (add, remove).

Each change carries `seq`, `rationale`, `step` and the **code**: a unified diff, a before/after pair or the full new text. CodeAtlas ADR 0026 explains why: *Apply* writes exactly the code that was reviewed, deterministically.

### 5.2 Problems

1. **Duplication.** The code in the proposal *is* the implementation. It gets reviewed once as a proposal and again as a pull request. Any fix made during implementation makes the proposal wrong, and wrong documentation is worse than none (Macke and Doyle, §3.1).
2. **Staleness.** A diff is anchored to a base text, so any commit that touches the same region invalidates it. Before/after blocks drift silently. A long-lived proposal turns into a second, unmerged branch [J].
3. **Cost at the wrong time.** Full code is the longest and most expensive output to generate, and it is generated before anyone has agreed on the design. If the design is rejected, that work is wasted [J].
4. **The wrong level for review.** A design review should judge interfaces, contracts, data flow and impact. A diff buries them in syntax. Reviewers already report that understanding the change is the main challenge of modern code review (Bacchelli and Bird, ICSE 2013; *from memory*).
5. **Graph operations and code can disagree.** A change can say `add_edge A→B` while its diff never calls B. Nothing in the format forces the two to agree [J].

### 5.3 What embedded code buys, and when it is still worth it

Deterministic Apply guarantees that what was approved is exactly what lands. That matters in two cases:

- **Mechanical, repeated changes**, such as renaming an API across 200 call sites. Here a reviewed *rule* beats a reviewed diff. An ast-grep `fix:` rule with tests is short and reviewable, and it can be re-run on a moving codebase without going stale. Coccinelle and Google's AST-plus-LLM migrations (§2) are the precedents.
- **Bit-exact approval**, as in regulated code. In that case, approve the pull request itself. It is already the deterministic artifact.

Everywhere else, AAstack trades deterministic *apply* for deterministic *verification*. Anyone, agent or person, writes the code, and `propose-check` shows whether it matches the approved design.

### 5.4 The replacement: `aastack.proposal/v1`

| Section | Fields | Purpose |
|---|---|---|
| `intent` | `summary`, `why`, `requirements` (EARS IDs), `use_cases` (UC IDs), `non_goals` | Why the change exists, linked to the docs. |
| `plan` | `steps`, `risks`, `tests` (given/when/then, with `verifies: [EARS IDs]`), `rollout`, `open_questions` | How the change will be made and proven. |
| `changes[]` | `seq`, `step`, `op` (`add`, `modify`, `remove`, `move`, `rename`, `add_edge`, `remove_edge`), `node` (graph id), `kind`, `rationale`, `lld` | What changes in the graph. |
| `changes[].lld` | `signature` (typed), `requires` / `ensures` / `raises`, `pdl` | The low-level design, without code. |

**PDL.**

- PDL lines use these keywords: `SET`, `CALL <node-id>`, `NEW <node-id>`, `IF` / `ELSE`, `FOR EACH`, `WHILE`, `TRY` / `CATCH`, `RETURN`, `RAISE` and `EMIT`. Indentation shows nesting.
- `CALL` and `NEW` targets are graph node ids. They become proposed `calls` and `instantiates` edges, and `propose-impact` walks the graph from them.
- The viewer draws PDL as a Nassi–Shneiderman diagram.

**Compatibility.** CodeAtlas proposals can still be read. Their plan maps onto `intent` and `plan`, and their changes map onto graph operations.

An illustrative change:

```json
{
  "seq": 2, "step": "S2", "op": "add", "kind": "method",
  "node": "src/lib/cart.ts::Cart.applyCoupon",
  "rationale": "PAY-004 requires coupons to apply before tax.",
  "lld": {
    "signature": "applyCoupon(code: string): Cents",
    "requires": ["code is non-empty"],
    "ensures": ["result <= subtotal()", "cart lines are unchanged"],
    "raises": ["CouponExpired when the coupon's end date has passed"],
    "pdl": [
      "SET coupon = CALL src/lib/coupons.ts::findCoupon(code)",
      "IF coupon is expired:",
      "  RAISE CouponExpired",
      "SET sub = CALL src/lib/cart.ts::Cart.subtotal()",
      "RETURN CALL src/lib/money.ts::roundCents(sub * (1 - coupon.rate))"
    ]
  }
}
```

**Evidence for the redesign.**

- [E] **PDL** (Caine and Gordon, AFIPS NCC 1975) is a design language: structured English with a few control constructs, which a tool turns into design documents. It is a fifty-year-old answer to "design detail without code".
- [E] **Nassi–Shneiderman diagrams** (SIGPLAN Notices 1973; *from memory*) are structured flowcharts made of nested boxes, with no arbitrary jumps. Each box maps to one PDL construct.
- [P] **Design by Contract** (Meyer, IEEE Computer 1992; *from memory*) states preconditions, postconditions and invariants as checkable obligations. In AAstack, `requires` and `ensures` become test cases and assertions.
- [E] **SCoT** (TOSEM 2025) asks the model to write the program's structure first, from sequence, branch and loop constructs, and then the code. This improved Pass@1 by up to 13.79% over chain-of-thought on HumanEval; it was also evaluated on MBPP and MBCPP. PDL is exactly that structure, made reviewable.
- [E] **Self-planning** (TOSEM 2024) writes plan steps first, then the code. It gained up to 25.4% relative Pass@1 over direct generation and up to 11.9% over chain-of-thought. Human raters also judged the code more correct, readable and robust.
- [E] **CodePlan** (FSE 2024) treats repository-level edits as a plan over a dependency graph, with incremental impact analysis. In the arXiv version, 5 of 6 repositories passed the validity checks (they built without errors and the edits were correct); the baselines passed none. The FSE camera-ready count was not re-checked.
- [E] **TiCoder** (IEEE TSE 2024) uses tests to pin down what the user means.
  - Pass@1 rose by about 46 points (absolute) within five interactions: 45.73% or 45.97%, depending on the version.
  - A user study with 15 programmers reported lower cognitive load.
  - This is why `plan.tests` uses given/when/then and each test has `verifies`.
- [E] **UMTG** (TSE 2022; §3.3) shows that use cases can drive test generation. This is why proposals cite use-case IDs.

**Conformance (`propose-check`).**

1. Build the graph at the base revision and at HEAD, and diff the two with `graph-diff`.
2. Map the `git diff -U0` hunks onto the line spans of symbols.
3. Report three lists:
   - **planned and done**;
   - **planned but missing**;
   - **unplanned**: changed symbols or new edges that no change mentions.

Unplanned changes are not automatically wrong. They are what a reviewer should look at first [J].

**Caveats.**

- No study compares PDL proposals with diff proposals in agent workflows. SCoT and self-planning were measured on function-level benchmarks (HumanEval, MBPP), not repository changes.
- PDL can turn into code in disguise. The guidance is [J]:
  - name steps and calls, not expressions;
  - keep each change's PDL short (about 15 lines);
  - split the change if it needs more.
- Conformance is structural: nodes, edges and spans. Whether the code meets `ensures` is the job of the tests.

## 6. Idea 4: the VAPT pipeline

**Pipeline.**

1. `vapt-sbom` produces a CycloneDX SBOM with Trivy, using `--scanners vuln`.
2. `vapt-triage` separates direct from transitive dependencies, using the CycloneDX `dependencies` graph, and records scope.
3. `purl.sh` parses each PURL.
4. `vapt-advisory` queries OSV for affected ranges, `fixed` events and `FIX` references, plus GHSA aliases.
5. `purl-repo.sh` reads registry metadata to find the source repository.
6. `vapt-notes` fetches GitHub releases or, failing that, the CHANGELOG slice between the current and the fixed version, ordered with `sort -V`.
7. `vapt-reach` finds the graph `ext:` nodes with the same PURL: who imports the package and which of its members are called.
8. `vapt-plan` writes the exact fix for each ecosystem: the version, the command, the manifest and lockfile lines, and an override when the dependency is transitive.
9. `vapt-vex` drafts CycloneDX VEX statements.

`dep-guard` runs before any new dependency is added.

**Evidence.**

- **SBOMs disagree.** [E] Balliu et al. (IEEE S&P 2023) ran six SBOM producers on 26 complex Java projects and got materially different SBOMs. An SBOM is an estimate.
- **Count the vulnerabilities that matter.** [E]
  - Ponta, Plate and Sabetta (ICSME 2018) detect vulnerable code through fix commits and check static and dynamic reachability. Their tool, Vulas (now Eclipse Steady), had run more than 250,000 scans of about 500 SAP applications.
  - Pashchenko et al. (ESEM 2018) studied 10,905 library instances and show that naive counts of vulnerable dependencies overstate risk, for example by counting dependencies that are never deployed.
- **Upgrades are neglected, and sometimes they break things.** [E]
  - Kula et al. (EMSE 2018) studied over 4,600 GitHub projects: 81.5% kept outdated dependencies, and 69% of the developers they interviewed were unaware of their vulnerable dependencies.
  - Ochoa et al. (EMSE 2022) found that 83.4% of Maven library upgrades comply with semantic versioning, yet 20.1% of non-major releases still contain breaking changes. Only 7.9% of clients are affected.
  - BUMP (SANER 2024) collects 571 reproducible breaking updates from 153 Java projects.
  - Byam (arXiv 2025) repaired about a quarter of the failing builds with its best LLM setup (27–28%, depending on the version).
- **Release notes are uneven.** [E] Bi et al. (IEEE TSE 2022) studied 32,425 release notes from 1,000 GitHub projects and interviewed and surveyed practitioners. Content and quality vary widely, so a tool cannot assume that notes exist or that they mention breaking changes.
- **Prioritize by exploitation, not only severity.** [P] EPSS (FIRST; Jacobs et al., 2021) estimates the probability that a vulnerability will be exploited in the next 30 days. CISA's KEV catalog lists vulnerabilities that are known to be exploited.
- **Hallucinated packages are an attack surface.** [E]
  - Spracklen et al. (USENIX Security 2025) studied 16 code models in Python and JavaScript, with 576,000 code samples.
  - About one in five recommended packages did not exist (19.7%): 5.2% for commercial models and 21.7% for open-source models.
  - The models produced 205,474 unique hallucinated names, which an attacker can register ("slopsquatting").
  - Ohm et al. (DIMVA 2020) catalogue 174 malicious npm, PyPI and RubyGems packages from real attacks between 2015 and 2019.
- **Standards make the pipeline portable.** [P]
  - PURL is ECMA-427 (1st edition, December 2025).
  - CycloneDX is ECMA-424 (version 1.6 in June 2024; version 1.7 as the 2nd edition in December 2025), and it carries VEX.
  - OSV gives machine-readable affected ranges and fixed versions.
- **AI-written code needs this.** [E] Pearce et al. (IEEE S&P 2022) found that about 40% of 1,689 Copilot-generated programs were vulnerable.

**Caveats.**

- Reachability from a name-based graph is one-sided. "Reachable" (an `import`-tier edge to the vulnerable member) is strong evidence. "Not reachable" is only a hint (§4).
- Trivy needs lockfiles to be accurate. In ecosystems without one (much C and C++, some Swift and Gradle setups), the SBOM is weaker.
- Some ast-grep languages have no package ecosystem of their own (Html, Css, Json, Yaml). Their dependencies arrive through whichever ecosystem ships them. `references/ecosystems.md` maps all 27 languages to their package managers, lockfiles, PURL types and registries.
- Registry and advisory APIs can be unreachable from locked-down networks. The scripts then report "unknown" instead of guessing [J].

**Design response.**

- The triage output has trust levels:
  - direct or transitive;
  - runtime, or dev/test scope;
  - reachable, imported but not called, or not imported.
- VEX `not_affected` is never emitted automatically. `vapt-vex` records `in_triage` (with the reachability evidence) or `resolved`. For a finding whose package no first-party code imports, `plan.md` suggests the `not_affected` command, and a person records it with a justification and a detail [J].
- The fix plan prefers the lowest fixed version on the current major line. It flags major upgrades and links the release-note slice. Because a fix can still break (Ochoa et al.; BUMP), the plan ends with the project's test command.
- "Exact" means an exact version, command and manifest line for each ecosystem:
  - npm, pnpm and yarn (with overrides for transitive dependencies);
  - pip pins;
  - `go get`;
  - `cargo update -p … --precise`;
  - Maven `dependencyManagement` and Gradle constraints;
  - NuGet, Composer, Bundler, Mix, SwiftPM and pub.
- Before the agent adds a package, `dep-guard` checks:
  - that the package exists in its registry;
  - how old it is;
  - whether its name is one edit away from a popular package.
- EPSS and KEV are optional enrichments, because they need network access to FIRST and CISA.

## 7. Extras

### 7.1 Edit-time hook: adopt [E] [P]

- **Evidence:** SWE-agent's lint gate (§2) and Blyth et al. (SCAM 2025) show that immediate static-analysis feedback improves agent edits.
- **How Claude Code handles it:** in a PostToolUse hook, exit code 2 sends the hook's stderr back to Claude after the tool has run. The edit is not undone.
- **AAstack's hook:**
  - It is scoped to the edited file and stays fast.
  - It reports only `error` findings.
  - It is silent in projects without `sgconfig.yml`.

### 7.2 Mutation-guided tests: recommend [E]

- **Meta's ACH** (FSE 2025 industry track) applied mutation-guided LLM test generation to 10,795 Android Kotlin classes on 7 platforms, producing 571 privacy-hardening tests.
  - In test-athons, engineers accepted 73% of the tests and judged 36% to be privacy-relevant.
  - 277 of the 571 tests would have been discarded under a line-coverage criterion alone.
  - Mutation score is therefore a better signal of test adequacy than coverage.
- **Google** shows surviving mutants to developers during code review (Petrović and Ivanković, ICSE-SEIP 2018; *from memory*).
- **Recommendation:** run a mutation tool on changed files and attach the surviving mutants to the proposal's tests [J]. Common tools are [P]:
  - Stryker (JavaScript, TypeScript, C#)
  - PIT (Java)
  - mutmut (Python)
  - cargo-mutants (Rust)
  - Infection (PHP)
  - mutant (Ruby)

### 7.3 Architecture decision records: adopt [P] [E]

- **Format:** Nygard (2011) proposed short decision records: context, decision and consequences.
- **Why:** Jansen and Bosch (WICSA 2005; *from memory*) frame architecture as a set of design decisions, and decisions that are not recorded get lost.
- **In AAstack:** ADRs live in `docs/adr/NNNN-title.md`. A proposal that changes `layers.json`, `techstack.md` or a public contract should cite an ADR [J].

### 7.4 dep-guard: adopt [E]

The evidence is in §6 (Spracklen et al.; Ohm et al.). Checking that a package exists, how old it is and how close its name is to a popular one is cheap, and it blocks the slopsquatting path.

### 7.5 Codemods with ast-grep `fix`: adopt [E]

- **Evidence:** Coccinelle and Google's migrations (§2) show that structural rewriting scales.
- **Caution:** KNighter's roughly 35% false-positive rate is a reminder that LLM-written patterns must be tested before they rewrite code.
- **In AAstack:**
  - Every `fix:` rule ships with rule tests.
  - It runs first on a branch.
  - The resulting change still goes through `sg-check` and the tests.

### 7.6 Metrics: adopt, carefully [E]

- **Why measure:** METR's study (§8) shows that perceived speed-ups can be the opposite of measured ones.
- **Why several metrics:** SPACE (Forsgren et al., ACM Queue 2021; *from memory*) argues that developer productivity has several dimensions, and no single metric captures it.
- **What to track:** the signals the stack already produces [J]:
  - new rule findings per change, and the size of the baseline over time;
  - `docs-check` errors, and requirements that have no test;
  - cycles and layer violations;
  - unplanned changes per proposal;
  - reachable vulnerabilities, and the time it takes to fix them.
- **How to judge:** compare before and after adopting a practice, instead of relying on how it feels.

## 8. What the research argues against

1. **Long, always-loaded or generated context files** (Gloaguen et al., 2026).
   - AAstack never generates a CLAUDE.md or AGENTS.md.
   - If a project has one, keep it to build and test commands and hard constraints.
2. **Trusting AI code because it looks right.**
   - About 40% of Copilot programs were vulnerable (Pearce et al., 2022).
   - Perry et al. (ACM CCS 2023; *from memory*) found that participants with an AI assistant wrote less secure code and were more likely to believe it was secure.
   - AAstack's gates are the hook, `sg-check`, the tests and `aa-vapt`.
3. **Believing the speed-up.**
   - In METR's 2025 randomized study, 16 experienced open-source developers worked on 246 tasks in their own repositories.
   - Using AI tools made them 19% slower, yet afterwards they believed AI had made them about 20% faster.
   - Measure instead (§7.6).
4. **Docs that nobody verifies** (Macke and Doyle, 2024). Keep fewer docs, and lint them (§3.2).
5. **Treating an SBOM or a static reachability result as ground truth** (Balliu et al., 2023; the soundiness argument in §4). AAstack uses triage levels and never emits `not_affected` automatically.
6. **Code inside design proposals** (§5).

## 9. Prior art: gstack, and "P stack by Laurent"

**gstack** (Garry Tan) [P] is a set of Claude Code skills, invoked as slash commands, that turn Claude Code into a virtual engineering team. Its roles include:

- founder/CEO plan review and engineering review;
- design;
- code review;
- QA;
- shipping;
- security.

It installs into `~/.claude/skills`. AAstack borrows the packaging: a Claude Code plugin made of skills. Its focus is different, though. For the reasons in §2 and §8, its checks rely on deterministic tools (ast-grep, jq, git, Trivy, OSV), with prompts on top.

**"P stack by Laurent"** could not be identified. Our searches found only gstack and its forks. With a link, we can add a comparison.

## 10. Limits of this review

- Facts were checked with web searches against abstracts, publisher listings and repository pages, not against full texts.
- Several papers report different numbers in different versions. Both numbers are given above for AutoCodeRover, Agentless, TiCoder, KNighter, Multi-SWE-bench, CodePlan and Byam.
- Most benchmarks are in Python. Field evidence about coding agents is thin and moving fast, and most of the 2024–2026 work cited here is preprints or very recent.
- No study evaluates the exact AAstack workflow: rules, then intent docs, then a graph, then PDL proposals. Each piece rests on its own evidence, and the combination is our judgement [J].

## 11. References

`[v]` means checked during this review against an abstract, publisher listing or repository page. `[m]` means cited from memory, with details unverified. `[p]` means a practitioner source.

### Agents and code structure

1. [v] J. Yang, C. E. Jimenez, A. Wettig, K. Lieret, S. Yao, K. Narasimhan, O. Press. "SWE-agent: Agent-Computer Interfaces Enable Automated Software Engineering." NeurIPS 2024. arXiv:2405.15793.
2. [v] Y. Zhang, H. Ruan, Z. Fan, A. Roychoudhury. "AutoCodeRover: Autonomous Program Improvement." ISSTA 2024. arXiv:2404.05427.
3. [v] C. S. Xia, Y. Deng, S. Dunn, L. Zhang. "Demystifying LLM-based Software Engineering Agents" (preprint title: "Agentless: …"). FSE 2025. arXiv:2407.01489.
4. [m] C. E. Jimenez et al. "SWE-bench: Can Language Models Resolve Real-World GitHub Issues?" ICLR 2024. arXiv:2310.06770.
5. [v] D. Zan et al. "Multi-SWE-bench: A Multilingual Benchmark for Issue Resolving." NeurIPS 2025 Datasets and Benchmarks. arXiv:2504.02605.
6. [v] Z. Chen et al. "LocAgent: Graph-Guided LLM Agents for Code Localization." ACL 2025 (Long), pp. 8697–8727. doi:10.18653/v1/2025.acl-long.426. arXiv:2503.09089.
7. [v] S. Ouyang et al. "RepoGraph: Enhancing AI Software Engineering with Repository-level Code Graph." ICLR 2025. arXiv:2410.14684.
8. [v] X. Liu et al. "CodexGraph: Bridging Large Language Models and Code Repositories via Code Graph Databases." NAACL 2025 (Long), pp. 142–160. doi:10.18653/v1/2025.naacl-long.7. arXiv:2408.03910.
9. [v] Y. Zhang et al. "cAST: Enhancing Code Retrieval-Augmented Generation with Structural Chunking via Abstract Syntax Tree." Findings of EMNLP 2025. arXiv:2506.15655.
10. [v] M. Vogel et al. "Codebase-Memory: Tree-Sitter-Based Knowledge Graphs for LLM Code Exploration via MCP." arXiv:2603.27277, 2026.
11. [v] C. Yang et al. "KNighter: Transforming Static Analysis with LLM-Synthesized Checkers." SOSP 2025. arXiv:2503.09002.

### Static analysis, architecture and codemods

12. [v] S. Blyth, S. A. Licorish, C. Treude, M. Wagner. "Static Analysis as a Feedback Loop: Enhancing LLM-Generated Code Beyond Correctness." SCAM 2025, pp. 100–109. doi:10.1109/SCAM67354.2025.00017. arXiv:2508.14419.
13. [m] B. Johnson, Y. Song, E. Murphy-Hill, R. Bowdidge. "Why Don't Software Developers Use Static Analysis Tools to Find Bugs?" ICSE 2013.
14. [v] C. Sadowski, J. van Gogh, C. Jaspan, E. Söderberg, C. Winter. "Tricorder: Building a Program Analysis Ecosystem." ICSE 2015.
15. [v] C. Sadowski, E. Aftandilian, A. Eagle, L. Miller-Cushon, C. Jaspan. "Lessons from Building Static Analysis Tools at Google." Communications of the ACM 61(4), 2018.
16. [m] G. C. Murphy, D. Notkin, K. Sullivan. "Software Reflexion Models: Bridging the Gap between Source and High-Level Models." SIGSOFT FSE 1995.
17. [m] Y. Padioleau, J. Lawall, R. R. Hansen, G. Muller. "Documenting and Automating Collateral Evolutions in Linux Device Drivers." EuroSys 2008.
18. [v] C. Ziftci et al. "Migrating Code At Scale With LLMs At Google." FSE 2025 (Industry). arXiv:2504.09691.
19. [v] S. Nikolov et al. "How is Google using AI for internal code migrations?" arXiv:2501.06972, 2025.
20. [p] ast-grep documentation: rules, rule tests (`ast-grep test`) and rewriting (`fix`). https://ast-grep.github.io
21. [p] ArchUnit. https://www.archunit.org

### Call graphs and name resolution

22. [v] A. Feldthaus, M. Schäfer, M. Sridharan, J. Dolby, F. Tip. "Efficient Construction of Approximate Call Graphs for JavaScript IDE Services." ICSE 2013.
23. [v] V. Salis, T. Sotiropoulos, P. Louridas, D. Spinellis, D. Mitropoulos. "PyCG: Practical Call Graph Generation in Python." ICSE 2021. arXiv:2103.00587.
24. [m] L. Sui, J. Dietrich, A. Tahir, G. Fourtounis. "On the Recall of Static Call Graph Construction in Practice." ICSE 2020.
25. [m] B. Livshits et al. "In Defense of Soundiness: A Manifesto." Communications of the ACM 58(2), 2015.
26. [v] D. A. Creager, H. van Antwerpen. "Stack Graphs: Name Resolution at Scale." EVCS 2023, OASIcs vol. 109, 8:1–8:12. doi:10.4230/OASIcs.EVCS.2023.8. arXiv:2211.01224.
27. [p] SCIP Code Intelligence Protocol, https://github.com/sourcegraph/scip. Language Server Protocol, https://microsoft.github.io/language-server-protocol/

### Documentation, requirements and use cases

28. [v] W. Macke, M. Doyle. "Testing the Effect of Code Documentation on Large Language Model Code Understanding." Findings of NAACL 2024, pp. 1044–1050. arXiv:2404.03114.
29. [v] Z. Wang et al. "How Does Naming Affect LLMs on Code Analysis Tasks?" arXiv:2307.12488, 2023.
30. [v] E. Aghajani et al. "Software Documentation Issues Unveiled." ICSE 2019, pp. 1199–1210. doi:10.1109/ICSE.2019.00122.
31. [m] T. C. Lethbridge, J. Singer, A. Forward. "How Software Engineers Use Documentation: The State of the Practice." IEEE Software 20(6), 2003.
32. [v] P. Mäder, A. Egyed. "Do Developers Benefit from Requirements Traceability when Evolving and Maintaining a Software System?" Empirical Software Engineering 20(2):413–441, 2015.
33. [v] T. Gloaguen, N. Mündler, M. Müller, V. Raychev, M. Vechev. "Evaluating AGENTS.md: Are Repository-Level Context Files Helpful for Coding Agents?" arXiv:2602.11988, 2026 (ICLR 2026 workshop).
34. [v] A. Mavin, P. Wilkinson, A. Harwood, M. Novak. "Easy Approach to Requirements Syntax (EARS)." IEEE RE 2009.
35. [p] Kiro documentation, Specs: `requirements.md` in EARS, `design.md`, `tasks.md`. https://kiro.dev/docs/specs/
36. [v] C. Wang, F. Pastore, A. Goknil, L. C. Briand. "Automatic Generation of Acceptance Test Cases from Use Case Specifications: An NLP-Based Approach." IEEE TSE 48(2):585–616, 2022. arXiv:1907.08490.
37. [p] A. Cockburn. *Writing Effective Use Cases.* Addison-Wesley, 2001.
38. [p] S. Brown. The C4 model for visualising software architecture. https://c4model.com
39. [p] Mermaid flowchart syntax. https://mermaid.js.org

### Planning, pseudocode, contracts and tests

40. [v] S. H. Caine, E. K. Gordon. "PDL: A Tool for Software Design." AFIPS National Computer Conference 1975, vol. 44, pp. 271–276.
41. [m] I. Nassi, B. Shneiderman. "Flowchart Techniques for Structured Programming." SIGPLAN Notices 8(8), 1973.
42. [m] B. Meyer. "Applying 'Design by Contract'." IEEE Computer 25(10), 1992.
43. [v] J. Li, G. Li, Y. Li, Z. Jin. "Structured Chain-of-Thought Prompting for Code Generation." ACM TOSEM 34(2), Article 37, 2025. doi:10.1145/3690635. arXiv:2305.06599.
44. [v] X. Jiang, Y. Dong, et al. "Self-planning Code Generation with Large Language Models." ACM TOSEM 33(7), Article 182, 2024. doi:10.1145/3672456. arXiv:2303.06689.
45. [v] R. Bairi et al. "CodePlan: Repository-level Coding using LLMs and Planning." Proceedings of the ACM on Software Engineering 1(FSE), pp. 675–698, 2024. arXiv:2309.12499.
46. [v] S. Fakhoury, A. Naik, G. Sakkas, S. Chakraborty, S. K. Lahiri. "LLM-Based Test-Driven Interactive Code Generation: User Study and Empirical Evaluation." IEEE TSE, 2024. doi:10.1109/TSE.2024.3428972. arXiv:2404.10100.
47. [m] A. Bacchelli, C. Bird. "Expectations, Outcomes, and Challenges of Modern Code Review." ICSE 2013.
48. [v] C. Foster et al. "Mutation-Guided LLM-based Test Generation at Meta." FSE 2025 (Industry). arXiv:2501.12862.
49. [m] G. Petrović, M. Ivanković. "State of Mutation Testing at Google." ICSE-SEIP 2018.

### Supply chain and vulnerabilities

50. [v] M. Balliu et al. "Challenges of Producing Software Bill of Materials for Java." IEEE Security & Privacy 21(6):12–23, 2023. doi:10.1109/MSEC.2023.3302956. arXiv:2303.11102.
51. [v] S. E. Ponta, H. Plate, A. Sabetta. "Beyond Metadata: Code-centric and Usage-based Analysis of Known Vulnerabilities in Open-source Software." ICSME 2018, pp. 449–460. doi:10.1109/ICSME.2018.00054. arXiv:1806.05893.
52. [v] I. Pashchenko, H. Plate, S. E. Ponta, A. Sabetta, F. Massacci. "Vulnerable Open Source Dependencies: Counting Those That Matter." ESEM 2018.
53. [v] R. G. Kula, D. M. German, A. Ouni, T. Ishio, K. Inoue. "Do Developers Update Their Library Dependencies? An Empirical Study on the Impact of Security Advisories on Library Migration." Empirical Software Engineering 23(1):384–417, 2018. arXiv:1709.04621.
54. [v] L. Ochoa, T. Degueule, J.-R. Falleri, J. Vinju. "Breaking Bad? Semantic Versioning and Impact of Breaking Changes in Maven Central." Empirical Software Engineering, 2022 (journal-first at ICSE 2023). arXiv:2110.07889.
55. [v] F. Reyes, Y. Gamage, G. Skoglund, B. Baudry, M. Monperrus. "BUMP: A Benchmark of Reproducible Breaking Dependency Updates." SANER 2024. doi:10.1109/SANER60148.2024.00024. arXiv:2401.09906.
56. [v] F. Reyes et al. "Byam: Fixing Breaking Dependency Updates with Large Language Models." arXiv:2505.07522, 2025.
57. [v] T. Bi, X. Xia, D. Lo, J. Grundy, T. Zimmermann. "An Empirical Study of Release Note Production and Usage in Practice." IEEE TSE 48(6):1834–1852, 2022. doi:10.1109/TSE.2020.3038881.
58. [v] J. Spracklen et al. "We Have a Package for You! A Comprehensive Analysis of Package Hallucinations by Code Generating LLMs." USENIX Security 2025. arXiv:2406.10279.
59. [v] M. Ohm, H. Plate, A. Sykosch, M. Meier. "Backstabber's Knife Collection: A Review of Open Source Software Supply Chain Attacks." DIMVA 2020, pp. 23–43. doi:10.1007/978-3-030-52683-2_2. arXiv:2005.09535.
60. [v] H. Pearce, B. Ahmad, B. Tan, B. Dolan-Gavitt, R. Karri. "Asleep at the Keyboard? Assessing the Security of GitHub Copilot's Code Contributions." IEEE S&P 2022. arXiv:2108.09293.
61. [m] N. Perry, M. Srivastava, D. Kumar, D. Boneh. "Do Users Write More Insecure Code with AI Assistants?" ACM CCS 2023. arXiv:2211.03622.
62. [m] J. Jacobs, S. Romanosky, B. Edwards, M. Roytman, I. Adjerid. "Exploit Prediction Scoring System (EPSS)." Digital Threats: Research and Practice 2(3), 2021. Current model: https://www.first.org/epss/
63. [p] CISA Known Exploited Vulnerabilities Catalog. https://www.cisa.gov/known-exploited-vulnerabilities-catalog
64. [p] Ecma International. ECMA-424 (CycloneDX; 2nd edition = CycloneDX 1.7, December 2025) and ECMA-427 (Package-URL, 1st edition, December 2025).
65. [p] OSV schema and API. https://ossf.github.io/osv-schema/ and https://google.github.io/osv.dev/api/
66. [p] Trivy documentation. https://trivy.dev

### Productivity, process and prior art

67. [v] J. Becker, N. Rush, E. Barnes, D. Rein. "Measuring the Impact of Early-2025 AI on Experienced Open-Source Developer Productivity." arXiv:2507.09089, 2025 (METR).
68. [m] N. Forsgren, M.-A. Storey, C. Maddila, T. Zimmermann, B. Houck, J. Butler. "The SPACE of Developer Productivity." ACM Queue 19(1), 2021.
69. [m] A. Jansen, J. Bosch. "Software Architecture as a Set of Architectural Design Decisions." WICSA 2005.
70. [p] M. Nygard. "Documenting Architecture Decisions." 2011. https://cognitect.com/blog/2011/11/15/documenting-architecture-decisions
71. [p] Claude Code hooks reference (PostToolUse, exit code 2). https://code.claude.com/docs/en/hooks
72. [p] gstack. https://github.com/garrytan/gstack
73. [p] CodeAtlas: proposal format and ADR 0026. https://github.com/ArjunwadkarAjay/CodeAtlas
