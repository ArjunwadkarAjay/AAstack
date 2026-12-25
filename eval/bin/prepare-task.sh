#!/usr/bin/env bash
# prepare-task.sh — clone one benchmark task at its base commit and apply an experimental condition.
#
# Usage: prepare-task.sh --data FILE --id ID --condition C --run RUN [options]
#   --data FILE        dataset JSONL (from fetch-dataset.sh)
#   --id ID            instance_id
#   --condition C      a condition from eval/conditions/conditions.tsv (baseline, aastack, ...)
#   --run RUN          run name; work dir is $EVAL_WORK/RUN/C/ID (default EVAL_WORK=eval/work)
#   --full-clone       all history up to base_commit (default: its last EVAL_CLONE_DEPTH=500 commits)
#   --force            delete and re-prepare an existing work dir
#   --print-dir        print the work dir and exit
#
# base_commit is fetched by commit id, so the repository's future (where the gold fix lives) is never
# downloaded; the repo ends up on a detached HEAD at base_commit with no remote, tags, branches or
# reflog. Setup steps of the condition:
#   rules -> skills/aa-structure/scripts/sg-init.sh --all     graph -> skills/aa-graph/scripts/graph-build.sh
#   docs  -> skills/aa-docs/scripts/docs-init.sh
# Files the setup creates are listed in .git/info/exclude (git status stays clean and they never enter
# model_patch) and saved in setup.tar so run-agent.sh can restore them; tracked files the setup touched
# (e.g. .gitignore) are restored. The benchmark's test_patch is never applied and test files are not
# touched. Writes prepare.json with per-step status and timings, and prints the work dir.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/eval-common.sh
. "$HERE/../lib/eval-common.sh"

data=""; id=""; cond=""; run=""; full=""; force=false; print_dir=false
while (($#)); do
  case "$1" in
    --data) data="$2"; shift 2 ;;
    --id) id="$2"; shift 2 ;;
    --condition) cond="$2"; shift 2 ;;
    --run) run="$2"; shift 2 ;;
    --full-clone) full=full; shift ;;
    --force) force=true; shift ;;
    --print-dir) print_dir=true; shift ;;
    -h|--help) ev_usage "$0"; exit 0 ;;
    *) aa_die "unknown argument: $1 (see --help)" ;;
  esac
done
[[ -n "$data" && -n "$id" && -n "$cond" && -n "$run" ]] || aa_die "--data, --id, --condition and --run are required"
aa_need git jq tar
ev_need_condition "$cond"
dir=$(ev_task_dir "$run" "$cond" "$id")
if $print_dir; then printf '%s\n' "$dir"; exit 0; fi

if [[ -f "$dir/prepare.json" ]] && ! $force; then
  aa_info "already prepared: $dir"
  printf '%s\n' "$dir"; exit 0
fi
if [[ -e "$dir" ]]; then
  $force || aa_die "incomplete work dir $dir (rerun with --force)"
  rm -rf "$dir"
fi
mkdir -p "$dir"

task=$(ev_task_json "$data" "$id")
repo_slug=$(printf '%s' "$task" | jq -r '.repo // empty')
base=$(printf '%s' "$task" | jq -r '.base_commit // empty')
[[ -n "$repo_slug" && -n "$base" ]] || aa_die "instance $id has no repo/base_commit"
repo="$dir/repo"

t0=$(ev_now_s)
aa_info "cloning $repo_slug at ${base:0:12} -> $repo"
ev_clone_at "$repo_slug" "$base" "$repo" "$full" > "$dir/clone.log" 2>&1 \
  || { cat "$dir/clone.log" >&2; aa_die "clone/checkout failed for $repo_slug@$base"; }
t1=$(ev_now_s)

