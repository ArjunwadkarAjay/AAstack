#!/usr/bin/env bash
# vapt-triage.sh — prioritise findings and print a table (or JSON / Markdown / TSV).
#
# Usage: vapt-triage.sh [--root DIR] [--findings FILE] [--reach FILE] [--epss FILE|api] [--kev FILE|api]
#                       [--min-severity LEVEL] [--direct] [--fixable] [--reachable] [--id ID] [--top N]
#                       [--format table|json|md|tsv] [--offline]
# Writes <out>/triage.json (all findings, ranked) and prints the filtered view.
# Score (higher first; a heuristic, the parts are shown in .why):
#   severity  critical 40 | high 30 | medium 20 | low 10 | unknown 5
#   CISA KEV  +25          EPSS  +round(epss * 20)
#   reach     called +15 | imported +8 | declared +2 | not_found 0 | unknown +5
#   direct    +5           fix available +5
# --epss FILE takes FIRST's CSV (cve,epss,percentile) or API JSON; "api" asks AA_EPSS_URL.
# --kev FILE takes CISA's known_exploited_vulnerabilities.json; "api" downloads AA_KEV_URL.
# Without --epss/--kev nothing is fetched. Reach comes from reach.json (aastack vapt reach) when present.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
. "$HERE/../lib/vapt.sh"

root="."; findings=""; reach=""; epss=""; kev=""; minsev=""; direct=false; fixable=false; reachable=false; id=""; top=0; fmt=table
while (($#)); do
  case "$1" in
    --root) root="$2"; shift 2 ;;
    --findings) findings="$2"; shift 2 ;;
    --reach) reach="$2"; shift 2 ;;
    --epss) epss="$2"; shift 2 ;;
    --kev) kev="$2"; shift 2 ;;
    --min-severity) minsev="$2"; shift 2 ;;
    --direct) direct=true; shift ;;
    --fixable) fixable=true; shift ;;
    --reachable) reachable=true; shift ;;
    --id) id="$2"; shift 2 ;;
    --top) top="$2"; shift 2 ;;
    --format) fmt="$2"; shift 2 ;;
    --offline) export AA_OFFLINE=1; shift ;;
    -h|--help) vapt_usage "$0"; exit 0 ;;
    *) aa_die "unknown option: $1" ;;
  esac
done
aa_need jq
root=$(aa_root "$root"); od=$(aa_out "$root" vapt)
[[ -n "$findings" ]] || findings="$od/findings.json"
[[ -f "$findings" ]] || aa_die "no findings: $findings (run: aastack vapt scan)"
[[ -n "$reach" ]] || reach="$od/reach.json"
aa_tmpdir tmp
echo '[]' > "$tmp/reach.json"; [[ -f "$reach" ]] && cp "$reach" "$tmp/reach.json"

cves=$(jq -r '[.findings[] | ([.id] + .aliases)[] | select(startswith("CVE-"))] | unique | join(",")' "$findings")
echo '{}' > "$tmp/epss.json"
if [[ "$epss" == api && -n "$cves" ]]; then
  if vapt_get "$AA_EPSS_URL?cve=$cves" > "$tmp/e.json" 2>/dev/null; then
    jq '[.data[]? | {key: .cve, value: {epss: (.epss | tonumber), percentile: (.percentile | tonumber)}}] | from_entries' "$tmp/e.json" > "$tmp/epss.json"
  else aa_warn "EPSS unavailable ($AA_EPSS_URL)"; fi
elif [[ -n "$epss" ]]; then
  [[ -f "$epss" ]] || aa_die "no such EPSS file: $epss"
  if jq -e . "$epss" >/dev/null 2>&1; then
    jq '[.data[]? | {key: .cve, value: {epss: (.epss | tonumber), percentile: (.percentile | tonumber)}}] | from_entries' "$epss" > "$tmp/epss.json"
  else
    case "$epss" in *.gz) gzip -dc "$epss" ;; *) cat "$epss" ;; esac | awk -F, '/^#/ || $1 == "cve" { next } { print $1 "\t" $2 "\t" $3 }' \
      | jq -Rn '[inputs | split("\t") | {key: .[0], value: {epss: (.[1] | tonumber), percentile: (.[2] | tonumber)}}] | from_entries' > "$tmp/epss.json"
  fi
