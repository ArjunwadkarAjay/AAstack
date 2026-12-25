#!/usr/bin/env bash
# make-pilot-set.sh — draw a reproducible task sample and keep only tasks whose gold patch passes.
#
# Usage: make-pilot-set.sh --n N --seed S --out FILE [--after DATE] [--network MODE] DATA.jsonl...
#   DATA.jsonl...     candidate pools (e.g. eval/data/rebench-2026_0*.jsonl); duplicates are dropped
#   --n N             tasks to keep (default 50)
#   --seed S          sample order = sha256("S:instance_id"), so the same seed gives the same order
#   --after DATE      only tasks created on or after DATE (YYYY-MM-DD), e.g. the model's training cutoff
#   --network MODE    network for the gold check (default none: tasks that need the network are skipped,
#                     so the pilot does not depend on outside services)
#   --out FILE        the kept tasks (JSONL); FILE.validation.json records every task checked
#
# Walks the candidates in sample order and scores each gold patch with score-images.sh until N tasks
# pass. A task that fails with its own gold patch (broken image, flaky or network-bound tests) can only
# add noise to an A/B comparison, so it is dropped and the drop is recorded.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/eval-common.sh
. "$HERE/../lib/eval-common.sh"

n=50; seed=1; out=""; after=""; net=none; pools=()
while (($#)); do
  case "$1" in
    --n) n="$2"; shift 2 ;;
    --seed) seed="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    --after) after="$2"; shift 2 ;;
    --network) net="$2"; shift 2 ;;
    -h|--help) ev_usage "$0"; exit 0 ;;
    -*) aa_die "unknown option: $1" ;;
    *) pools+=("$1"); shift ;;
  esac
done
[[ -n "$out" ]] || aa_die "--out FILE is required"
((${#pools[@]} > 0)) || aa_die "give at least one dataset file"
aa_need jq docker
command -v sha256sum >/dev/null 2>&1 && sha=(sha256sum) || sha=(shasum -a 256)
aa_tmpdir tmp

jq -c --arg after "$after" 'select($after == "" or (.created_at // "")[0:10] >= $after)' "${pools[@]}" \
  | jq -s -c 'unique_by(.instance_id)[]' > "$tmp/pool.jsonl"
total=$(wc -l < "$tmp/pool.jsonl" | tr -d ' ')
((total > 0)) || aa_die "no candidate tasks${after:+ created on or after $after}"
jq -r .instance_id "$tmp/pool.jsonl" | while IFS= read -r id; do
  printf '%s\t%s\n' "$(printf '%s:%s' "$seed" "$id" | "${sha[@]}" | cut -c1-16)" "$id"
done | LC_ALL=C sort | cut -f2 > "$tmp/order.txt"
aa_info "$total candidate task(s); keeping the first $n whose gold patch passes (seed $seed, network $net)"

: > "$out"; : > "$tmp/checked.jsonl"; kept=0
while IFS= read -r id; do
  ((kept >= n)) && break
  printf '%s\n' "$id" > "$tmp/id.txt"
  "$HERE/score-images.sh" --data "$tmp/pool.jsonl" --gold --ids "$tmp/id.txt" --network "$net" \
    --out "$tmp/r.json" 2>/dev/null || true
  st=$(jq -r --arg id "$id" '.per_instance[$id].status // "error"' "$tmp/r.json" 2>/dev/null || echo error)
  dt=$(jq -r --arg id "$id" '.per_instance[$id].detail // ""' "$tmp/r.json" 2>/dev/null || true)
  jq -c -n --arg id "$id" --arg s "$st" --arg d "$dt" '{instance_id: $id, gold: $s, detail: $d}' >> "$tmp/checked.jsonl"
  if [[ "$st" == resolved ]]; then
    jq -c --arg id "$id" 'select(.instance_id == $id)' "$tmp/pool.jsonl" >> "$out"; kept=$((kept + 1))
    aa_info "kept $kept/$n: $id"
  else
    aa_warn "dropped $id: gold patch $st${dt:+ ($dt)}"
  fi
  rm -f "$tmp/r.json"
done < "$tmp/order.txt"

jq -s --arg seed "$seed" --arg after "$after" --arg net "$net" --argjson n "$n" --argjson total "$total" \
  '{seed: ($seed | tonumber? // $seed), after: (if $after == "" then null else $after end), network: $net,
    wanted: $n, candidates: $total, checked: length, kept: ([.[] | select(.gold == "resolved")] | length),
    dropped: [.[] | select(.gold != "resolved")], kept_ids: [.[] | select(.gold == "resolved") | .instance_id]}' \
  "$tmp/checked.jsonl" > "$out.validation.json"
((kept >= n)) || aa_warn "only $kept of $n tasks passed their gold patch"
aa_ok "wrote $out ($kept tasks) and $out.validation.json"
