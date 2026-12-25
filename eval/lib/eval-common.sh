#!/usr/bin/env bash
# eval-common.sh — shared helpers for the AAstack evaluation harness (eval/bin, eval/aspects).
# Source it with:
#   . "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../lib/eval-common.sh"
#
# Environment overrides:
#   EVAL_DATA   datasets              (default eval/data)
#   EVAL_WORK   prepared task repos   (default eval/work; put it OUTSIDE the AAstack checkout for real
#               runs, so the agent cannot walk up into eval/data or pick up parent CLAUDE.md files)
#   EVAL_RUNS   agent results         (default eval/runs)
#   EVAL_REPO_URL_TEMPLATE  clone URL, {repo} {owner} {name} are substituted
#               (default https://github.com/{repo}.git; e.g. file:///mirrors/{owner}__{name}.git)

# shellcheck disable=SC2034  # variables are used by the scripts that source this file
EVAL_HOME="${EVAL_HOME:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
AASTACK_HOME="${AASTACK_HOME:-$(cd "$EVAL_HOME/.." && pwd)}"
# shellcheck source=../../lib/common.sh
. "$AASTACK_HOME/lib/common.sh"

EVAL_VERSION="0.1.0"
EVAL_DATA="${EVAL_DATA:-$EVAL_HOME/data}"
EVAL_WORK="${EVAL_WORK:-$EVAL_HOME/work}"
EVAL_RUNS="${EVAL_RUNS:-$EVAL_HOME/runs}"
EVAL_CONDITIONS_TSV="$EVAL_HOME/conditions/conditions.tsv"

# Print the comment block at the top of a script (after the shebang) as its help text.
ev_usage() {
  awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$1"
}

# Known condition names, one per line.
ev_conditions() { awk -F'\t' '!/^#/ && NF >= 4 { print $1 }' "$EVAL_CONDITIONS_TSV"; }

# ev_condition_field CONDITION FIELD — FIELD is skills | hook | setup | description.
ev_condition_field() {
  awk -F'\t' -v c="$1" -v f="$2" '
    !/^#/ && $1 == c { i = (f == "skills") ? 2 : (f == "hook") ? 3 : (f == "setup") ? 4 : 5; print $i; found = 1; exit }
    END { if (!found) exit 1 }' "$EVAL_CONDITIONS_TSV"
}

ev_condition_valid() { ev_condition_field "$1" hook >/dev/null 2>&1; }

# Fail unless the condition exists.
ev_need_condition() {
  ev_condition_valid "$1" || aa_die "unknown condition '$1' (known: $(ev_conditions | tr '\n' ' '))"
}

# Print one dataset instance (compact JSON) or fail. Usage: ev_task_json FILE ID
ev_task_json() {
  [[ -f "$1" ]] || aa_die "dataset not found: $1"
  local line
  line=$(jq -c --arg id "$2" 'select(.instance_id == $id)' "$1" | head -n 1)
  [[ -n "$line" ]] || aa_die "instance '$2' not found in $1"
  printf '%s\n' "$line"
}

# Clone URL for "owner/name".
ev_repo_url() {
  local repo="$1" tpl="${EVAL_REPO_URL_TEMPLATE:-}" owner name
  # (a literal default inside ${VAR:-...} would end at the "}" of {repo})
  [[ -n "$tpl" ]] || tpl='https://github.com/{repo}.git'
  owner="${repo%%/*}"; name="${repo#*/}"
  tpl="${tpl//\{repo\}/$repo}"; tpl="${tpl//\{owner\}/$owner}"; tpl="${tpl//\{name\}/$name}"
  printf '%s\n' "$tpl"
}

# File-name safe version of a string.
ev_slug() { printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '_'; }

# Run a command with a wall-clock limit (exit 124 on timeout). Usage: ev_timeout SECONDS cmd...
ev_timeout() {
  local secs="$1"; shift
  if [[ -z "$secs" || "$secs" == 0 ]]; then "$@"; return; fi
  if command -v timeout >/dev/null 2>&1; then timeout "$secs" "$@"; return; fi
  if command -v gtimeout >/dev/null 2>&1; then gtimeout "$secs" "$@"; return; fi
  if command -v perl >/dev/null 2>&1; then
    perl -e '$t = shift; $pid = fork; if (!$pid) { exec @ARGV; exit 127 }
             $SIG{ALRM} = sub { kill "TERM", $pid; sleep 5; kill "KILL", $pid; exit 124 }; alarm $t;
             waitpid $pid, 0; exit($? >> 8)' "$secs" "$@"
    return
  fi
  aa_warn "no timeout/gtimeout/perl: running without a time limit"
  "$@"
}

# Clone REPO ("owner/name") at BASE into DEST without its future: BASE is fetched by commit id, so no
# later commit (the gold fix lives there) is ever downloaded, with the last EVAL_CLONE_DEPTH commits
# of history (default 500; "full" = all history up to BASE). Servers that refuse fetches by id get a
# full fetch whose later objects are then pruned. Ends on a detached HEAD at BASE with no remote,
# tags, branches or reflog. Usage: ev_clone_at REPO BASE DEST [full]
ev_clone_at() {
  local repo="$1" base="$2" dest="$3" full="${4:-}" url depth=()
  url=$(ev_repo_url "$repo")
  [[ "$full" == full ]] || depth=(--depth "${EVAL_CLONE_DEPTH:-500}")
  mkdir -p "$dest"
  git -C "$dest" init -q . || return 1
  git -C "$dest" remote remove origin 2>/dev/null || true   # left over from an interrupted clone
  git -C "$dest" remote add origin "$url" || return 1
  if git -C "$dest" fetch -q --no-tags ${depth[@]+"${depth[@]}"} origin "$base" 2>/dev/null; then
    git -C "$dest" -c advice.detachedHead=false checkout -q --detach FETCH_HEAD || return 1
    ev_isolate_history "$dest"
  else
    git -C "$dest" fetch -q --no-tags origin '+refs/heads/*:refs/remotes/origin/*' || return 1
    git -C "$dest" -c advice.detachedHead=false checkout -q --detach "$base" || return 1
    ev_isolate_history "$dest"
    git -C "$dest" gc -q --prune=now 2>/dev/null || true
  fi
}

