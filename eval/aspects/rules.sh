#!/usr/bin/env bash
# rules.sh — can an LLM turn a plain-language standard into a working ast-grep rule, and does the
# aa-structure skill help? Held-out check: the library's own rule tests.
#
# Usage: rules.sh [options]
#   --dry-run            use the reference rules as candidates (checks the pipeline and the library)
#   --candidates DIR     use pre-generated candidates DIR/<id>.yml (or DIR/<condition>/<id>.yml),
#                        e.g. written by another model or tool; no LLM call
#   --conditions LIST    plain,skill (default). plain = the standard text only; skill = plus the
#                        aa-structure SKILL.md and references/rule-writing.md as reference material
#   --model M            claude model for generation (default: CLI default)
#   --samples K          generations per rule and condition (default 1; pass@1 = mean, pass@K = any)
#   --limit N            first N rules; --lang L: only rules of language L
#   --rules-dir DIR      default skills/aa-structure/rules
#   --tests-dir DIR      default skills/aa-structure/rule-tests
#   --json OUT           default eval/runs/aspects/rules.json (violations: rules-violations-RUN.json)
#   --violations RUN     instead: count NEW rule findings (severity error or warning) that each agent
#                        patch of eval/runs/RUN introduces, per condition. Each patch is applied to the
#                        touched files of its base commit (from the prepared work repo) and both sides
#                        are scanned with the rule library; new = after minus before, matched by rule,
#                        file and matched text, so line shifts do not count.
#
# For each rule with a test file (<tests-dir>/<id>-test.yml) the generator sees only the rule id, its
# language and metadata.standard (or the message). The candidate's id and language lines are forced
# to the expected ones, then `ast-grep test --skip-snapshot-tests` runs the held-out valid/invalid
# cases. LLM generation uses `claude -p --output-format json --tools ""` (no tools, no repo access).
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/eval-common.sh
. "$HERE/../lib/eval-common.sh"

viol=""; dry=false; cand=""; conditions="plain,skill"; model=""; samples=1; limit=""; lang=""; json=""
rules_dir="$AASTACK_HOME/skills/aa-structure/rules"; tests_dir="$AASTACK_HOME/skills/aa-structure/rule-tests"
while (($#)); do
  case "$1" in
    --dry-run) dry=true; shift ;;
    --violations) viol="$2"; shift 2 ;;
    --candidates) cand="$2"; shift 2 ;;
    --conditions) conditions="$2"; shift 2 ;;
    --model) model="$2"; shift 2 ;;
    --samples) samples="$2"; shift 2 ;;
    --limit) limit="$2"; shift 2 ;;
    --lang) lang="$2"; shift 2 ;;
    --rules-dir) rules_dir="$2"; shift 2 ;;
    --tests-dir) tests_dir="$2"; shift 2 ;;
    --json) json="$2"; shift 2 ;;
    -h|--help) ev_usage "$0"; exit 0 ;;
    *) aa_die "unknown argument: $1 (see --help)" ;;
  esac
