#!/usr/bin/env bash
# fetch-dataset.sh — download a benchmark from Hugging Face as JSON Lines (eval/data/NAME.jsonl).
#
# Usage: fetch-dataset.sh NAME [options]
#        fetch-dataset.sh --hf ORG/NAME [--name NAME] [options]
#   NAME                 a known dataset (fetch-dataset.sh --list), e.g. swebench-verified
#   --hf ORG/NAME        any Hugging Face dataset id (NAME defaults to its slug)
#   --config C           dataset config (default: default)
#   --split S            split (default: test; swe-gym: train)
#   --limit N            keep N instances: the first N, or a deterministic sample with --seed
#   --seed S             sample with seed S (order = hash(S:instance_id); same S, same sample)
#   --ids FILE           keep only the instance ids listed in FILE (one per line)
#   --out FILE           output file (default: eval/data/NAME.jsonl)
#   --list               print the known datasets and how each is evaluated
#   --dry-run            print the resolved plan as JSON and exit (no download)
#
# Needs curl, jq and python3 with pyarrow (or duckdb, or pandas+pyarrow) to read Parquet;
# falls back to the `datasets` package. Set HF_TOKEN for gated datasets.
# Example (pilot): fetch-dataset.sh swebench-verified --limit 50 --seed 1 --out eval/data/verified-50.jsonl
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/eval-common.sh
. "$HERE/../lib/eval-common.sh"

# name <TAB> hf id <TAB> default split <TAB> how to evaluate
KNOWN=$(cat <<'EOF'
swebench-lite	princeton-nlp/SWE-bench_Lite	test	swebench harness (evaluate.sh --local|--modal|--sb-cli)
swebench-verified	SWE-bench/SWE-bench_Verified	test	swebench harness (evaluate.sh --local|--modal|--sb-cli)
swebench-multilingual	SWE-bench/SWE-bench_Multilingual	test	swebench harness >= 4 (evaluate.sh --local|--modal)
swebench-full	SWE-bench/SWE-bench	test	swebench harness (evaluate.sh --local|--modal|--sb-cli)
swebench-multimodal	SWE-bench/SWE-bench_Multimodal	dev	dev: swebench harness; test: sb-cli only
swebench-pro	ScaleAI/SWE-bench_Pro	test	own harness (github.com/scaleapi/SWE-bench_Pro-os)
swe-polybench	AmazonScience/SWE-PolyBench	test	own harness (github.com/amazon-science/SWE-PolyBench)
swe-rebench	nebius/SWE-rebench	test	SWE-bench-compatible harness with its own images
swe-gym	SWE-Gym/SWE-Gym	train	training set (no held-out evaluation)
EOF
)

name=""; hf=""; config="default"; split=""; limit=""; seed=""; ids=""; out=""; dry=false
while (($#)); do
  case "$1" in
    --hf) hf="$2"; shift 2 ;;
    --name) name="$2"; shift 2 ;;
    --config) config="$2"; shift 2 ;;
    --split) split="$2"; shift 2 ;;
    --limit) limit="$2"; shift 2 ;;
    --seed) seed="$2"; shift 2 ;;
    --ids) ids="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    --dry-run) dry=true; shift ;;
    --list) printf 'NAME\tHF ID\tSPLIT\tEVALUATION\n%s\n' "$KNOWN"; exit 0 ;;
    -h|--help) ev_usage "$0"; exit 0 ;;
    -*) aa_die "unknown option: $1" ;;
    *) [[ -z "$name" ]] || aa_die "only one dataset name allowed (got '$name' and '$1')"; name="$1"; shift ;;
  esac
done

evaluation="unknown (custom dataset)"
if [[ -z "$hf" ]]; then
  [[ -n "$name" ]] || aa_die "give a dataset NAME or --hf ORG/NAME (see --list)"
  row=$(printf '%s\n' "$KNOWN" | awk -F'\t' -v n="$name" '$1 == n')
  [[ -n "$row" ]] || aa_die "unknown dataset '$name' (see --list, or use --hf ORG/NAME)"
  hf=$(printf '%s' "$row" | cut -f2)
  [[ -n "$split" ]] || split=$(printf '%s' "$row" | cut -f3)
  evaluation=$(printf '%s' "$row" | cut -f4)
