#!/usr/bin/env bash
# score-images.sh — score SWE-bench-style predictions in each task's prebuilt docker image.
#
# Usage: score-images.sh --data FILE (--predictions FILE | --gold) [options]
#   --data FILE         dataset JSONL with docker_image (or image_name), base_commit, test_patch,
#                       FAIL_TO_PASS, PASS_TO_PASS and install_config.test_cmd (SWE-rebench,
#                       SWE-bench-Live). Datasets without a test command are not supported here:
#                       use evaluate.sh (the SWE-bench harness) for those.
#   --predictions FILE  SWE-bench predictions JSONL ({instance_id, model_patch, ...})
#   --gold              score the dataset's own patch (validates the images and this scorer)
#   --ids FILE          only these instance ids (one per line)
#   --out FILE          report JSON (default: stdout); evaluate.sh --import-report reads it
#   --logs DIR          keep each instance's test log as DIR/<id>.log
#   --timeout SEC       per-instance test timeout (default 1800)
#   --keep-images       do not remove each image after scoring it (default: remove, to save disk)
#   --network MODE      docker network for the tests (default: bridge, like the SWE-bench harness;
#                       some suites download data). `none` isolates the run. HTTP(S)_PROXY and
#                       NO_PROXY are passed through when set.
#
# Per instance: start the image, apply the model patch in /testbed, restore the
# files the test patch touches to base_commit, apply the test patch, run the task's test command in
# the image's environment, and parse the pytest -rA summary. Resolved means every FAIL_TO_PASS and
# every PASS_TO_PASS test passed. Only the pytest log format (log_parser parse_log_pytest) is parsed;
# other formats are reported as errors.
#
# Report: {resolved_ids, unresolved_ids, empty_patch_ids, error_ids, per_instance: {id: {...}}}.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/eval-common.sh
. "$HERE/../lib/eval-common.sh"

data=""; preds=""; gold=false; ids=""; out=""; logs=""; tmo=1800; keep=false; net=bridge
while (($#)); do
  case "$1" in
    --data) data="$2"; shift 2 ;;
    --predictions) preds="$2"; shift 2 ;;
    --gold) gold=true; shift ;;
    --ids) ids="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    --logs) logs="$2"; shift 2 ;;
    --timeout) tmo="$2"; shift 2 ;;
    --keep-images) keep=true; shift ;;
    --network) net="$2"; shift 2 ;;
    -h|--help) ev_usage "$0"; exit 0 ;;
    *) aa_die "unknown option: $1" ;;
  esac
done
[[ -f "$data" ]] || aa_die "--data FILE is required"
$gold || [[ -f "$preds" ]] || aa_die "--predictions FILE or --gold is required"
aa_need docker jq
docker info >/dev/null 2>&1 || aa_die "docker is not running"
[[ -n "$logs" ]] && mkdir -p "$logs"
aa_tmpdir tmp
proxy_env=()
for v in HTTP_PROXY HTTPS_PROXY NO_PROXY http_proxy https_proxy no_proxy; do
  [[ -n "${!v}" ]] && proxy_env+=(-e "$v=${!v}")
done

# The instances to score, with their patch: {id, image, base, test_patch, test_cmd, parser, f2p, p2p, patch}.
if $gold; then
  jq -c '{id: .instance_id, patch: .patch}' "$data" > "$tmp/patches.jsonl"
else
  jq -c '{id: .instance_id, patch: (.model_patch // "")}' "$preds" > "$tmp/patches.jsonl"
