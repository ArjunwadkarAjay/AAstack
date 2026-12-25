#!/usr/bin/env bash
# run-agent.sh — run one headless agent attempt on a prepared task; record its patch and metrics.
#
# Usage: run-agent.sh --data FILE --id ID --condition C --run RUN [options]
#   --agent A          claude (default) | codex | mini (mini-swe-agent); codex and mini are best effort
#   --model M          model alias or id (default: the agent's default; pin it for a fair A/B)
#   --seed S           attempt number (default 1). The CLIs expose no sampling seed, so repeated
#                      attempts measure run-to-run variance; S only names the result directory.
#   --max-turns N      claude --max-turns (accepted by Claude Code 2.1 although not listed in --help)
#   --budget-usd X     per-attempt spend cap: claude --max-budget-usd, mini --cost-limit
#   --effort LEVEL     claude --effort (low|medium|high|xhigh|max)
#   --timeout SEC      wall-clock limit per attempt (default 3600)
#   --hints            add the dataset's hints_text to the prompt (SWE-bench "with hints" setting)
#   --isolation MODE   clean (default): --setting-sources project --strict-mcp-config, so user-level
#                      settings, plugins and MCP servers cannot leak into either condition;
#                      bare: --bare (needs ANTHROPIC_API_KEY; plugin hooks may not run); none
#   --unsafe           let the agent run any command: claude --dangerously-skip-permissions, codex
#                      --dangerously-bypass-approvals-and-sandbox, mini --yolo. ONLY in a disposable
#                      container or VM. Without it, claude gets --permission-mode acceptEdits plus the
#                      allow-list in eval/conditions/allowed-tools.txt and every other tool is denied.
#   --force            run again even if a result exists
#   --dry-run          print the prompt and the agent command; do not run the agent
#
# Before each attempt the repo is reset to the prepared state (base commit + setup files), so seeds
# never see each other's work. Prepares the task first if needed. Output, in eval/runs/RUN/C/sSEED/:
#   ID.json (result: model_patch, tokens, cost, turns, duration, tool calls by tool, hook events,
#   exit status), ID.stream.jsonl (raw transcript), ID.stderr.log, ID.prompt.md, ID.patch
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/eval-common.sh
. "$HERE/../lib/eval-common.sh"

data=""; id=""; cond=""; run=""; agent=claude; model=""; seed=1; max_turns=""; budget=""; effort=""
timeout_s=3600; hints=false; isolation=clean; unsafe=false; force=false; dry=false
while (($#)); do
  case "$1" in
    --data) data="$2"; shift 2 ;;
    --id) id="$2"; shift 2 ;;
    --condition) cond="$2"; shift 2 ;;
    --run) run="$2"; shift 2 ;;
    --agent) agent="$2"; shift 2 ;;
    --model) model="$2"; shift 2 ;;
    --seed) seed="$2"; shift 2 ;;
    --max-turns) max_turns="$2"; shift 2 ;;
    --budget-usd) budget="$2"; shift 2 ;;
    --effort) effort="$2"; shift 2 ;;
    --timeout) timeout_s="$2"; shift 2 ;;
    --hints) hints=true; shift ;;
    --isolation) isolation="$2"; shift 2 ;;
    --unsafe) unsafe=true; shift ;;
    --force) force=true; shift ;;
    --dry-run) dry=true; shift ;;
    -h|--help) ev_usage "$0"; exit 0 ;;
    *) aa_die "unknown argument: $1 (see --help)" ;;
  esac
done
[[ -n "$data" && -n "$id" && -n "$cond" && -n "$run" ]] || aa_die "--data, --id, --condition and --run are required"
[[ "$seed" =~ ^[0-9]+$ ]] || aa_die "--seed must be a number"
case "$agent" in claude|codex|mini) ;; *) aa_die "unknown agent '$agent' (claude|codex|mini)" ;; esac
case "$isolation" in clean|bare|none) ;; *) aa_die "unknown isolation '$isolation'" ;; esac
aa_need git jq tar
ev_need_condition "$cond"