fi
echo '{}' > "$tmp/kev.json"
if [[ "$kev" == api ]]; then
  if vapt_get "$AA_KEV_URL" > "$tmp/k.json" 2>/dev/null; then kev="$tmp/k.json"; else aa_warn "CISA KEV unavailable ($AA_KEV_URL)"; kev=""; fi
fi
if [[ -n "$kev" ]]; then
  [[ -f "$kev" ]] || aa_die "no such KEV file: $kev"
  jq '[.vulnerabilities[]? | {key: .cveID, value: {dateAdded, dueDate, ransomware: (.knownRansomwareCampaignUse == "Known")}}] | from_entries' "$kev" > "$tmp/kev.json"
fi

vapt_jq -n --slurpfile f "$findings" --slurpfile r "$tmp/reach.json" --slurpfile e "$tmp/epss.json" --slurpfile k "$tmp/kev.json" '
  include "vapt";
  ($r[0] | if type == "array" then map({key: .base, value: .}) | from_entries else {} end) as $reach
  | [ $f[0].findings[]
      | ([.id] + .aliases | map(select(startswith("CVE-")))) as $cv
      | ([$cv[] | $e[0][.] // empty] | max_by(.epss)) as $ep
      | ([$cv[] | $k[0][.] // empty] | .[0]) as $kv
      | ($reach[.purl | purl_base] // null) as $rc
      | (($rc.status // "unknown")) as $rs
      | {sev: ({critical: 40, high: 30, medium: 20, low: 10}[.severity] // 5),
         kev: (if $kv then 25 else 0 end),
         epss: (if $ep then ($ep.epss * 20 | round) else 0 end),
         reach: ({called: 15, imported: 8, declared: 2, not_found: 0}[$rs] // 5),
         direct: (if .direct == true then 5 else 0 end),
         fix: (if (.fixed_versions | length) > 0 then 5 else 0 end)} as $why
      | . + {score: ($why | add), why: $why, epss: $ep, kev: $kv, reach: $rs} ]
  | sort_by([-.score, -(.cvss.score // 0), .id, .purl]) | to_entries | map(.value + {rank: (.key + 1)})' > "$od/triage.json"

vapt_jq --arg min "$minsev" --argjson direct "$direct" --argjson fixable "$fixable" --argjson reachable "$reachable" \
  --arg id "$id" --argjson top "$top" '
  include "vapt";
  map(select(($min == "" or (.severity | sev_rank) >= ($min | sev_rank))
             and ($direct == false or .direct == true) and ($fixable == false or (.fixed_versions | length) > 0)
             and ($reachable == false or .reach == "called" or .reach == "imported")
             and ($id == "" or .id == $id or (.aliases | index($id) != null))))
  | if $top > 0 then .[0:$top] else . end' "$od/triage.json" > "$tmp/view.json"

case "$fmt" in
  json) cat "$tmp/view.json" ;;
  tsv) jq -r '.[] | [.rank, .score, .id, .name, .version, .severity, (.cvss.score // ""), (.epss.epss // ""), (if .kev then "KEV" else "" end), (if .direct == true then "direct" elif .direct == false then "transitive" else "?" end), .reach, (.fixed_versions | join(" "))] | @tsv' "$tmp/view.json" ;;
  md) { echo "| # | score | id | package | severity | CVSS | EPSS | KEV | dep | reach | fixed in |"; echo "|---|---|---|---|---|---|---|---|---|---|---|"
        jq -r '.[] | "| \(.rank) | \(.score) | \(.id) | \(.name)@\(.version) | \(.severity) | \(.cvss.score // "") | \(.epss.epss // "") | \(if .kev then "yes" else "" end) | \(if .direct == true then "direct" elif .direct == false then "transitive" else "?" end) | \(.reach) | \(.fixed_versions | join(", ")) |"' "$tmp/view.json"; } ;;
  table) { printf '#\tSCORE\tID\tPACKAGE\tSEVERITY\tCVSS\tEPSS\tKEV\tDEP\tREACH\tFIXED IN\n'
           jq -r '.[] | [.rank, .score, .id, "\(.name)@\(.version)", .severity, (.cvss.score // "-"), (.epss.epss // "-"), (if .kev then "KEV" else "-" end), (if .direct == true then "direct" elif .direct == false then "transitive" else "?" end), .reach, (.fixed_versions | join(",") | if . == "" then "-" else . end)] | @tsv' "$tmp/view.json"; } \
         | if command -v column >/dev/null 2>&1; then column -t -s "$(printf '\t')"; else cat; fi ;;
  *) aa_die "unknown format: $fmt" ;;
esac