# ------------------------------------------------------------------ condition setup
setup=$(ev_condition_field "$cond" setup)
steps_json="[]"
setup_ok=true
add_step() { # name status seconds
  steps_json=$(printf '%s' "$steps_json" | jq -c --arg n "$1" --arg s "$2" --argjson t "$3" '. + [{step: $n, status: $s, seconds: $t}]')
  [[ "$2" == ok ]] || setup_ok=false
}
run_step() { # name script args...
  local name="$1" script="$2" s0 st=ok; shift 2
  if [[ ! -f "$script" ]]; then
    aa_warn "setup step '$name': $script not found (skipped)"
    add_step "$name" missing 0; return 0
  fi
  s0=$(ev_now_s)
  (cd "$repo" && bash "$script" "$@") > "$dir/setup-$name.log" 2>&1 || st=failed
  [[ "$st" == ok ]] || aa_warn "setup step '$name' failed (see $dir/setup-$name.log)"
  add_step "$name" "$st" $(($(ev_now_s) - s0))
}
for step in $(printf '%s' "$setup" | tr ',' ' '); do
  case "$step" in
    -) ;;
    rules) run_step rules "$AASTACK_HOME/skills/aa-structure/scripts/sg-init.sh" --all ;;
    graph) mkdir -p "$repo/.aastack/out"
           run_step graph "$AASTACK_HOME/skills/aa-graph/scripts/graph-build.sh" "$repo" --out "$repo/.aastack/out/graph.json" --quiet ;;
    docs) run_step docs "$AASTACK_HOME/skills/aa-docs/scripts/docs-init.sh" ;;
    *) aa_warn "unknown setup step '$step' in conditions.tsv"; add_step "$step" unknown 0 ;;
  esac
done
t2=$(ev_now_s)

# ------------------------------------------------------------------ hide setup files from git
exclude="$(git -C "$repo" rev-parse --git-path info/exclude)"
[[ "$exclude" == /* ]] || exclude="$repo/$exclude"
mkdir -p "$(dirname "$exclude")"
restored=()
: > "$dir/setup-paths.txt"
git -C "$repo" -c core.quotepath=false status --porcelain --untracked-files=all > "$dir/status-after-setup.txt"
while IFS= read -r line; do
  [[ -n "$line" ]] || continue
  code="${line:0:2}"; path="${line:3}"
  path="${path#\"}"; path="${path%\"}"
  case "$code" in
    '??')
      case "$path" in .aastack/*) continue ;; esac   # covered by the directory entry below
      printf '%s\n' "$path" >> "$dir/setup-paths.txt" ;;
    *)
      # A tracked file changed by the setup (e.g. sg-init appending to .gitignore): restore it.
      git -C "$repo" checkout -q -- "$path" 2>/dev/null && restored+=("$path") ;;
  esac
done < "$dir/status-after-setup.txt"
if [[ -d "$repo/.aastack" ]]; then printf '.aastack\n' >> "$dir/setup-paths.txt"; fi
{
  printf '\n# aastack eval: files created by the "%s" condition setup\n' "$cond"
  while IFS= read -r p; do
    [[ -n "$p" ]] || continue
    printf '/%s\n' "$(printf '%s' "$p" | sed -e 's/[][*?\\]/\\&/g')"
  done < "$dir/setup-paths.txt"
} >> "$exclude"
dirty=$(git -C "$repo" status --porcelain --untracked-files=all)
[[ -z "$dirty" ]] || aa_warn "work tree not clean after setup: $(printf '%s' "$dirty" | head -n 3 | tr '\n' ' ')"

# Snapshot of the setup files, restored before every attempt.
if [[ -s "$dir/setup-paths.txt" ]]; then
  (cd "$repo" && tr '\n' '\0' < "$dir/setup-paths.txt" | xargs -0 tar -cf "$dir/setup.tar")
fi

restored_json=$(printf '%s\n' ${restored[@]+"${restored[@]}"} | jq -R -s -c 'split("\n") | map(select(length > 0))')
dirty_json=$(printf '%s\n' "$dirty" | jq -R -s -c 'split("\n") | map(select(length > 0))')
npaths=$(grep -c . "$dir/setup-paths.txt" || true)
jq -n --arg id "$id" --arg repo "$repo_slug" --arg base "$base" --arg cond "$cond" --arg run "$run" \
  --arg setup "$setup" --argjson steps "$steps_json" --argjson ok "$setup_ok" \
  --argjson clone_s $((t1 - t0)) --argjson setup_s $((t2 - t1)) \
  --argjson restored "$restored_json" --argjson dirty "$dirty_json" \
  --arg at "$(aa_now)" --arg rev "$(aa_rev "$AASTACK_HOME")" --arg full "${full:-depth ${EVAL_CLONE_DEPTH:-500}}" \
  --argjson npaths "${npaths:-0}" \
  '{format: "aastack.eval-prepare/v1", instance_id: $id, repo: $repo, base_commit: $base, condition: $cond, run: $run,
    setup: $setup, steps: $steps, setup_ok: $ok, clone_seconds: $clone_s, setup_seconds: $setup_s,
    clone: $full, setup_paths: $npaths, restored_tracked_files: $restored, dirty_after_setup: $dirty,
    prepared_at: $at, aastack_rev: $rev}' > "$dir/prepare.json"
aa_ok "prepared $id ($cond) in $((t2 - t0))s"
printf '%s\n' "$dir"
