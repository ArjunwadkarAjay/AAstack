#!/usr/bin/env bash
# vapt-advisory.sh — fetch OSV advisories: affected ranges, fixed versions, FIX references, symbols.
#
# Usage:
#   vapt-advisory.sh <purl@version>                 print the OSV advisories for one package version
#   vapt-advisory.sh [--root DIR] [--findings FILE] [--out FILE] [--offline]
#                                                   enrich every finding -> advisories.json
# Sources, in order:
#   1. OSV API: POST /v1/querybatch by purl, then GET /v1/vulns/{id}      (AA_OSV_URL)
#   2. OSV data bucket: GET /<Ecosystem>/<id>.json for GHSA/PYSEC/GO/RUSTSEC ids (AA_OSV_BUCKET_URL)
#   3. Trivy's data embedded in the SBOM (fixed versions from the recommendation, advisory urls)
# advisories.json maps finding key -> {source, osv_id, aliases, summary, severity, cvss_vectors,
#   intervals[{introduced,fixed|last_affected|limit,type}], fixed[], affected_installed,
#   fix_refs[], references[], symbols[], cwes[]}
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
. "$HERE/../lib/vapt.sh"

root="."; findings=""; out=""; one=""
while (($#)); do
  case "$1" in
    --root) root="$2"; shift 2 ;;
    --findings) findings="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    --offline) export AA_OFFLINE=1; shift ;;
    -h|--help) vapt_usage "$0"; exit 0 ;;
    pkg:*) one="$1"; shift ;;
    *) aa_die "unknown argument: $1" ;;
  esac
done
aa_need jq curl
aa_tmpdir tmp