# Remove every ref and record that could reveal commits after HEAD, and loose unreachable objects
# (an earlier attempt's commits). Usage: ev_isolate_history DIR
ev_isolate_history() {
  local dest="$1" ref
  git -C "$dest" remote remove origin 2>/dev/null || true
  git -C "$dest" for-each-ref --format='%(refname)' | while IFS= read -r ref; do
    git -C "$dest" update-ref -d "$ref" 2>/dev/null || true
  done
  rm -f "$dest/.git/FETCH_HEAD" "$dest/.git/ORIG_HEAD"
  git -C "$dest" reflog expire --expire=now --all 2>/dev/null || true
  git -C "$dest" prune --expire=now 2>/dev/null || true
}

# The diff of the working tree (tracked + untracked, honouring .gitignore and .git/info/exclude)
# against BASE, excluding .aastack/. Prints the patch. Usage: ev_model_patch REPO BASE
ev_model_patch() {
  local repo="$1" base="$2" idx gitidx
  gitidx=$(git -C "$repo" rev-parse --git-path index)
  [[ "$gitidx" == /* ]] || gitidx="$repo/$gitidx"
  idx=$(mktemp "${TMPDIR:-/tmp}/aastack-eval-index.XXXXXX")
  cp "$gitidx" "$idx" 2>/dev/null || : > "$idx"
  GIT_INDEX_FILE="$idx" git -C "$repo" add -A -- . ':(exclude).aastack' >/dev/null 2>&1 || true
  GIT_INDEX_FILE="$idx" git -C "$repo" -c diff.noprefix=false -c diff.mnemonicprefix=false -c core.quotepath=false \
    diff --cached --no-color --no-ext-diff --no-renames --src-prefix=a/ --dst-prefix=b/ "$base" -- . ':(exclude).aastack' \
    || true
  rm -f "$idx"
}

# Build (once per run) the plugin directory a condition may load: only the skills it lists,
# hooks only when the condition has the hook. Prints the directory, or nothing for "-".
# Usage: ev_plugin_dir RUN CONDITION
ev_plugin_dir() {
  local run="$1" cond="$2" skills hook dest s
  skills=$(ev_condition_field "$cond" skills)
  hook=$(ev_condition_field "$cond" hook)
  [[ "$skills" == "-" || -z "$skills" ]] && return 0
  dest="$EVAL_WORK/$run/_plugins/$cond"
  mkdir -p "$(dirname "$dest")"
  # mkdir is atomic: the job that creates the directory builds it, parallel jobs wait for .ready.
  if mkdir "$dest" 2>/dev/null; then
    mkdir -p "$dest/skills"
    if [[ -d "$AASTACK_HOME/.claude-plugin" ]]; then cp -R "$AASTACK_HOME/.claude-plugin" "$dest/"
    else aa_warn "no .claude-plugin/ in $AASTACK_HOME: the agent may not load $dest as a plugin"; fi
    cp -R "$AASTACK_HOME/lib" "$dest/"
    if [[ -d "$AASTACK_HOME/bin" ]]; then cp -R "$AASTACK_HOME/bin" "$dest/"; fi
    if [[ "$hook" == yes && -d "$AASTACK_HOME/hooks" ]]; then cp -R "$AASTACK_HOME/hooks" "$dest/"; fi
    # Only the listed skills are copied, and never eval/ (it holds gold patches).
    for s in $(printf '%s' "$skills" | tr ',' ' '); do
      if [[ -d "$AASTACK_HOME/skills/$s" ]]; then cp -R "$AASTACK_HOME/skills/$s" "$dest/skills/"
      else aa_warn "skill $s not found; condition $cond runs without it"; fi
    done
    touch "$dest/.ready"
  else
    local waited=0
    while [[ ! -f "$dest/.ready" && $waited -lt 300 ]]; do sleep 1; waited=$((waited + 1)); done
    [[ -f "$dest/.ready" ]] || aa_die "plugin directory $dest is incomplete (remove it and retry)"
  fi
  printf '%s\n' "$dest"
}

# Per-task working area (holds repo/, prepare.json, setup.tar). Usage: ev_task_dir RUN CONDITION ID
ev_task_dir() { printf '%s/%s/%s/%s\n' "$EVAL_WORK" "$1" "$2" "$(ev_slug "$3")"; }

# Result file of one attempt. Usage: ev_result_file RUN CONDITION SEED ID
ev_result_file() { printf '%s/%s/%s/s%s/%s.json\n' "$EVAL_RUNS" "$1" "$2" "$3" "$(ev_slug "$4")"; }

# "owner__name-123" -> "owner/name" (SWE-bench instance id convention).
ev_repo_of_id() { printf '%s\n' "$1" | sed -e 's/-[0-9][0-9]*$//' -e 's/__/\//'; }

# Integer seconds since the epoch.
ev_now_s() { date +%s; }