fi
jq -c -n --slurpfile p "$tmp/patches.jsonl" '
  ($p | map({key: .id, value: .patch}) | from_entries) as $pm
  | inputs | select($pm[.instance_id] != null)
  | {id: .instance_id, image: (.docker_image // .image_name // ""), base: .base_commit,
     test_patch: (.test_patch // ""), test_cmd: (.install_config.test_cmd // ""),
     parser: (.install_config.log_parser // "parse_log_pytest"),
     f2p: (.FAIL_TO_PASS | if type == "string" then fromjson else . end),
     p2p: (.PASS_TO_PASS | if type == "string" then fromjson else . end),
     patch: $pm[.instance_id]}' "$data" > "$tmp/tasks.jsonl"
if [[ -n "$ids" ]]; then
  jq -c --rawfile ids "$ids" '($ids | split("\n") | map(select(length > 0))) as $k | select(.id as $i | $k | index($i))' \
    "$tmp/tasks.jsonl" > "$tmp/t2.jsonl" && mv "$tmp/t2.jsonl" "$tmp/tasks.jsonl"
fi
n=$(wc -l < "$tmp/tasks.jsonl" | tr -d ' ')
((n > 0)) || aa_die "no instances to score (check --data, --predictions and --ids)"
aa_info "scoring $n instance(s)"

# Inside the container: apply, reset test files, apply tests, run the test command.
cat > "$tmp/run-in-container.sh" <<'EOS'
#!/bin/bash
cd /testbed || exit 90
git config --global --add safe.directory /testbed >/dev/null 2>&1
git status --porcelain | grep -q . && { git stash -u >/dev/null 2>&1 || true; }
if [ -s /aa/model.patch ]; then
  git apply --verbose --reject /aa/model.patch >/aa/apply.log 2>&1 \
    || patch --batch --fuzz=5 -p1 -i /aa/model.patch >>/aa/apply.log 2>&1 || exit 91
fi
files=$(grep -E '^diff --git ' /aa/test.patch | sed -e 's|^diff --git a/||' -e 's| b/.*||' | sort -u)
for f in $files; do
  if git cat-file -e "$BASE:$f" 2>/dev/null; then git checkout -q "$BASE" -- "$f"; else rm -f "$f"; fi
done
git apply --verbose /aa/test.patch >>/aa/apply.log 2>&1 || exit 92
if [ -f /opt/conda/etc/profile.d/conda.sh ]; then . /opt/conda/etc/profile.d/conda.sh; conda activate testbed >/dev/null 2>&1; fi
# The image already holds the environment: `uv run` must use it as is, not try to sync it (with the
# network off a sync fails before any test runs).
export UV_NO_SYNC=1 UV_OFFLINE=1
echo ">>>>> START TEST"
eval "$TEST_CMD"
echo ">>>>> END TEST rc=$?"
EOS

# pytest -rA summary lines: "PASSED id", "FAILED id - message", "ERROR id - message", "XFAIL id", ...
parse_pytest() {
  awk '
    /^>>>>> START TEST/ { on = 1; next }
    # As parse_log_pytest in SWE-bench, with which the test lists of the tasks were made: the test id is the
    # second whitespace-separated word (FAILED lines first lose " - "), so "id - reason" works too.
    on && /^(PASSED|FAILED|ERROR|XFAIL|SKIPPED)/ {
      line = $0; if (line ~ /^FAILED/) gsub(/ - /, " ", line)
      n = split(line, w, /[ \t]+/); if (n > 1) print w[1] "\t" w[2]
    }' "$1"
}

: > "$tmp/results.jsonl"
i=0
while IFS= read -r task; do
  i=$((i + 1))
  id=$(jq -r .id <<< "$task"); image=$(jq -r .image <<< "$task")
  d="$tmp/i$i"; mkdir -p "$d"
  jq -r .patch <<< "$task" > "$d/model.patch"; jq -r .test_patch <<< "$task" > "$d/test.patch"
  cp "$tmp/run-in-container.sh" "$d/run.sh"
  status=""; detail=""
  if [[ ! -s "$d/model.patch" ]] || ! grep -q '[^[:space:]]' "$d/model.patch"; then status=empty_patch
  elif [[ -z "$image" || "$(jq -r .test_cmd <<< "$task")" == "" ]]; then status=error; detail="no docker_image or test_cmd in the dataset"
  elif [[ "$(jq -r .parser <<< "$task")" != parse_log_pytest ]]; then status=error; detail="log parser $(jq -r .parser <<< "$task") is not supported"
  fi
  if [[ -z "$status" ]]; then
    docker image inspect "$image" >/dev/null 2>&1 || docker pull -q "$image" >/dev/null 2>&1 \
      || { status=error; detail="cannot pull $image"; }
  fi
  if [[ -z "$status" ]]; then
    st=0
    ev_timeout "$tmo" docker run --rm --network "$net" ${proxy_env[@]+"${proxy_env[@]}"} -v "$d:/aa" \
      -e BASE="$(jq -r .base <<< "$task")" -e TEST_CMD="$(jq -r .test_cmd <<< "$task")" \
      --entrypoint /bin/bash "$image" /aa/run.sh > "$d/test.log" 2>&1 || st=$?
    [[ -n "$logs" ]] && { cat "$d/apply.log" "$d/test.log" 2>/dev/null > "$logs/$(ev_slug "$id").log" || true; }
    case "$st" in
      91) status=error; detail="model patch does not apply" ;;
      92) status=error; detail="test patch does not apply after the model patch" ;;
      90) status=error; detail="no /testbed in the image" ;;
      124|137) status=unresolved; detail="timed out after ${tmo}s" ;;
    esac
    if [[ -z "$status" ]]; then
      parse_pytest "$d/test.log" > "$d/st.tsv"
      if [[ ! -s "$d/st.tsv" ]]; then status=error; detail="no pytest summary in the log (rc $st)"
      else
        status=$(jq -r -n --rawfile st "$d/st.tsv" --argjson t "$task" '
          ($st | split("\n") | map(select(length > 0) | split("\t") | {key: .[1], value: .[0]}) | from_entries) as $s
          | def ok($x): ($s[$x] // "") | IN("PASSED", "XFAIL");
          if all($t.f2p[]; ok(.)) and all($t.p2p[]; ok(.)) then "resolved" else "unresolved" end')
        detail=$(jq -r -n --rawfile st "$d/st.tsv" --argjson t "$task" '
          ($st | split("\n") | map(select(length > 0) | split("\t") | {key: .[1], value: .[0]}) | from_entries) as $s
          | "f2p \([$t.f2p[] | select(($s[.] // "") | IN("PASSED","XFAIL"))] | length)/\($t.f2p | length), p2p \([$t.p2p[] | select(($s[.] // "") | IN("PASSED","XFAIL"))] | length)/\($t.p2p | length)"')
      fi
    fi
    $keep || docker image rm -f "$image" >/dev/null 2>&1 || true
  fi
  aa_info "[$i/$n] $id: $status${detail:+ ($detail)}"
  jq -c -n --arg id "$id" --arg s "$status" --arg d "$detail" '{id: $id, status: $s, detail: $d}' >> "$tmp/results.jsonl"
done < "$tmp/tasks.jsonl"

report=$(jq -s '{
    resolved_ids: [.[] | select(.status == "resolved") | .id],
    unresolved_ids: [.[] | select(.status == "unresolved") | .id],
    empty_patch_ids: [.[] | select(.status == "empty_patch") | .id],
    error_ids: [.[] | select(.status == "error") | .id],
    per_instance: (map({key: .id, value: {status, detail}}) | from_entries)}' "$tmp/results.jsonl")
if [[ -n "$out" ]]; then printf '%s\n' "$report" > "$out"; aa_ok "wrote $out"; else printf '%s\n' "$report"; fi