# Summary of one OSV record for one package version (input: record).
SUMMARY='
  def summary($p; $ver; $src):
    . as $r | osv_intervals($p) as $iv | osv_versions($p) as $vs
    | {source: $src, osv_id: .id, aliases: (.aliases // []), summary: (.summary // ((.details // "") | .[0:160])),
       severity: ((.database_specific.severity // null) | if . then sev_norm else null end),
       cvss_vectors: [(.severity // [])[] | .score],
       intervals: $iv,
       fixed: ([$iv[] | .fixed // empty] | unique | vsort),
       affected_installed: (if $ver == null then null elif ($iv | length) > 0 then ($iv | affected_by($ver)) or ($vs | index($ver) != null) elif ($vs | length) > 0 then ($vs | index($ver) != null) else null end),
       fix_refs: [(.references // [])[] | select(.type == "FIX" or (.url | test("/commit/|/pull/|/compare/|go.dev/cl/"))) | .url] | unique,
       references: [(.references // [])[] | .url] | unique,
       symbols: ([(.affected // [])[] | .ecosystem_specific // {} | ((.imports // [])[] | .path as $pa | (.symbols // [])[] | $pa + "." + .), ((.affects.functions // [])[])] | unique),
       cwes: (.database_specific.cwe_ids // [])};'

fetch_vuln() { # id ecosystem -> record on stdout (API, then bucket)
  local id="$1" eco="$2" rc=0
  vapt_get "$AA_OSV_URL/v1/vulns/$(vapt_urlenc "$id")" && return 0 || rc=$?
  [[ -n "$eco" ]] || return "$rc"
  case "$id" in CVE-*) return "$rc" ;; esac
  vapt_get "$AA_OSV_BUCKET_URL/$(vapt_urlenc "$eco")/$(vapt_urlenc "$id").json"
}

if [[ -n "$one" ]]; then
  ver=$(vapt_jq -rn --arg p "$one" 'include "vapt"; $p | purl_parse | .version // ""')
  body=$(jq -cn --arg p "$one" '{package: {purl: $p}}')
  vapt_http POST "$AA_OSV_URL/v1/query" "$body" > "$tmp/q.json" || aa_die "OSV query failed (offline or $AA_OSV_URL unreachable)"
  vapt_jq --arg p "$one" --arg v "$ver" "include \"vapt\"; $SUMMARY"' ($p | purl_parse) as $pp | [(.vulns // [])[] | summary($pp; (if $v == "" then null else $v end); "osv-api")]' "$tmp/q.json"
  exit 0
fi

root=$(aa_root "$root")
od=$(aa_out "$root" vapt)
[[ -n "$findings" ]] || findings="$od/findings.json"
[[ -n "$out" ]] || out="$od/advisories.json"
[[ -f "$findings" ]] || aa_die "no findings: $findings (run: aastack vapt scan)"

# 1. OSV querybatch: which OSV ids affect each purl@version.
jq -c '[.findings[].purl] | unique | {queries: map({package: {purl: .}})}' "$findings" > "$tmp/batch.json"
: > "$tmp/ids.txt"; api=false
if vapt_http POST "$AA_OSV_URL/v1/querybatch" "$(cat "$tmp/batch.json")" > "$tmp/batch.out" 2>/dev/null; then
  api=true
  jq -r '.results[]?.vulns[]?.id' "$tmp/batch.out" >> "$tmp/ids.txt"
else
  [[ "${AA_OFFLINE:-0}" == 1 ]] || aa_warn "OSV API unreachable ($AA_OSV_URL); trying the OSV data bucket, then Trivy data"
fi
# 2. Candidate ids from the findings themselves (bucket fallback needs exact OSV ids).
vapt_jq -r 'include "vapt"; .findings[] | (.purl | purl_parse | .type | osv_ecosystem // "") as $e | ([.id] + .aliases)[] | select(test("^(GHSA|PYSEC|GO|RUSTSEC|GSD|MAL|OSV|CVE)-")) | "\(.)\t\($e)"' "$findings" | sort -u > "$tmp/cand.tsv"
if $api; then
  vapt_jq -r 'include "vapt"; .findings[] | (.purl | purl_parse | .type | osv_ecosystem // "") as $e | "\(.purl)\t\($e)"' "$findings" | sort -u > "$tmp/pe.tsv"
  sort -u "$tmp/ids.txt" | while IFS= read -r id; do printf '%s\t%s\n' "$id" "$(head -n 1 "$tmp/pe.tsv" | cut -f2)"; done >> "$tmp/cand.tsv"
fi
mkdir -p "$tmp/rec"; n=0
sort -u "$tmp/cand.tsv" | while IFS=$'\t' read -r id eco; do
  [[ -n "$id" ]] || continue
  if [[ "${AA_OFFLINE:-0}" != 1 ]] || [[ -n "$(ls "$VAPT_CACHE/http" 2>/dev/null)" ]]; then
    fetch_vuln "$id" "$eco" > "$tmp/rec/$id.json" 2>/dev/null || rm -f "$tmp/rec/$id.json"
  fi
done
if ls "$tmp/rec"/*.json >/dev/null 2>&1; then jq -s 'map(select(type == "object" and .id))' "$tmp/rec"/*.json > "$tmp/records.json"; else echo '[]' > "$tmp/records.json"; fi
n=$(jq length "$tmp/records.json")

vapt_jq -n --slurpfile f "$findings" --slurpfile recs "$tmp/records.json" --arg api "$api" "include \"vapt\"; $SUMMARY"'
  ($recs[0] | unique_by(.id)) as $R
  | [ $f[0].findings[] as $x
      | ($x.purl | purl_parse) as $p
      | ([$x.id] + $x.aliases) as $ids
      | ([$R[] | select(([.id] + (.aliases // [])) as $a | any($ids[]; . as $i | $a | index($i) != null))
             | select((osv_intervals($p) | length) > 0 or (osv_versions($p) | length) > 0)] | .[0]) as $rec
      | {key: $x.key, value:
          (if $rec then ($rec | summary($p; $x.version; (if $api == "true" then "osv-api" else "osv-bucket" end)))
           else {source: "trivy", osv_id: null, aliases: $x.aliases, summary: $x.title, severity: $x.severity, cvss_vectors: [($x.cvss.vector // empty)],
                 intervals: ($x.fixed_versions | fixed_list_intervals), fixed: ($x.fixed_versions | vsort),
                 affected_installed: (if ($x.fixed_versions | length) > 0 then ($x.fixed_versions | fixed_list_intervals | affected_by($x.version)) else null end),
                 fix_refs: [$x.references[] | select(test("/commit/|/pull/|/compare/"))], references: $x.references, symbols: [], cwes: $x.cwes} end)} ]
  | from_entries' > "$out"
aa_info "advisories: $(jq 'length' "$out") findings, $n OSV records ($(jq -r '[.[].source] | group_by(.) | map("\(.[0]) \(length)") | join(", ")' "$out"))"
printf '%s\n' "$out"
