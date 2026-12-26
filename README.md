# AAstack

Coding-based AI methodologies for modern software development (Software X.0).

AAstack is a set of six skills for coding agents (Claude Code first; the scripts work from any shell).
Each skill gives the agent a tool it can run and check, not only advice. Every design choice was checked
against published research; the verdicts and sources are in [RESEARCH.md](RESEARCH.md).

| Skill | What it gives the agent | Commands |
|---|---|---|
| [aa-structure](skills/aa-structure/SKILL.md) | Structural search, and coding standards written in plain words turned into tested ast-grep rules: repo-wide lint and architecture unit tests, an edit hook, a baseline for old findings, CI output. 82 rules in 7 packs. | `aastack sg …` |
| [aa-docs](skills/aa-docs/SKILL.md) | Two levels of docs. Level 1: doc comments on exported symbols, in all 27 languages. Level 2: `docs/` with `terms.md` (domains and terms), C4 levels 1 and 2, tech stack, architecture, EARS requirements and Cockburn use cases per domain, with code citations, and a requirement-to-test matrix. All of it is checked for drift. | `aastack docs …` |
| [aa-graph](skills/aa-graph/SKILL.md) | A code graph built with ast-grep, bash and jq: packages, directories, files, classes, methods, functions, variables, constants, imports, calls, inheritance, and external packages as PURLs. Also queries ("who calls X", "what breaks if X changes"), architecture checks (cycles, layers, coupling), graph diffs, and a static HTML viewer with no dependencies. | `aastack graph …` |
| [aa-explain](skills/aa-explain/SKILL.md) | Answers "how does this work?" and "what did my change touch?" from a slice of the code graph: only the relevant nodes and edges, drawn as Mermaid, with `file:line` pointers. Also file outlines (imports, symbols, exact lines, signatures) so an agent reads only the lines it needs. | `aastack graph query view\|outline\|overview\|changes` |
| [aa-propose](skills/aa-propose/SKILL.md) | Change proposals written as design rather than code diffs: intent, plan, signatures, contracts and PDL pseudocode, against graph ids. They are validated, reviewed in the viewer, checked for impact, and checked for conformance after the change is implemented. CodeAtlas proposals can be imported. | `aastack propose …` |
| [aa-vapt](skills/aa-vapt/SKILL.md) | Vulnerable dependencies: a Trivy CycloneDX SBOM, PURLs, OSV advisories, upstream release notes between versions, reachability in your own code, and an exact fix plan (target version, manifest and lockfile lines, commands, tests). Also VEX records and a guard against made-up or typosquatted packages. | `aastack vapt …` |

Graph extraction covers 23 languages, each with a fixture project the tests check:
TypeScript/TSX/JavaScript, Python, Go, Java, Kotlin, Scala, C#, Rust, PHP, Ruby, Swift, Dart, C, C++,
Lua, Bash, Elixir, Haskell, Solidity, HTML, CSS, HCL and Nix
([coverage and known gaps](skills/aa-graph/references/languages.md)).

## Install

Clone it first. Development happens on `dev`; once it is merged, `main` works too:

```bash
git clone -b dev https://github.com/ArjunwadkarAjay/AAstack.git ~/.aastack
```

As a Claude Code plugin (the skills and the edit hook), from the clone:

```
/plugin marketplace add ~/.aastack
/plugin install aastack@aastack
```

Once AAstack is on `main`, `/plugin marketplace add ArjunwadkarAjay/AAstack` works without a clone.

As a command-line tool (it can also link the skills for Claude Code):

```bash
~/.aastack/install.sh --skills user --deps
```

`--skills user` links the skills into `~/.claude/skills` (`project` uses `./.claude/skills`), `--deps`
installs ast-grep (and Trivy for aa-vapt), and `--uninstall` removes everything. `aastack doctor`
checks the tools.

Requirements: bash 3.2 or later (macOS works), git, jq, awk and ast-grep. Optional: Trivy for aa-vapt,
python3 or another static server for `graph serve`, and node with Playwright for the viewer tests.

## Use

```bash
cd your-repo
aastack init          # rules (hygiene pack), docs/ scaffold, first graph; adds .aastack/out/ to .gitignore
aastack ci            # every check that applies: rules, docs drift, graph checks, proposals
```

A typical change with an agent:

1. **Find the code.** `aastack graph query callers Cart.subtotal`, `aastack sg search 'fetch($URL)'`.
2. **Propose.** `aastack propose new "Coupon codes"`, fill in the intent, plan and LLD, then
   `aastack propose validate` and `aastack propose impact`. Review it in the viewer
   (`aastack graph serve`) and accept or reject each change.
3. **Implement.** The edit hook checks each edited file against the rules and reports only errors.
4. **Verify.** `aastack propose check` (did the code do what was planned, and nothing else?),
   `aastack docs check`, `aastack graph check`, `aastack sg check --changed`.
5. **Dependencies.** `aastack vapt sbom`, `scan`, `triage`, `plan`; `aastack vapt guard` before adding
   a package.

Run `aastack <group>` to list a group's commands, and `<command> --help` for its options.

### The hook without the plugin

Add this to `.claude/settings.json` in a repository (with AAstack cloned to `~/.aastack`):

```json
{
  "hooks": {
    "PostToolUse": [
      { "matcher": "Edit|Write|MultiEdit",
        "hooks": [{ "type": "command", "command": "bash ~/.aastack/skills/aa-structure/scripts/sg-hook.sh", "timeout": 30 }] }
    ]
  }
}
```

The hook does nothing in a repository that has no `sgconfig.yml`, and does nothing when ast-grep is
not installed.

## Evaluation

[EVALUATION.md](EVALUATION.md) is the plan for measuring whether AAstack helps:
- A/B runs on SWE-bench-Live, SWE-rebench and Multi-SWE-bench, with paired statistics and a placebo
  arm.
- One check per skill: localization with the graph, graph precision against SCIP, rule synthesis,
  documentation drift, VAPT fix plans, and proposal conformance.
- Cost estimates and free-credit programs for open-source projects.

The harness is in [`eval/`](eval/README.md). Its offline tests run without a model or docker.

## Repository layout

```
bin/aastack              command dispatcher (aastack <group> <verb>)
lib/common.sh            shared bash helpers
skills/aa-*/             SKILL.md, scripts/, lib/, references/, tests/ for each skill
hooks/hooks.json         PostToolUse edit hook (plugin)
.claude-plugin/          plugin and marketplace manifests
eval/                    evaluation harness
tests/run.sh             lints and every skill's tests (--lint-only for the quick checks)
RESEARCH.md              research validation of each idea, with references
EVALUATION.md            benchmarks, statistics, costs and credits
```

## Development

Run `tests/run.sh` before committing. Contributor notes, including the bash 3.2 rules, are in
[CLAUDE.md](CLAUDE.md). License: Apache-2.0.