done
aa_need jq awk
aa_sg_init
[[ -d "$rules_dir" ]] || aa_die "rules dir not found: $rules_dir"
if [[ -n "$viol" ]]; then
  rundir="$EVAL_RUNS/$viol"; [[ -d "$rundir" ]] || aa_die "no such run: $rundir"
  [[ -n "$json" ]] || json="$EVAL_RUNS/aspects/rules-violations-$(ev_slug "$viol").json"
  mkdir -p "$(dirname "$json")"
  aa_tmpdir tmp
  cfg="$tmp/cfg"; mkdir -p "$cfg/rules" "$cfg/utils"
  cp -R "$rules_dir/." "$cfg/rules/"
  [[ -d "$AASTACK_HOME/skills/aa-structure/utils" ]] && cp -R "$AASTACK_HOME/skills/aa-structure/utils/." "$cfg/utils/" 2>/dev/null
  printf 'ruleDirs:\n  - %s/rules\nutilDirs:\n  - %s/utils\n' "$cfg" "$cfg" > "$cfg/sgconfig.yml"
  # scan DIR FILELIST -> "rule|file|text" keys of error/warning findings, one per line
  scan() {
    local files=() f
    while IFS= read -r f; do [[ -f "$1/$f" ]] && files+=("$f"); done < "$2"
    ((${#files[@]})) || return 0
    (cd "$1" && "${AA_SG[@]}" scan -c "$cfg/sgconfig.yml" --json=stream -- "${files[@]}" 2>/dev/null) \
      | jq -r 'select(.severity == "error" or .severity == "warning") | [.ruleId, .file, (.text | gsub("\\s+"; " "))] | join("|")' 2>/dev/null || true
  }
  : > "$tmp/rows.jsonl"
  for f in "$rundir"/*/s*/*.json; do
    [[ -f "$f" ]] || continue
    jq -e '.format == "aastack.eval-result/v1"' "$f" >/dev/null 2>&1 || continue
    id=$(jq -r .instance_id "$f"); c=$(jq -r .condition "$f"); sd=$(jq -r .seed "$f"); base=$(jq -r '.base_commit // empty' "$f")
    jq -r '.model_patch // ""' "$f" > "$tmp/p.diff"
    [[ -s "$tmp/p.diff" ]] || continue
    wr="$(ev_task_dir "$viol" "$c" "$id")/repo"
    [[ -d "$wr/.git" && -n "$base" ]] || { aa_warn "$c/$id: no work repo or base; skipped"; continue; }
    awk '/^diff --git / { f = $3; sub(/^a\//, "", f); print f } /^\+\+\+ b\// { f = substr($0, 7); print f }' "$tmp/p.diff" | LC_ALL=C sort -u > "$tmp/files.txt"
    rm -rf "$tmp/before" "$tmp/after"; mkdir -p "$tmp/before" "$tmp/after"
    : > "$tmp/exist.txt"
    while IFS= read -r p; do git -C "$wr" cat-file -e "$base:$p" 2>/dev/null && printf '%s\n' "$p" >> "$tmp/exist.txt"; done < "$tmp/files.txt"
    if [[ -s "$tmp/exist.txt" ]]; then
      tr '\n' '\0' < "$tmp/exist.txt" | xargs -0 git -C "$wr" archive --format=tar "$base" -- | tar -x -C "$tmp/before"
      cp -R "$tmp/before/." "$tmp/after/"
    fi
    if ! (cd "$tmp/after" && git apply --whitespace=nowarn "$tmp/p.diff") 2>/dev/null; then
      aa_warn "$c/$id: patch does not apply; skipped"; continue
    fi
    scan "$tmp/before" "$tmp/files.txt" | LC_ALL=C sort > "$tmp/b.keys"
    scan "$tmp/after" "$tmp/files.txt" | LC_ALL=C sort > "$tmp/a.keys"
    LC_ALL=C comm -13 "$tmp/b.keys" "$tmp/a.keys" > "$tmp/new.keys"
    jq -R -s -c --arg id "$id" --arg c "$c" --argjson s "$sd" '
      split("\n") | map(select(length > 0)) | {instance_id: $id, condition: $c, seed: $s, new: length,
        rules: (map(split("|")[0]) | group_by(.) | map({key: .[0], value: length}) | from_entries)}' "$tmp/new.keys" >> "$tmp/rows.jsonl"
  done
  [[ -s "$tmp/rows.jsonl" ]] || aa_die "no scorable patches in $rundir"
  jq -s --arg run "$viol" '{format: "aastack.eval-aspect/v1", aspect: "rule-violations", run: $run,
    by_condition: (group_by(.condition) | map({key: .[0].condition, value: {patches: length,
      mean_new_violations: (map(.new) | add / length), share_with_new: ((map(select(.new > 0)) | length) / length)}}) | from_entries),
    per_attempt: .}' "$tmp/rows.jsonl" > "$json"
  jq -r '"| condition | patches | mean new violations | patches with any |", "|---|---:|---:|---:|",
    (.by_condition | to_entries[] | "| \(.key) | \(.value.patches) | \((.value.mean_new_violations * 100 | round) / 100) | \((.value.share_with_new * 1000 | round) / 10)% |")' "$json"
  aa_ok "details: $json"
  exit 0
fi
[[ -n "$json" ]] || json="$EVAL_RUNS/aspects/rules.json"
mkdir -p "$(dirname "$json")"
$dry && conditions="reference"
if ! $dry && [[ -z "$cand" ]]; then command -v claude >/dev/null 2>&1 || aa_die "claude CLI not found (or use --dry-run / --candidates)"; fi
aa_tmpdir tmp
yget() { awk -v KEY="$1" -v PARENT="${3:-}" -f "$EVAL_HOME/lib/yaml-get.awk" "$2"; }

skill_ctx="$tmp/skill-context.md"; : > "$skill_ctx"
for f in "$AASTACK_HOME/skills/aa-structure/SKILL.md" "$AASTACK_HOME/skills/aa-structure/references/rule-writing.md"; do
  [[ -f "$f" ]] && { printf '\n<reference file="%s">\n' "${f#"$AASTACK_HOME"/}"; cat "$f"; printf '\n</reference>\n'; } >> "$skill_ctx"
done

# generate CONDITION ID LANG STANDARD OUT -> writes a candidate rule, prints cost (or nothing)
generate() {
  local c="$1" rid="$2" rl="$3" std="$4" out="$5" p="$tmp/prompt.md" cmd
  {
    if [[ "$c" == skill && -s "$skill_ctx" ]]; then printf 'Reference material on writing ast-grep rules:\n'; cat "$skill_ctx"; printf '\n\n'; fi
    printf 'Write one ast-grep rule in YAML for the language %s that enforces this coding standard:\n\n"%s"\n\n' "$rl" "$std"
    printf 'Requirements:\n- id: %s\n- language: %s\n- severity: error, unless the standard says it is advisory\n' "$rid" "$rl"
    printf -- '- match only code that violates the standard, never compliant code\n\nReply with the YAML only.\n'
  } > "$p"
  cmd=(claude -p --output-format json --tools "" --no-session-persistence --setting-sources project --strict-mcp-config)
  [[ -n "$model" ]] && cmd+=(--model "$model")
  (cd "$tmp" && "${cmd[@]}" < "$p") > "$tmp/gen.json" 2> "$tmp/gen.err" || { : > "$out"; return 0; }
  jq -r '.result // ""' "$tmp/gen.json" | awk '
    /^```/ { if (!infence) { infence = 1; seen = 1; next } else { infence = 0; next } }
    { lines[++n] = $0; if (infence) fenced[++m] = $0 }
    END { if (seen) for (i = 1; i <= m; i++) print fenced[i]; else for (i = 1; i <= n; i++) print lines[i] }' > "$out"
  jq -r '.total_cost_usd // empty' "$tmp/gen.json"
}

# check CANDIDATE TESTFILE ID LANG -> exit 0 when the held-out test passes
check() {
  local w="$tmp/check" c="$1" t="$2" rid="$3" rl="$4"
  rm -rf "$w"; mkdir -p "$w/rules" "$w/tests" "$w/utils"
  awk -v id="$rid" -v lang="$rl" '
    /^id:/ && !idone { print "id: " id; idone = 1; next }
    /^language:/ && !ldone { print "language: " lang; ldone = 1; next }
    { print } END { if (!idone) print "id: " id; if (!ldone) print "language: " lang }' "$c" > "$w/rules/$rid.yml"
  cp "$t" "$w/tests/"
  [[ -d "$AASTACK_HOME/skills/aa-structure/utils" ]] && cp -R "$AASTACK_HOME/skills/aa-structure/utils/." "$w/utils/" 2>/dev/null
  printf 'ruleDirs:\n  - rules\ntestConfigs:\n  - testDir: tests\nutilDirs:\n  - utils\n' > "$w/sgconfig.yml"
  (cd "$w" && "${AA_SG[@]}" test --skip-snapshot-tests > "$w/out.txt" 2>&1)
}

find "$rules_dir" -name '*.yml' -type f | LC_ALL=C sort > "$tmp/rules.txt"
: > "$tmp/rows.jsonl"; n=0
while IFS= read -r rf; do
  rid=$(yget id "$rf"); rl=$(yget language "$rf")
  [[ -n "$rid" && -n "$rl" ]] || continue
  if [[ -n "$lang" ]]; then [[ "$(printf '%s' "$rl" | tr 'A-Z' 'a-z')" == "$(printf '%s' "$lang" | tr 'A-Z' 'a-z')" ]] || continue; fi
  tf="$tests_dir/$rid-test.yml"
  [[ -f "$tf" ]] || tf=$(grep -l -E "^id:[[:space:]]*['\"]?$rid['\"]?[[:space:]]*$" "$tests_dir"/*.yml 2>/dev/null | head -n 1 || true)
  [[ -n "$tf" && -f "$tf" ]] || { aa_warn "no test for $rid; skipped"; continue; }
  n=$((n + 1)); [[ -n "$limit" && "$n" -gt "$limit" ]] && break
  std=$(yget standard "$rf" metadata); [[ -n "$std" ]] || std=$(yget message "$rf")
  for c in $(printf '%s' "$conditions" | tr ',' ' '); do
    passes=0; cost=0
    for k in $(seq 1 "$samples"); do
      cf="$tmp/cand-$c-$k.yml"; kc=""
      if $dry; then cp "$rf" "$cf"
      elif [[ -n "$cand" ]]; then
        if [[ -f "$cand/$c/$rid.yml" ]]; then cp "$cand/$c/$rid.yml" "$cf"
        elif [[ -f "$cand/$rid.yml" ]]; then cp "$cand/$rid.yml" "$cf"
        else : > "$cf"; fi
      else kc=$(generate "$c" "$rid" "$rl" "$std" "$cf"); fi
      [[ -n "$kc" ]] && cost=$(awk -v a="$cost" -v b="$kc" 'BEGIN { printf "%.6f", a + b }')
      if [[ -s "$cf" ]] && check "$cf" "$tf" "$rid" "$rl"; then passes=$((passes + 1)); fi
    done
    jq -n -c --arg id "$rid" --arg lang "$rl" --arg c "$c" --argjson k "$samples" --argjson p "$passes" --argjson cost "$cost" \
      '{id: $id, language: $lang, condition: $c, samples: $k, passes: $p, pass_at_1: ($p / $k), pass_at_k: (if $p > 0 then 1 else 0 end), cost_usd: $cost}' >> "$tmp/rows.jsonl"
    aa_info "$rid ($rl) [$c]: $passes/$samples"
  done
done < "$tmp/rules.txt"

[[ -s "$tmp/rows.jsonl" ]] || aa_die "no rules with tests found in $rules_dir / $tests_dir"
jq -s '{format: "aastack.eval-aspect/v1", aspect: "rules", rules: (map(.id) | unique | length),
        by_condition: (group_by(.condition) | map({key: .[0].condition, value: {rules: length,
            pass_at_1: (map(.pass_at_1) | add / length), pass_at_k: (map(.pass_at_k) | add / length),
            cost_usd: (map(.cost_usd) | add)}}) | from_entries),
        by_language: (group_by(.language) | map({key: .[0].language, value: (group_by(.condition) | map({key: .[0].condition, value: (map(.pass_at_1) | add / length)}) | from_entries)}) | from_entries),
        per_rule: .}' "$tmp/rows.jsonl" > "$json"
jq -r 'def p: ((. * 1000 | round) / 10 | tostring) + "%";
  "| condition | rules | pass@1 | pass@k | cost USD |", "|---|---:|---:|---:|---:|",
  (.by_condition | to_entries[] | "| \(.key) | \(.value.rules) | \(.value.pass_at_1 | p) | \(.value.pass_at_k | p) | \(.value.cost_usd) |")' "$json"
jq -c '{aspect, rules, by_condition}' "$json"
aa_ok "details: $json"
