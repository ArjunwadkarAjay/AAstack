#!/usr/bin/env bash
# run.sh — offline tests of the evaluation harness: no network, no docker, no LLM calls.
#
# Usage: eval/tests/run.sh [-v]
#   -v   show the output of failing commands in full
#
# Covers: syntax and --help of every script; score-images.sh and make-pilot-set.sh with a stub docker; the statistics (Wilson, exact McNemar, seeded bootstrap);
# compare.sh on a synthetic paired run; collect-predictions.sh and evaluate.sh --import-report on fake
# results; prepare-task.sh against a local bare repository (history isolation, setup files kept out of
# git status); run-agent.sh --dry-run with a stub claude (baseline has no --plugin-dir, aastack has);
# fetch-dataset.sh argument handling; the aspect scripts on fixtures (localization gold and ranking,
# SCIP scoring, rule synthesis scoring with reference and candidate rules, docs mutation test with
# the real checker when present, VAPT scoring of findings files, proposal conformance with a stub).
# A real `claude` is never run: a stub that refuses prompts is first on PATH.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
EV=$(cd -P "$HERE/.." && pwd)
AH=$(cd "$EV/.." && pwd)
verbose=false
case "${1:-}" in -v) verbose=true ;; -h|--help) awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"; exit 0 ;; esac
command -v jq >/dev/null 2>&1 || { echo "jq is required" >&2; exit 2; }

T=$(mktemp -d "${TMPDIR:-/tmp}/aastack-eval-tests.XXXXXX")
cleanup() { rm -rf "$T"; }
trap cleanup EXIT
export EVAL_WORK="$T/work" EVAL_RUNS="$T/runs" EVAL_DATA="$T/data"
unset EVAL_REPO_URL_TEMPLATE EVAL_PROPOSE_CHECK_CMD
GIT_ID=(-c user.email=eval-tests@example.invalid -c user.name=aastack-eval-tests -c commit.gpgsign=false)

pass=0; fail=0; skip=0
ok() { pass=$((pass + 1)); printf 'ok    %s\n' "$1"; }
bad() {
  fail=$((fail + 1)); printf 'FAIL  %s\n' "$1"
  if [[ -n "${2:-}" ]]; then if $verbose; then printf '%s\n' "$2" | sed 's/^/      /'; else printf '%s\n' "$2" | tail -n 8 | sed 's/^/      /'; fi; fi
}
skipped() { skip=$((skip + 1)); printf 'skip  %s (%s)\n' "$1" "$2"; }
eq() { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1" "got:  $2
want: $3"; fi; }
# run NAME CMD... : passes when CMD exits 0; its output is kept in $T/last.out
run() { local n="$1"; shift; if "$@" > "$T/last.out" 2>&1; then ok "$n"; else bad "$n" "$(cat "$T/last.out")"; fi; }
# fails NAME CMD... : passes when CMD exits non-zero
fails() { local n="$1"; shift; if "$@" > "$T/last.out" 2>&1; then bad "$n" "expected a failure; output: $(cat "$T/last.out")"; else ok "$n"; fi; }
near() { # NAME GOT WANT TOLERANCE
  if awk -v g="$2" -v w="$3" -v t="$4" 'BEGIN { d = g - w; if (d < 0) d = -d; exit !(g != "" && d <= t) }'; then ok "$1"; else bad "$1" "got $2, want $3 ± $4"; fi
}

# A stub claude: answers --help/--version like Claude Code 2.1, refuses anything else.
mkdir -p "$T/stubbin"
cat > "$T/stubbin/claude" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  --version) echo "2.1.0 (stub)"; exit 0 ;;
  --help|-h) printf '%s\n' "Usage: claude [options] [prompt]" "  -p, --print" "  --output-format <format>" "  --verbose" \
               "  --no-session-persistence" "  --include-hook-events" "  --setting-sources <sources>" "  --strict-mcp-config" \
               "  --max-budget-usd <amount>" "  --permission-mode <mode>" "  --permission-prompts <mode>" "  --plugin-dir <path>" \
               "  --allowedTools <tools...>" "  --tools <tools...>" "  --model <model>" "  --effort <level>"; exit 0 ;;
esac
echo "stub claude: refusing to run a prompt in the offline tests" >&2
exit 99
EOF
chmod +x "$T/stubbin/claude"
export PATH="$T/stubbin:$PATH"

echo "== scripts"
for f in "$EV"/bin/*.sh "$EV"/aspects/*.sh "$EV"/tests/*.sh "$EV"/lib/*.sh; do
  rel=${f#"$EV"/}
  if bash -n "$f" 2> "$T/syn.err"; then ok "syntax $rel"; else bad "syntax $rel" "$(cat "$T/syn.err")"; fi
  case "$rel" in lib/*) continue ;; esac
  [[ -x "$f" ]] && ok "executable $rel" || bad "executable $rel" "chmod +x $f"
  if bash "$f" --help > "$T/help.out" 2>&1 && grep -q 'Usage' "$T/help.out"; then ok "help $rel"; else bad "help $rel" "$(cat "$T/help.out")"; fi
done
for f in "$EV"/lib/*.awk "$EV"/aspects/lib/*.awk; do
  pre=(); [[ "$f" == */compare.awk ]] && pre=(-f "$EV/lib/stats.awk")
  if awk ${pre[@]+"${pre[@]}"} -f "$f" /dev/null > /dev/null 2> "$T/syn.err" < /dev/null; then ok "awk parses ${f#"$EV"/}"; else bad "awk parses ${f#"$EV"/}" "$(cat "$T/syn.err")"; fi