else
  [[ "$hf" == */* ]] || aa_die "--hf expects ORG/NAME, got '$hf'"
  [[ -n "$name" ]] || name=$(ev_slug "${hf#*/}" | tr 'A-Z' 'a-z')
fi
[[ -n "$split" ]] || split="test"
if [[ -n "$limit" ]]; then [[ "$limit" =~ ^[0-9]+$ ]] || aa_die "--limit must be a number"; fi
if [[ -n "$seed" ]]; then [[ "$seed" =~ ^[0-9]+$ ]] || aa_die "--seed must be a number"; fi
if [[ -n "$ids" ]]; then [[ -f "$ids" ]] || aa_die "--ids file not found: $ids"; fi
[[ -n "$out" ]] || out="$EVAL_DATA/$name.jsonl"

if $dry; then
  jq -n --arg name "$name" --arg hf "$hf" --arg config "$config" --arg split "$split" \
    --arg limit "$limit" --arg seed "$seed" --arg ids "$ids" --arg out "$out" --arg evaluation "$evaluation" \
    '{name: $name, hf: $hf, config: $config, split: $split,
      limit: (if $limit == "" then null else ($limit | tonumber) end),
      seed: (if $seed == "" then null else ($seed | tonumber) end),
      ids: (if $ids == "" then null else $ids end), out: $out, evaluation: $evaluation}'
  exit 0
fi

aa_need curl jq python3
aa_tmpdir tmp
auth=()
[[ -n "${HF_TOKEN:-}" ]] && auth=(-H "Authorization: Bearer $HF_TOKEN")
ua="aastack-eval/$EVAL_VERSION"

aa_info "resolving $hf ($config/$split)"
curl -fsSL -A "$ua" ${auth[@]+"${auth[@]}"} "https://huggingface.co/api/datasets/$hf/parquet" -o "$tmp/parquet.json" \
  || aa_die "cannot list Parquet files of $hf (private, gated without HF_TOKEN, or offline?)"
jq -r --arg c "$config" --arg s "$split" '.[$c][$s] // [] | .[]' "$tmp/parquet.json" > "$tmp/urls.txt"
if [[ ! -s "$tmp/urls.txt" ]]; then
  aa_die "no Parquet files for config '$config' split '$split'; available: $(jq -c 'with_entries(.value |= keys)' "$tmp/parquet.json")"
fi

n=0
while IFS= read -r url; do
  n=$((n + 1))
  aa_info "downloading part $n: $url"
  curl -fsSL -A "$ua" ${auth[@]+"${auth[@]}"} "$url" -o "$tmp/part-$n.parquet" || aa_die "download failed: $url"
done < "$tmp/urls.txt"

parts=()
i=1
while ((i <= n)); do parts+=("$tmp/part-$i.parquet"); i=$((i + 1)); done
if ! python3 -I "$EVAL_HOME/lib/parquet2jsonl.py" "${parts[@]}" > "$tmp/all.jsonl" 2> "$tmp/convert.err"; then
  aa_warn "$(cat "$tmp/convert.err")"
  aa_info "trying the datasets package instead"
  python3 -I "$EVAL_HOME/lib/parquet2jsonl.py" --hf "$hf" --config "$config" --split "$split" > "$tmp/all.jsonl" \
    || aa_die "could not convert $hf; install a Parquet reader: pip install -r $EVAL_HOME/requirements.txt"
fi

# Filter by --ids, then sample: hash(seed:instance_id) gives a stable, platform-independent order.
idsfile="$tmp/ids.txt"; : > "$idsfile"
[[ -n "$ids" ]] && grep -v '^[[:space:]]*$' "$ids" | tr -d '\r' > "$idsfile"
mkdir -p "$(dirname "$out")"
jq -c -s --rawfile ids "$idsfile" --arg limit "$limit" --arg seed "$seed" '
  def mod($m): . - ($m * ((. / $m) | floor));
  def h($s): reduce (($s | tostring) + ":" + (.instance_id // "" | tostring) | explode)[] as $c (7; (. * 31 + $c) | mod(2147483647))
             | (. * 48271) | mod(2147483647) | (. * 48271) | mod(2147483647);
  ($ids | split("\n") | map(select(length > 0)) | map({key: ., value: true}) | from_entries) as $keep
  | (if ($keep | length) > 0 then map(select($keep[.instance_id | tostring])) else . end)
  | if $limit == "" then .
    elif $seed == "" then .[: ($limit | tonumber)]
    else (map({k: h($seed), v: .}) | sort_by(.k, (.v.instance_id | tostring)) | .[: ($limit | tonumber)] | map(.v)
          | sort_by(.instance_id | tostring))
    end
  | .[]' "$tmp/all.jsonl" > "$out.tmp"
mv "$out.tmp" "$out"
count=$(wc -l < "$out" | tr -d ' ')
# Sidecar read by run-batch.sh / evaluate.sh (which dataset id to evaluate against).
jq -n --arg name "$name" --arg hf "$hf" --arg config "$config" --arg split "$split" --arg limit "$limit" \
  --arg seed "$seed" --arg evaluation "$evaluation" --argjson count "$count" --arg at "$(aa_now)" \
  '{name: $name, hf: $hf, config: $config, split: $split, count: $count,
    limit: (if $limit == "" then null else ($limit | tonumber) end), seed: (if $seed == "" then null else ($seed | tonumber) end),
    evaluation: $evaluation, fetched_at: $at}' > "$out.meta.json"
aa_ok "wrote $count instances of $hf ($split) to $out"
printf '%s\n' "$out"