result=$(ev_result_file "$run" "$cond" "$seed" "$id")
stem="${result%.json}"
if [[ -f "$result" ]] && ! $force && ! $dry; then
  aa_info "result exists: $result (use --force to rerun)"; printf '%s\n' "$result"; exit 0
fi
mkdir -p "$(dirname "$result")"

dir=$(ev_task_dir "$run" "$cond" "$id")
if [[ ! -f "$dir/prepare.json" ]]; then
  "$HERE/prepare-task.sh" --data "$data" --id "$id" --condition "$cond" --run "$run" >/dev/null
fi
repo="$dir/repo"
base=$(jq -r .base_commit "$dir/prepare.json")

aa_tmpdir tmp
# Task fields the agent may see (never patch / test_patch / FAIL_TO_PASS).
ev_task_json "$data" "$id" | jq -c '{instance_id, repo, base_commit, problem_statement, hints_text}' > "$tmp/task.json"

# ------------------------------------------------------------------ prompt
condmd="$EVAL_HOME/conditions/$cond.md"
[[ -f "$condmd" ]] || : > "$tmp/empty.md"
[[ -f "$condmd" ]] || condmd="$tmp/empty.md"
jq -n -r --slurpfile t "$tmp/task.json" --rawfile tpl "$EVAL_HOME/prompts/task.md" --rawfile cond "$condmd" \
  --arg hints "$hints" '
  def fill($k; $v): split("{{" + $k + "}}") | join($v);
  $t[0] as $task
  | ($cond | split("\n") | map(select(test("^\\s*<!--.*-->\\s*$") | not)) | join("\n")
     | sub("^\\s+"; "") | sub("\\s+$"; "")) as $c
  | ($task.hints_text // "") as $h
  | $tpl
  | fill("REPO"; $task.repo // "") | fill("BASE_COMMIT"; $task.base_commit // "") | fill("INSTANCE_ID"; $task.instance_id // "")
  | fill("HINTS"; (if $hints == "true" and ($h | length) > 0 then "\n<hints>\n" + $h + "\n</hints>\n" else "" end))
  | fill("PROBLEM_STATEMENT"; $task.problem_statement // "")
  | if ($c | length) > 0 then . + "\n" + $c + "\n" else . end' > "$stem.prompt.md"

# ------------------------------------------------------------------ agent command
plugin=$(ev_plugin_dir "$run" "$cond")
cmd=(); agent_version=""
case "$agent" in
  claude)
    command -v claude >/dev/null 2>&1 || aa_die "claude CLI not found (npm i -g @anthropic-ai/claude-code)"
    help=$(claude --help 2>&1 || true)
    has() { printf '%s' "$help" | grep -q -- "$1"; }
    agent_version=$(claude --version 2>/dev/null | head -n 1 || true)
    cmd=(claude -p --output-format stream-json --verbose)
    has --no-session-persistence && cmd+=(--no-session-persistence)
    has --include-hook-events && cmd+=(--include-hook-events)
    case "$isolation" in
      clean) cmd+=(--setting-sources project --strict-mcp-config) ;;
      bare) cmd+=(--bare) ;;
    esac
    [[ -n "$model" ]] && cmd+=(--model "$model")
    [[ -n "$max_turns" ]] && cmd+=(--max-turns "$max_turns")
    if [[ -n "$budget" ]]; then has --max-budget-usd && cmd+=(--max-budget-usd "$budget") || aa_warn "--max-budget-usd not supported by this claude"; fi
    [[ -n "$effort" ]] && cmd+=(--effort "$effort")
    [[ -n "$plugin" ]] && cmd+=(--plugin-dir "$plugin")
    if $unsafe; then
      cmd+=(--dangerously-skip-permissions)
    else
      cmd+=(--permission-mode acceptEdits)
      has --permission-prompts && cmd+=(--permission-prompts none)
      tools=()
      while IFS= read -r t; do [[ -n "$t" && "$t" != \#* ]] && tools+=("$t"); done < "$EVAL_HOME/conditions/allowed-tools.txt"
      ((${#tools[@]})) && cmd+=(--allowedTools "${tools[@]}")
    fi
    ;;
  codex)
    command -v codex >/dev/null 2>&1 || aa_die "codex CLI not found (npm i -g @openai/codex)"
    agent_version=$(codex --version 2>/dev/null | head -n 1 || true)
    cmd=(codex exec --json --skip-git-repo-check)
    [[ -n "$model" ]] && cmd+=(-m "$model")
    if $unsafe; then cmd+=(--dangerously-bypass-approvals-and-sandbox); else cmd+=(--full-auto); fi
    cmd+=(-)   # prompt from stdin
    [[ -z "$plugin" ]] || aa_warn "codex has no plugin/hook mechanism: only the aastack CLI and the condition text apply"
    ;;
  mini)
    command -v mini >/dev/null 2>&1 || aa_die "mini (mini-swe-agent) not found (pip install mini-swe-agent)"
    $unsafe || aa_die "mini asks before every command; unattended runs need --unsafe (its --yolo mode) in a container"
    agent_version=$(mini --version 2>/dev/null | head -n 1 || true)
    mhelp=$(mini --help 2>&1 || true)
    cmd=(mini -y -o "$stem.traj.json" -t "$(cat "$stem.prompt.md")")
    printf '%s' "$mhelp" | grep -q -- '--exit-immediately' && cmd+=(--exit-immediately)
    [[ -n "$model" ]] && cmd+=(-m "$model")
    [[ -n "$budget" ]] && cmd+=(-l "$budget")
    [[ -z "$plugin" ]] || aa_warn "mini has no plugin/hook mechanism: only the aastack CLI and the condition text apply"
    ;;
esac

# Agent environment: plugin bin first on PATH for AAstack conditions; no harness variables.
agent_path="$PATH"
[[ -n "$plugin" && -d "$plugin/bin" ]] && agent_path="$plugin/bin:$PATH"

if $dry; then
  printf 'prompt: %s\n' "$stem.prompt.md"
  printf 'cwd:    %s\n' "$repo"
  printf 'PATH+:  %s\n' "${plugin:+$plugin/bin}"
  printf 'command:'; printf ' %q' "${cmd[@]}"; printf ' < %q\n' "$stem.prompt.md"
  exit 0
fi

# Context files in parent directories would leak into every condition (Claude Code walks up for CLAUDE.md).
d=$(dirname "$repo")
while [[ "$d" != "/" && -n "$d" ]]; do
  for f in CLAUDE.md AGENTS.md .claude/CLAUDE.md; do
    [[ -f "$d/$f" ]] && aa_warn "context file above the task repo: $d/$f (set EVAL_WORK outside this tree)"
  done
  d=$(dirname "$d")
done

# ------------------------------------------------------------------ reset to the prepared state
git -C "$repo" -c advice.detachedHead=false checkout -q -f --detach "$base"
git -C "$repo" clean -q -fdx
[[ -f "$dir/setup.tar" ]] && tar -xf "$dir/setup.tar" -C "$repo"
ev_isolate_history "$repo"

# ------------------------------------------------------------------ run
started=$(aa_now); s0=$(ev_now_s); status=0
aa_info "running $agent on $id ($cond, seed $seed)"
(
  cd "$repo"
  unset AA_HOME AASTACK_HOME EVAL_HOME EVAL_DATA EVAL_WORK EVAL_RUNS
  if [[ -n "$plugin" ]]; then export AA_HOME="$plugin"; fi
  export PATH="$agent_path"
  ev_timeout "$timeout_s" "${cmd[@]}" < "$stem.prompt.md" > "$stem.stream.jsonl" 2> "$stem.stderr.log"
) || status=$?
wall=$(($(ev_now_s) - s0)); finished=$(aa_now)
timed_out=false; [[ "$status" == 124 ]] && timed_out=true

# ------------------------------------------------------------------ patch and metrics
ev_model_patch "$repo" "$base" > "$stem.patch"
case "$agent" in
  claude) jq -R 'fromjson? // empty' "$stem.stream.jsonl" | jq -s -f "$EVAL_HOME/lib/stream-metrics.jq" > "$tmp/metrics.json" \
            || printf '{}' > "$tmp/metrics.json" ;;
  codex)  jq -R 'fromjson? // empty' "$stem.stream.jsonl" | jq -s '
            [ .[] | select(.type == "turn.completed") | .usage // {} ] as $u
            | [ .[] | select(.type == "item.completed") | .item.type // .item.item_type // "?" ] as $items
            | {num_turns: ($u | length),
               usage: {input_tokens: ($u | map(.input_tokens // 0) | add // 0), output_tokens: ($u | map(.output_tokens // 0) | add // 0),
                       cache_read_input_tokens: ($u | map(.cached_input_tokens // 0) | add // 0), cache_creation_input_tokens: 0},
               cost_usd: null,
               tool_calls: ($items | group_by(.) | map({key: .[0], value: length}) | from_entries),
               tool_calls_total: ($items | map(select(. != "agent_message" and . != "reasoning")) | length)}' > "$tmp/metrics.json" \
            || printf '{}' > "$tmp/metrics.json" ;;
  mini)   if [[ -f "$stem.traj.json" ]]; then
            jq '{cost_usd: (.info.model_stats.instance_cost // null), num_turns: (.info.model_stats.api_calls // null),
                 result_subtype: (.info.exit_status // null), usage: null,
                 tool_calls_total: ([.messages[]? | select(.role == "assistant")] | length), tool_calls: {}}' \
              "$stem.traj.json" > "$tmp/metrics.json" || printf '{}' > "$tmp/metrics.json"
          else printf '{}' > "$tmp/metrics.json"; fi ;;
esac

jq -n --slurpfile t "$tmp/task.json" --slurpfile prep "$dir/prepare.json" --slurpfile m "$tmp/metrics.json" \
  --rawfile patch "$stem.patch" --arg cond "$cond" --argjson seed "$seed" --arg run "$run" --arg agent "$agent" \
  --arg model "$model" --arg started "$started" --arg finished "$finished" --argjson wall "$wall" \
  --argjson status "$status" --argjson timed_out "$timed_out" --arg agent_version "$agent_version" \
  --arg isolation "$isolation" --argjson unsafe "$unsafe" --arg plugin "$plugin" --argjson timeout "$timeout_s" \
  --arg max_turns "$max_turns" --arg budget "$budget" --argjson hints "$hints" --arg ev "$EVAL_VERSION" \
  --arg rev "$(aa_rev "$AASTACK_HOME")" '
  ($patch | split("\n")) as $lines
  | {format: "aastack.eval-result/v1",
     instance_id: $t[0].instance_id, repo: $t[0].repo, base_commit: $t[0].base_commit,
     condition: $cond, seed: $seed, run: $run, agent: $agent, model: (if $model == "" then null else $model end),
     started_at: $started, finished_at: $finished, wall_seconds: $wall, exit_status: $status, timed_out: $timed_out,
     model_patch: $patch,
     patch_stats: {files: [$lines[] | select(startswith("diff --git ")) | sub("^diff --git a/.* b/"; "")],
                   added: [$lines[] | select(startswith("+") and (startswith("+++") | not))] | length,
                   removed: [$lines[] | select(startswith("-") and (startswith("---") | not))] | length},
     setup: {ok: $prep[0].setup_ok, seconds: $prep[0].setup_seconds, steps: $prep[0].steps},
     metrics: $m[0],
     harness: {eval_version: $ev, aastack_rev: $rev, agent_version: $agent_version, isolation: $isolation,
               unsafe: $unsafe, plugin_dir: (if $plugin == "" then null else $plugin end), timeout_seconds: $timeout,
               max_turns: (if $max_turns == "" then null else ($max_turns | tonumber) end),
               budget_usd: (if $budget == "" then null else ($budget | tonumber) end), hints: $hints}}' > "$result.tmp"
mv "$result.tmp" "$result"
if [[ "$status" == 0 ]]; then aa_ok "done: $result"; else aa_warn "agent exited with $status: $result"; fi
printf '%s\n' "$result"