done
for f in "$EV"/lib/*.jq "$EV"/aspects/lib/*.jq; do
  # compile only: run on null with every $named argument the program uses bound to null/""
  args=()
  for v in $(grep -o '\$[a-z][a-z_]*' "$f" | sort -u | tr -d '$'); do
    case "$v" in __loc__) ;; *) args+=(--argjson "$v" null) ;; esac
  done
  if jq -n ${args[@]+"${args[@]}"} -f "$f" > /dev/null 2> "$T/jq.err" || ! grep -q -i 'compile\|syntax' "$T/jq.err"; then ok "jq compiles ${f#"$EV"/}"
  else bad "jq compiles ${f#"$EV"/}" "$(cat "$T/jq.err")"; fi
done

echo "== statistics"
cat > "$T/stats-test.awk" <<'EOF'
BEGIN {
  printf "%.4f %.4f\n", wilson_lo(15, 30), wilson_hi(15, 30)
  printf "%.6f %.6f %.6f %.6f\n", mcnemar_p(10, 2), mcnemar_p(2, 10), mcnemar_p(0, 0), mcnemar_p(5, 5)
  n = 0; for (i = 1; i <= 40; i++) X[++n] = i % 7
  rng_seed(42); boot_ci(X, n, 500); a = BOOT_LO " " BOOT_HI
  rng_seed(42); boot_ci(X, n, 500); b = BOOT_LO " " BOOT_HI
  print (a == b ? "same" : "different"), a
}
EOF
out=$(awk -f "$EV/lib/stats.awk" -f "$T/stats-test.awk" 2>&1 || true)
eq "wilson 15/30 = [0.3315, 0.6685]" "$(printf '%s\n' "$out" | sed -n 1p)" "0.3315 0.6685"
eq "mcnemar exact p (b=10 c=2, symmetric, 0/0, 5/5)" "$(printf '%s\n' "$out" | sed -n 2p)" "0.038574 0.038574 1.000000 1.000000"
eq "bootstrap is reproducible with a seed" "$(printf '%s\n' "$out" | sed -n 3p | cut -d' ' -f1)" "same"

echo "== compare.sh on a synthetic paired run"
R="$EVAL_RUNS/synth"; mkdir -p "$R/baseline/s1" "$R/aastack/s1"
: > "$T/results.jsonl"
for i in $(seq 1 30); do
  id="owner__proj-$i"; [[ $i -gt 15 ]] && id="other__lib-$i"
  if [[ $i -le 8 ]]; then ra=true; rb=true; elif [[ $i -le 18 ]]; then ra=true; rb=false; elif [[ $i -le 20 ]]; then ra=false; rb=true; else ra=false; rb=false; fi
  for c in baseline aastack; do
    if [[ $c == baseline ]]; then r=$ra; cost=0.5; turns=20; else r=$rb; cost=0.4; turns=15; fi
    jq -n -c --arg id "$id" --arg c "$c" --argjson r "$r" --argjson cost "$cost" --argjson turns "$turns" --argjson i "$i" \
      '{format: "aastack.eval-result/v1", instance_id: $id, repo: ($id | sub("-[0-9]+$"; "") | sub("__"; "/")), condition: $c, seed: 1,
        agent: "claude", model: "test-model", wall_seconds: (100 + $i), model_patch: (if $r then "diff --git a/x b/x\n" else "" end),
        metrics: {cost_usd: ($cost + $i / 1000), num_turns: $turns, tool_calls_total: ($turns * 2),
                  usage: {input_tokens: 1000, output_tokens: (500 + $i), cache_read_input_tokens: 9000, cache_creation_input_tokens: 100}}}' \
      > "$R/$c/s1/$id.json"
    jq -n -c --arg id "$id" --arg c "$c" --argjson r "$r" '{instance_id: $id, repo: ($id | sub("-[0-9]+$"; "") | sub("__"; "/")), condition: $c, seed: 1,
      status: (if $r then "resolved" else "unresolved" end), resolved: $r}' >> "$T/results.jsonl"
  done
done
jq -s . "$T/results.jsonl" > "$R/results.json"
run "compare.sh runs" bash "$EV/bin/compare.sh" synth --boot 300
if [[ -f "$R/report.json" ]]; then
  near "McNemar p from report.json" "$(jq -r .mcnemar_p "$R/report.json")" 0.038574 0.000001
  eq "pair counts (both, only A, only B, neither)" "$(jq -r '[.pairs, .both, .only_a, .only_b, .neither] | map(tostring) | join(" ")' "$R/report.json")" "30 8 10 2 10"
  eq "resolve counts per condition" "$(jq -r '[.rate.baseline.resolved, .rate.aastack.resolved] | map(tostring) | join(" ")' "$R/report.json")" "18 10"
  near "paired cost delta (aastack - baseline)" "$(jq -r '.paired_delta.cost_usd.mean // empty' "$R/report.json")" -0.1 0.000001
  if grep -q '^| owner/proj ' "$R/report.md" && grep -q '^| other/lib ' "$R/report.md"; then ok "per-repository rows"; else bad "per-repository rows" "$(cat "$R/report.md")"; fi
  if grep -E -q '^\|[[:space:]]*\|' "$R/report.md"; then bad "no blank table rows" "$(grep -n -E '^\|[[:space:]]*\|' "$R/report.md" | head -3)"; else ok "no blank table rows"; fi
  cp "$R/report.md" "$T/report1.md"; bash "$EV/bin/compare.sh" synth --boot 300 > /dev/null 2>&1
  if cmp -s "$T/report1.md" "$R/report.md"; then ok "compare.sh is deterministic"; else bad "compare.sh is deterministic" "$(diff "$T/report1.md" "$R/report.md" | head -10)"; fi
else
  bad "report.json written" "missing $R/report.json"
fi

echo "== collect-predictions.sh and evaluate.sh --import-report"
F="$EVAL_RUNS/fake"; mkdir -p "$F/baseline/s1" "$F/logs/baseline"
mk_result() { jq -n -c --arg id "$1" --arg p "$2" '{format: "aastack.eval-result/v1", instance_id: $id, condition: "baseline", seed: 1,
  agent: "claude", model: "claude-x y", model_patch: $p}' > "$F/baseline/s1/$1.json"; }
src_diff=$'diff --git a/pkg/a.py b/pkg/a.py\n--- a/pkg/a.py\n+++ b/pkg/a.py\n@@ -1 +1 @@\n-x = 1\n+x = 2\n'
test_diff=$'diff --git a/tests/test_a.py b/tests/test_a.py\n--- a/tests/test_a.py\n+++ b/tests/test_a.py\n@@ -1 +1 @@\n-assert 1\n+assert 2\n'
mk_result "b__b-2" "$src_diff$test_diff"; mk_result "a__a-1" "$src_diff"; mk_result "c__c-3" ""
echo '{"not": "a result"}' > "$F/baseline/s1/c__c-3.stream.json"
run "collect-predictions.sh runs" bash "$EV/bin/collect-predictions.sh" fake
P="$F/predictions/baseline__s1.jsonl"
eq "predictions sorted, empty patch kept" "$(jq -r .instance_id "$P" 2>/dev/null | tr '\n' ' ')" "a__a-1 b__b-2 c__c-3 "
eq "model_name_or_path" "$(jq -r .model_name_or_path "$P" 2>/dev/null | head -n 1)" "aastack-eval__claude__claude-x-y__baseline__s1"
bash "$EV/bin/collect-predictions.sh" fake --strip-tests --out "$T/pred-strip" > /dev/null 2>&1 || true
eq "--strip-tests drops test file sections" "$(jq -r 'select(.instance_id == "b__b-2") | .model_patch' "$T/pred-strip/baseline__s1.jsonl" 2>/dev/null | grep -c '^diff --git')" "1"
eq "--strip-tests keeps the source section" "$(jq -r 'select(.instance_id == "b__b-2") | .model_patch' "$T/pred-strip/baseline__s1.jsonl" 2>/dev/null | grep -c 'tests/test_a.py')" "0"
echo '{"resolved_ids": ["a__a-1"], "unresolved_ids": ["b__b-2"], "empty_patch_ids": ["c__c-3"], "error_ids": []}' > "$T/report.json"
run "evaluate.sh --import-report" bash "$EV/bin/evaluate.sh" fake --import-report "$T/report.json" --condition baseline --seed 1
eq "normalised statuses" "$(jq -r 'map(.instance_id + "=" + .status) | join(" ")' "$F/results.json" 2>/dev/null)" "a__a-1=resolved b__b-2=unresolved c__c-3=empty_patch"
eq "repo derived from instance id" "$(jq -r '.[0].repo' "$F/results.json" 2>/dev/null)" "a/a"
fails "--import-report needs --condition and --seed" bash "$EV/bin/evaluate.sh" fake --import-report "$T/report.json"

echo "== prepare-task.sh against a local bare repository"
SRC="$T/src/acme/widgets"; mkdir -p "$SRC/src" "$SRC/tests"
git -C "$SRC" init -q .
printf 'def area(w, h):\n    return w * h\n' > "$SRC/src/geometry.py"
printf 'from src.geometry import area\n\ndef test_area():\n    assert area(2, 3) == 6\n' > "$SRC/tests/test_geometry.py"
printf '*.pyc\n' > "$SRC/.gitignore"
git -C "$SRC" add -A; git -C "$SRC" "${GIT_ID[@]}" commit -q -m "base"
base=$(git -C "$SRC" rev-parse HEAD)
printf 'def area(w, h):\n    return abs(w * h)  # FUTURE_FIX\n' > "$SRC/src/geometry.py"
git -C "$SRC" "${GIT_ID[@]}" commit -q -am "the gold fix"; future=$(git -C "$SRC" rev-parse HEAD)
git -C "$SRC" tag v9.9; git -C "$SRC" branch later
mkdir -p "$T/remote/acme"; git clone -q --bare "$SRC" "$T/remote/acme/widgets.git"
export EVAL_REPO_URL_TEMPLATE="file://$T/remote/{repo}.git"
D="$T/data/tiny.jsonl"; mkdir -p "$T/data"
jq -n -c --arg b "$base" '{instance_id: "acme__widgets-1", repo: "acme/widgets", base_commit: $b,
  problem_statement: "area() returns a negative number for negative widths. The geometry area must never be negative.",
  hints_text: "look at area", patch: "", test_patch: "", FAIL_TO_PASS: "[]", PASS_TO_PASS: "[]"}' > "$D"
run "prepare-task.sh baseline" bash "$EV/bin/prepare-task.sh" --data "$D" --id acme__widgets-1 --condition baseline --run t1
W="$EVAL_WORK/t1/baseline/acme__widgets-1/repo"
eq "HEAD is the base commit" "$(git -C "$W" rev-parse HEAD 2>/dev/null)" "$base"
eq "no remote" "$(git -C "$W" remote 2>/dev/null | wc -l | tr -d ' ')" "0"
eq "no refs (branches, tags)" "$(git -C "$W" for-each-ref 2>/dev/null | wc -l | tr -d ' ')" "0"
if git -C "$W" cat-file -e "$future" 2>/dev/null; then bad "future commit object absent" "git cat-file finds $future"; else ok "future commit object absent"; fi
if git -C "$W" log --all --format=%s 2>/dev/null | grep -q 'gold fix'; then bad "git log --all shows no future"; else ok "git log --all shows no future"; fi
if grep -rq FUTURE_FIX "$W/.git" 2>/dev/null; then bad "no future content anywhere in .git"; else ok "no future content anywhere in .git"; fi
eq "git status clean" "$(git -C "$W" status --porcelain 2>/dev/null | wc -l | tr -d ' ')" "0"
eq "prepare.json written" "$(jq -r .format "$EVAL_WORK/t1/baseline/acme__widgets-1/prepare.json" 2>/dev/null)" "aastack.eval-prepare/v1"
run "prepare-task.sh is idempotent" bash "$EV/bin/prepare-task.sh" --data "$D" --id acme__widgets-1 --condition baseline --run t1
fails "prepare-task.sh rejects an unknown condition" bash "$EV/bin/prepare-task.sh" --data "$D" --id acme__widgets-1 --condition nope --run t1
fails "prepare-task.sh rejects an unknown instance" bash "$EV/bin/prepare-task.sh" --data "$D" --id nope --condition baseline --run t1
if [[ -f "$AH/skills/aa-graph/scripts/graph-build.sh" ]] && command -v ast-grep >/dev/null 2>&1; then
  run "prepare-task.sh aastack-graph" bash "$EV/bin/prepare-task.sh" --data "$D" --id acme__widgets-1 --condition aastack-graph --run t1
  WG="$EVAL_WORK/t1/aastack-graph/acme__widgets-1"
  eq "graph step ok" "$(jq -r '.steps[] | select(.step == "graph") | .status' "$WG/prepare.json" 2>/dev/null)" "ok"
  if [[ -s "$WG/repo/.aastack/out/graph.json" ]]; then ok "graph.json built in the task repo"; else bad "graph.json built in the task repo"; fi
  eq "setup files stay out of git status" "$(git -C "$WG/repo" status --porcelain 2>/dev/null | wc -l | tr -d ' ')" "0"
  if tar -tf "$WG/setup.tar" 2>/dev/null | grep -q 'graph.json'; then ok "setup.tar holds the setup files"; else bad "setup.tar holds the setup files"; fi
else
  skipped "prepare-task.sh aastack-graph" "aa-graph or ast-grep missing"
fi

echo "== run-agent.sh --dry-run (stub claude; nothing is sent to a model)"
run "dry run baseline" bash "$EV/bin/run-agent.sh" --data "$D" --id acme__widgets-1 --condition baseline --run t1 --dry-run
cmd_b=$(grep '^command:' "$T/last.out" || true)
if [[ -n "$cmd_b" && "$cmd_b" != *--plugin-dir* ]]; then ok "baseline has no --plugin-dir"; else bad "baseline has no --plugin-dir" "$cmd_b"; fi
for want in "-p" "--output-format stream-json" "--setting-sources project" "--strict-mcp-config" "--permission-mode acceptEdits" "--allowedTools"; do
  if [[ "$cmd_b" == *" $want"* ]]; then ok "baseline command has $want"; else bad "baseline command has $want" "$cmd_b"; fi
done
if [[ "$cmd_b" == *dangerously* ]]; then bad "no permission bypass without --unsafe" "$cmd_b"; else ok "no permission bypass without --unsafe"; fi
prompt=$(sed -n 's/^prompt: //p' "$T/last.out")
if [[ -f "$prompt" ]] && grep -q 'negative widths' "$prompt" && ! grep -q '{{' "$prompt"; then ok "prompt filled from the task"; else bad "prompt filled from the task" "$(cat "$prompt" 2>/dev/null)"; fi
if grep -q 'look at area' "$prompt" 2>/dev/null; then bad "hints left out by default"; else ok "hints left out by default"; fi
run "dry run aastack" bash "$EV/bin/run-agent.sh" --data "$D" --id acme__widgets-1 --condition aastack --run t1 --dry-run --unsafe --model test-model
cmd_a=$(grep '^command:' "$T/last.out" || true)
if [[ "$cmd_a" == *--plugin-dir* ]]; then ok "aastack has --plugin-dir"; else bad "aastack has --plugin-dir" "$cmd_a"; fi
if [[ "$cmd_a" == *--dangerously-skip-permissions* && "$cmd_a" == *"--model test-model"* ]]; then ok "--unsafe and --model passed"; else bad "--unsafe and --model passed" "$cmd_a"; fi
PD="$EVAL_WORK/t1/_plugins/aastack"
if [[ -d "$PD/skills" && ! -d "$PD/eval" && ! -e "$PD/skills/eval" ]]; then ok "plugin snapshot holds no eval/ (gold patches)"; else bad "plugin snapshot holds no eval/ (gold patches)" "$(ls -a "$PD" 2>&1)"; fi
fails "run-agent.sh refuses mini without --unsafe" bash "$EV/bin/run-agent.sh" --data "$D" --id acme__widgets-1 --condition baseline --run t1 --agent mini --dry-run
fails "a real prompt is refused by the stub" claude -p "hello"

echo "== run-batch.sh --dry-run"
run "batch dry run" bash "$EV/bin/run-batch.sh" --data "$D" --run t2 --conditions baseline,aastack --seeds 1,2 --dry-run
eq "jobs = instances x conditions" "$(grep -c 'acme__widgets-1' "$T/last.out" || true)" "2"

echo "== fetch-dataset.sh (no download)"
run "known dataset plan" bash "$EV/bin/fetch-dataset.sh" swebench-verified --limit 50 --seed 1 --dry-run
eq "verified maps to its HF id" "$(jq -r .hf "$T/last.out" 2>/dev/null)" "SWE-bench/SWE-bench_Verified"
eq "limit and seed in the plan" "$(jq -r '[.limit, .seed] | map(tostring) | join(" ")' "$T/last.out" 2>/dev/null)" "50 1"
run "--hf plan" bash "$EV/bin/fetch-dataset.sh" --hf some-org/Some_Set --split dev --dry-run
eq "--hf split" "$(jq -r .split "$T/last.out" 2>/dev/null)" "dev"
fails "unknown dataset name" bash "$EV/bin/fetch-dataset.sh" no-such-benchmark --dry-run
fails "--limit must be a number" bash "$EV/bin/fetch-dataset.sh" swebench-lite --limit many --dry-run
run "--list" bash "$EV/bin/fetch-dataset.sh" --list
if grep -q swebench-verified "$T/last.out"; then ok "--list names swebench-verified"; else bad "--list names swebench-verified" "$(cat "$T/last.out")"; fi

echo "== aspects: localization"
LR="$T/locrepo"; mkdir -p "$LR/pkg" "$LR/docs"
cat > "$LR/pkg/calc.py" <<'EOF'
class Calc:
    def add(self, a, b):
        return a - b

    def mul(self, a, b):
        return a * b


def helper():
    return 1
EOF
printf 'def parse_config(path):\n    return open(path).read()\n' > "$LR/pkg/config.py"
printf 'from pkg.calc import Calc\n\ndef total(xs):\n    c = Calc()\n    return c.add(xs[0], xs[1])\n' > "$LR/pkg/report.py"
git -C "$LR" init -q .; git -C "$LR" add -A; git -C "$LR" "${GIT_ID[@]}" commit -q -m base
lbase=$(git -C "$LR" rev-parse HEAD)
awk '{ sub(/return a - b/, "return a + b"); print }' "$LR/pkg/calc.py" > "$T/calc.new" && cp "$T/calc.new" "$LR/pkg/calc.py"
printf 'def new_thing():\n    pass\n' > "$LR/pkg/extra.py"; git -C "$LR" add -N pkg/extra.py
git -C "$LR" diff > "$T/loc.patch"; git -C "$LR" checkout -q -- pkg/calc.py; git -C "$LR" rm -q --cached pkg/extra.py; rm -f "$LR/pkg/extra.py"
cat > "$T/loc-graph.json" <<'EOF'
{"format": "aastack.graph/v1", "nodes": [
  {"id": "pkg/calc.py", "kind": "file", "path": "pkg/calc.py", "language": "python", "loc": 10},
  {"id": "pkg/calc.py::Calc", "kind": "class", "name": "Calc", "path": "pkg/calc.py", "line": 1, "endLine": 6},
  {"id": "pkg/calc.py::Calc.add", "kind": "method", "name": "add", "parent": "pkg/calc.py::Calc", "path": "pkg/calc.py", "line": 2, "endLine": 3},
  {"id": "pkg/calc.py::Calc.mul", "kind": "method", "name": "mul", "parent": "pkg/calc.py::Calc", "path": "pkg/calc.py", "line": 5, "endLine": 6},
  {"id": "pkg/calc.py::helper", "kind": "function", "name": "helper", "path": "pkg/calc.py", "line": 9, "endLine": 10},
  {"id": "pkg/config.py", "kind": "file", "path": "pkg/config.py", "language": "python", "loc": 2},
  {"id": "pkg/config.py::parse_config", "kind": "function", "name": "parse_config", "path": "pkg/config.py", "line": 1, "endLine": 2},
  {"id": "pkg/report.py", "kind": "file", "path": "pkg/report.py", "language": "python", "loc": 5},
  {"id": "pkg/report.py::total", "kind": "function", "name": "total", "path": "pkg/report.py", "line": 3, "endLine": 5}],
 "edges": [
  {"from": "pkg/report.py", "to": "pkg/calc.py", "relation": "imports", "confidence": "resolved", "line": 1},
  {"from": "pkg/calc.py", "to": "pkg/config.py", "relation": "imports", "confidence": "resolved", "line": 1},
  {"from": "pkg/report.py::total", "to": "pkg/calc.py::Calc", "relation": "instantiates", "confidence": "import", "line": 4},
  {"from": "pkg/report.py::total", "to": "pkg/calc.py::Calc.add", "relation": "calls", "confidence": "unique", "line": 5}]}
EOF
run "gold from a git diff" bash "$EV/aspects/localization.sh" --gold-only --patch "$T/loc.patch" --graph "$T/loc-graph.json"
eq "gold files / functions / added files" "$(jq -c '[.files, .functions, .added_files]' "$T/last.out" 2>/dev/null)" '[["pkg/calc.py"],["pkg/calc.py::Calc.add"],["pkg/extra.py"]]'
jq -n -c --arg b "$lbase" --rawfile p "$T/loc.patch" '{instance_id: "local__calc-1", repo: "local/calc", base_commit: $b,
  problem_statement: "Calc.add subtracts instead of adding: Calc().add(2, 3) returns -1.", patch: $p}' > "$T/loc.jsonl"
run "localization ranking" bash "$EV/aspects/localization.sh" --data "$T/loc.jsonl" --repo-dir "$LR" --graph "$T/loc-graph.json" --json "$T/loc.json"
eq "file acc@5 (lexical, graph)" "$(jq -r '[.files["acc@5"].lexical, .files["acc@5"].graph] | map(tostring) | join(" ")' "$T/loc.json" 2>/dev/null)" "1 1"
eq "gold file in the lexical top 2" "$(jq -r '.per_instance[0].lexical_files[:2] | index("pkg/calc.py") != null' "$T/loc.json" 2>/dev/null)" "true"
eq "function acc@5 (lexical, graph)" "$(jq -r '[.functions["acc@5"].lexical, .functions["acc@5"].graph] | map(tostring) | join(" ")' "$T/loc.json" 2>/dev/null)" "1 1"
eq "a graph neighbour with no lexical match joins the ranking" "$(jq -r '.per_instance[0] | [(.lexical_files | index("pkg/config.py")), (.graph_files | index("pkg/config.py") != null)] | map(tostring) | join(" ")' "$T/loc.json" 2>/dev/null)" "null true"

run "graph coverage of gold edits (--coverage)" bash "$EV/aspects/localization.sh" --data "$T/loc.jsonl" --repo-dir "$LR" --graph "$T/loc-graph.json" --coverage --json "$T/cov.json"
eq "coverage counts" "$(jq -r '[.coverage.covered_lines, .coverage.changed_lines] | map(tostring) | join("/")' "$T/cov.json" 2>/dev/null)" "2/2"

echo "== aspects: graph precision (SCIP)"
SF="$HERE/fixtures/scip"
run "score against the SCIP fixture" bash "$EV/aspects/graph-precision.sh" --graph "$SF/graph.json" --scip-json "$SF/scip.json" --json "$T/gp.json"
eq "calls precision / recall" "$(jq -r '[.calls.precision, .calls.recall] | map(tostring) | join(" ")' "$T/gp.json" 2>/dev/null)" "1 1"
eq "imports precision / recall" "$(jq -r '[.imports.precision, .imports.recall] | map(tostring) | join(" ")' "$T/gp.json" 2>/dev/null)" "1 1"
eq "edges of unindexed files are skipped" "$(jq -r '.skipped_edges_outside_index > 0' "$T/gp.json" 2>/dev/null)" "true"
jq '.edges += [{"from": "src/lib/pricing.ts::quote", "to": "src/lib/cart.ts::Base.size", "relation": "calls", "confidence": "name", "line": 7}]' "$SF/graph.json" > "$T/gp-wrong.json"
run "score a graph with a wrong edge" bash "$EV/aspects/graph-precision.sh" --graph "$T/gp-wrong.json" --scip-json "$SF/scip.json" --json "$T/gp2.json"
eq "a wrong call edge lowers precision to 9/10" "$(jq -r '.calls.precision' "$T/gp2.json" 2>/dev/null)" "0.9"
eq "the wrong edge is listed" "$(jq -r '.wrong_calls[0].to' "$T/gp2.json" 2>/dev/null)" "src/lib/cart.ts::Base.size"
fails "graph-precision.sh needs --lang or a SCIP file" bash "$EV/aspects/graph-precision.sh" --repo "$LR"

echo "== aspects: rules"
RF="$HERE/fixtures/rules"
if command -v ast-grep >/dev/null 2>&1 || command -v sg >/dev/null 2>&1; then
  run "reference rules pass their tests (--dry-run)" bash "$EV/aspects/rules.sh" --dry-run --rules-dir "$RF/rules" --tests-dir "$RF/rule-tests" --json "$T/rules1.json"
  eq "reference pass@1" "$(jq -r '.by_condition.reference.pass_at_1' "$T/rules1.json" 2>/dev/null)" "1"
  run "candidate rules are scored" bash "$EV/aspects/rules.sh" --candidates "$RF/candidates" --conditions plain --rules-dir "$RF/rules" --tests-dir "$RF/rule-tests" --json "$T/rules2.json"
  eq "over-broad candidate fails, exact one passes" "$(jq -r '[.per_rule[] | "\(.id)=\(.passes)"] | sort | join(" ")' "$T/rules2.json" 2>/dev/null)" "no-console-log=0 no-eval=1"
  fails "rules.sh needs claude unless --dry-run or --candidates" env PATH="/usr/bin:/bin" AA_SG_BIN="$(command -v ast-grep || command -v sg)" \
    bash "$EV/aspects/rules.sh" --rules-dir "$RF/rules" --tests-dir "$RF/rule-tests" --json "$T/rules3.json"
  if grep -q 'claude CLI not found' "$T/last.out"; then ok "it says why"; else bad "it says why" "$(cat "$T/last.out")"; fi
  # violations per patch: baseline adds a console.log (a warning of the fixture rules), aastack-rules does not
  for c in baseline aastack-rules; do
    VR="$EVAL_WORK/viol/$c/x__y-1/repo"; mkdir -p "$VR/src"
    printf 'export function run() {\n  console.log("old");\n  return 1;\n}\n' > "$VR/src/app.ts"
    git -C "$VR" init -q .; git -C "$VR" add -A; git -C "$VR" "${GIT_ID[@]}" commit -q -m base
    vb=$(git -C "$VR" rev-parse HEAD)
    if [[ $c == baseline ]]; then line='  console.log("debug", 2);'; else line='  logger.info("debug");'; fi
    awk -v l="$line" '{ print } /return 1;/ && !d { print l; d = 1 }' "$VR/src/app.ts" > "$T/app.new"; cp "$T/app.new" "$VR/src/app.ts"
    git -C "$VR" diff > "$T/v.patch"; git -C "$VR" checkout -q -- src/app.ts
    mkdir -p "$EVAL_RUNS/viol/$c/s1"
    jq -n -c --arg b "$vb" --arg c "$c" --rawfile p "$T/v.patch" '{format: "aastack.eval-result/v1", instance_id: "x__y-1", condition: $c, seed: 1, base_commit: $b, model_patch: $p}' > "$EVAL_RUNS/viol/$c/s1/x__y-1.json"
  done
  run "violations per patch" bash "$EV/aspects/rules.sh" --violations viol --rules-dir "$RF/rules" --json "$T/viol.json"
  eq "new violations (baseline, aastack-rules); the pre-existing one is not counted" "$(jq -r '[.by_condition.baseline.mean_new_violations, .by_condition["aastack-rules"].mean_new_violations] | map(tostring) | join(" ")' "$T/viol.json" 2>/dev/null)" "1 0"
else
  skipped "rules.sh" "ast-grep not installed"
fi

echo "== aspects: docs drift"
cat > "$T/stub-docs-check.sh" <<'EOF'
#!/usr/bin/env bash
# Stub checker: reports an error when a cited symbol or the test file is gone.
e='[]'
grep -q applyDiscount src/cart/cart.ts || e=$(printf '%s' "$e" | jq -c '. + [{severity: "error", file: "docs/terms.md", line: 1, rule: "cite-symbol", message: "gone"}]')
[[ -f tests/cart.test.ts ]] || e=$(printf '%s' "$e" | jq -c '. + [{severity: "error", file: "docs/ears/cart.md", line: 1, rule: "verified-missing", message: "gone"}]')
jq -n --argjson d "$e" '{errors: ($d | length), warnings: 0, diagnostics: $d}'
[[ "$e" == '[]' ]]
EOF
run "mutation test with a stub checker" bash "$EV/aspects/docs.sh" --checker "$T/stub-docs-check.sh" --checker-args "" --json "$T/docs1.json"
eq "stub catches exactly its two mutations" "$(jq -r '[.per_mutation[] | select(.caught) | .mutation] | join(" ")' "$T/docs1.json" 2>/dev/null)" "rename-cited-symbol delete-test-file"
eq "mutation count" "$(jq -r .mutations "$T/docs1.json" 2>/dev/null)" "$(bash "$EV/aspects/docs.sh" --list | wc -l | tr -d ' ')"
if [[ -f "$AH/skills/aa-docs/scripts/docs-check.sh" ]] && command -v ast-grep >/dev/null 2>&1; then
  run "mutation test with aa-docs docs-check" bash "$EV/aspects/docs.sh" --json "$T/docs2.json"
  eq "pristine docs fixture has no errors" "$(jq -r .pristine_errors "$T/docs2.json" 2>/dev/null)" "0"
  printf '      detection rate (real checker): %s, missed: %s\n' "$(jq -r .detection_rate "$T/docs2.json" 2>/dev/null)" "$(jq -r '.missed | join(", ")' "$T/docs2.json" 2>/dev/null)"
else
  skipped "docs.sh with docs-check" "aa-docs docs-check.sh or ast-grep missing"
fi

echo "== aspects: vapt"
cat > "$T/findings.json" <<'EOF'
{"findings": [
  {"id": "GHSA-p6mc-m468-83gw", "aliases": ["CVE-2020-8203"], "name": "lodash", "version": "4.17.15", "fixed_versions": ["4.17.19"]},
  {"id": "CVE-2021-23337", "purl": "pkg:npm/lodash@4.17.15", "fixed_version": "4.17.21"},
  {"advisory": "GHSA-xvch-5gv4-984h", "purl": "pkg:npm/minimist@1.2.5", "fixed_versions": ["0.2.4", "1.2.6"]}]}
EOF
run "score a findings file" bash "$EV/aspects/vapt.sh" --findings "$T/findings.json" --json "$T/vapt.json"
eq "recall 3 of 4 (ids or aliases)" "$(jq -r '.found' "$T/vapt.json" 2>/dev/null)" "3"
eq "fix versions: max over advisories, same release line" "$(jq -r '[.fixes[] | "\(.package)=\(.recommended):\(.verdict)"] | join(" ")' "$T/vapt.json" 2>/dev/null)" "lodash=4.17.21:exact minimist=1.2.6:exact"
echo '[{"name": "lodash", "target_version": "4.17.20"}, {"name": "minimist", "target_version": "1.2.8"}]' > "$T/plan.json"
run "score a plan" bash "$EV/aspects/vapt.sh" --findings "$T/findings.json" --plan "$T/plan.json" --json "$T/vapt2.json"
eq "plan verdicts" "$(jq -r '[.fixes[] | .verdict] | join(" ")' "$T/vapt2.json" 2>/dev/null)" "insufficient safe"
printf '#!/usr/bin/env bash\ncase "$2" in aastack-eval-*) exit 1 ;; *) exit 0 ;; esac\n' > "$T/guard.sh"
EVAL_DEPGUARD_CMD="bash $T/guard.sh {ecosystem} {name}" run "dep-guard scoring with a stub guard" bash "$EV/aspects/vapt.sh" --dep-guard --json "$T/dg.json"
eq "dep-guard recall / FPR" "$(jq -r '[.recall, .fpr] | map(tostring) | join(" ")' "$T/dg.json" 2>/dev/null)" "1 0"
eq "ground truth is verified (no to_verify left)" "$(jq -r '[.findings[].advisories[] | select(.to_verify)] | length' "$EV/fixtures/vuln-node/expected.json")" "0"

echo "== aspects: propose"
PF="$T/propose"; mkdir -p "$PF/base/src" "$PF/impl/src"
printf 'export function price(x: number) { return x; }\n' > "$PF/base/src/shop.ts"
printf 'export function price(x: number) { return x; }\nexport function discount(x: number) { return x * 0.9; }\n' > "$PF/impl/src/shop.ts"
echo '{"format": "aastack.proposal/v1", "id": "P-1", "title": "t", "changes": [{"seq": 1, "op": "add", "node": "src/shop.ts::discount", "kind": "function"}]}' > "$PF/proposal.json"
printf 'done\t%s\t%s\t%s\t=1\t=0\nnothing\t%s\t-\t%s\t=0\t-\n' "$PF/base" "$PF/impl" "$PF/proposal.json" "$PF/base" "$PF/proposal.json" > "$PF/cases.tsv"
cat > "$PF/stub-check.sh" <<'EOF'
#!/usr/bin/env bash
# Stub conformance checker: "done" when the working tree defines discount().
if grep -q 'function discount' src/shop.ts; then s=1; st=done; else s=0; st=missing; fi
jq -n --argjson s "$s" --arg st "$st" '{score: $s, counts: {done: $s, planned: 1, unplanned: 0}, changes: [{seq: 1, status: $st}], unplanned: []}'
EOF
EVAL_PROPOSE_CHECK_CMD="bash $PF/stub-check.sh" run "conformance cases with a stub checker" bash "$EV/aspects/propose.sh" --cases "$PF/cases.tsv" --json "$T/propose.json"
eq "both cases as expected" "$(jq -r '.conformance_accuracy' "$T/propose.json" 2>/dev/null)" "1"
run "--reading-cost needs no checker" env EVAL_PROPOSE_CHECK_CMD=false bash "$EV/aspects/propose.sh" --cases "$PF/cases.tsv" --reading-cost --json "$T/propose3.json"
eq "embedding the code diff makes the proposal bigger" "$(jq -r '.sizes[] | select(.case == "done") | .diff_embedded_tokens > .aastack_tokens' "$T/propose.json" 2>/dev/null)" "true"
if [[ -f "$AH/skills/aa-propose/scripts/propose-check.sh" && -d "$AH/skills/aa-propose/tests/fixtures/impl-full" ]] && command -v ast-grep >/dev/null 2>&1; then
  run "default cases with aa-propose propose-check" bash "$EV/aspects/propose.sh" --json "$T/propose2.json"
  printf '      conformance accuracy (real checker): %s, failed: %s\n' "$(jq -r .conformance_accuracy "$T/propose2.json" 2>/dev/null)" "$(jq -r '.failed | join(", ")' "$T/propose2.json" 2>/dev/null)"
else
  skipped "propose.sh default cases" "aa-propose fixtures or ast-grep missing"
fi

# ---------------------------------------------------------------- score-images.sh with a stub docker
# The stub plays the task image: it reads the mounted model patch and prints a pytest -rA summary in
# which the FAIL_TO_PASS test passes only when the patch contains FIX. XFAIL counts as passing, and
# a failing test outside both lists does not matter.
SD="$T/stub-docker"; mkdir -p "$SD"
cat > "$SD/docker" <<'EOS'
#!/bin/bash
case "$1" in
  info|pull) exit 0 ;;
  image) exit 0 ;;
  run)
    mnt=""; prev=""
    for a in "$@"; do [ "$prev" = "-v" ] && mnt="${a%%:*}"; prev="$a"; done
    echo ">>>>> START TEST"
    if grep -q FIX "$mnt/model.patch" 2>/dev/null; then echo "PASSED tests/test_a.py::test_new"; else echo "FAILED tests/test_a.py::test_new - assert 1 == 2"; fi
    echo "PASSED tests/test_a.py::test_old[x-y]"
    echo "XFAIL tests/test_a.py::test_known - reason: upstream bug"
    echo "FAILED tests/test_a.py::test_flaky - AssertionError"
    echo ">>>>> END TEST rc=0"; exit 0 ;;
esac
exit 0
EOS
chmod +x "$SD/docker"
jq -c -n '{instance_id: "o__r-1", docker_image: "stub:1", base_commit: "abc", test_patch: "diff --git a/tests/test_a.py b/tests/test_a.py\n",
           FAIL_TO_PASS: ["tests/test_a.py::test_new"], PASS_TO_PASS: ["tests/test_a.py::test_old[x-y]", "tests/test_a.py::test_known"],
           install_config: {test_cmd: "pytest -rA tests/test_a.py", log_parser: "parse_log_pytest"}, patch: "FIX\n"}' > "$T/si-data.jsonl"
run "score-images --gold with a stub image" env PATH="$SD:$PATH" bash "$EV/bin/score-images.sh" --data "$T/si-data.jsonl" --gold --out "$T/si-gold.json"
eq "gold patch is resolved" "$(jq -r '.resolved_ids | join(",")' "$T/si-gold.json" 2>/dev/null)" "o__r-1"
jq -c -n '{instance_id: "o__r-1", model_patch: "no fix here\n"}' > "$T/si-pred.jsonl"
run "score-images on a wrong patch" env PATH="$SD:$PATH" bash "$EV/bin/score-images.sh" --data "$T/si-data.jsonl" --predictions "$T/si-pred.jsonl" --out "$T/si-bad.json"
eq "wrong patch is unresolved, f2p 0/1" "$(jq -r '[.unresolved_ids[0], .per_instance["o__r-1"].detail] | join(" ")' "$T/si-bad.json" 2>/dev/null)" "o__r-1 f2p 0/1, p2p 2/2"
jq -c -n '{instance_id: "o__r-1", model_patch: ""}' > "$T/si-empty.jsonl"
run "score-images on an empty patch" env PATH="$SD:$PATH" bash "$EV/bin/score-images.sh" --data "$T/si-data.jsonl" --predictions "$T/si-empty.jsonl" --out "$T/si-empty.json"
eq "empty patch is reported as such" "$(jq -r '.empty_patch_ids | join(",")' "$T/si-empty.json" 2>/dev/null)" "o__r-1"
run "make-pilot-set keeps tasks whose gold passes" env PATH="$SD:$PATH" bash "$EV/bin/make-pilot-set.sh" --n 1 --seed 1 --out "$T/pilot.jsonl" "$T/si-data.jsonl"
eq "pilot set has the task and a validation record" "$(jq -r .instance_id "$T/pilot.jsonl" 2>/dev/null)/$(jq -r .kept "$T/pilot.jsonl.validation.json" 2>/dev/null)" "o__r-1/1"

echo
printf '%d passed, %d failed, %d skipped\n' "$pass" "$fail" "$skip"
((fail == 0))
