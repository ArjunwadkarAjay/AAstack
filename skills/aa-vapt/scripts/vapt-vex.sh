#!/usr/bin/env bash
# vapt-vex.sh — record VEX decisions and write CycloneDX VEX (+ OpenVEX) for the findings.
#
# Usage:
#   vapt-vex.sh [--root DIR] --id ID [--purl PURL] --state STATE [--justification J] [--detail TEXT]
#               [--response R[,R]] [--by NAME]       record a human decision (decisions.json)
#   vapt-vex.sh [--root DIR] [--findings FILE] [--previous FILE] [--out FILE]
#                                                    write <out>/vapt/vex.cdx.json and vex.openvex.json
# STATE: not_affected | exploitable | in_triage | resolved | false_positive | resolved_with_pedigree
# JUSTIFICATION (CycloneDX): code_not_present | code_not_reachable | requires_configuration |
#   requires_dependency | requires_environment | protected_by_compiler | protected_at_runtime |
#   protected_at_perimeter | protected_by_mitigating_control
# RESPONSE: can_not_fix | will_not_fix | update | rollback | workaround_available
# Policy: this script never decides `not_affected` (or `false_positive`) itself. Those states come only
# from a recorded decision, which must carry a justification and a detail. Without a decision a finding
# is `in_triage`, with the reach evidence in its detail; with --previous, findings that disappeared
# since that findings.json are `resolved`.
# Decisions live in <root>/.aastack/vapt/decisions.json (commit it); outputs go to <out>/vapt/.
# Use with Trivy: trivy sbom --vex vex.cdx.json sbom.cdx.json   |   trivy fs --vex vex.openvex.json .
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
. "$HERE/../lib/vapt.sh"

root="."; findings=""; prev=""; out=""; id=""; purl=""; state=""; just=""; detail=""; resp=""; by="${USER:-unknown}"
while (($#)); do
  case "$1" in
    --root) root="$2"; shift 2 ;;
    --findings) findings="$2"; shift 2 ;;
    --previous) prev="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    --id) id="$2"; shift 2 ;;
    --purl) purl="$2"; shift 2 ;;
    --state) state="$2"; shift 2 ;;
    --justification) just="$2"; shift 2 ;;
    --detail) detail="$2"; shift 2 ;;
    --response) resp="$2"; shift 2 ;;
    --by) by="$2"; shift 2 ;;
    -h|--help) vapt_usage "$0"; exit 0 ;;
    *) aa_die "unknown option: $1" ;;
  esac
done
aa_need jq
root=$(aa_root "$root"); od=$(aa_out "$root" vapt)
dec="$root/.aastack/vapt/decisions.json"

if [[ -n "$state" || -n "$id" ]]; then
  [[ -n "$id" && -n "$state" ]] || aa_die "a decision needs --id and --state"
  case "$state" in not_affected|exploitable|in_triage|resolved|false_positive|resolved_with_pedigree) ;; *) aa_die "invalid state: $state" ;; esac
  if [[ "$state" == not_affected ]]; then
    [[ -n "$just" ]] || aa_die "not_affected needs --justification"
    [[ -n "$detail" ]] || aa_die "not_affected needs --detail (what was checked)"
  fi
  [[ "$state" == false_positive && -z "$detail" ]] && aa_die "false_positive needs --detail"
  if [[ -n "$just" ]]; then
    case "$just" in code_not_present|code_not_reachable|requires_configuration|requires_dependency|requires_environment|protected_by_compiler|protected_at_runtime|protected_at_perimeter|protected_by_mitigating_control) ;;
      *) aa_die "invalid justification: $just" ;; esac
  fi
  for r in $(printf '%s' "$resp" | tr ',' ' '); do
    case "$r" in can_not_fix|will_not_fix|update|rollback|workaround_available) ;; *) aa_die "invalid response: $r" ;; esac
  done
  mkdir -p "$(dirname "$dec")"; [[ -f "$dec" ]] || echo '[]' > "$dec"
  jq --arg id "$id" --arg purl "$purl" --arg s "$state" --arg j "$just" --arg d "$detail" --arg r "$resp" --arg by "$by" --arg now "$(aa_now)" '
    map(select((.id == $id and .purl == $purl) | not))
    + [{id: $id, purl: $purl, state: $s, justification: (if $j == "" then null else $j end), detail: (if $d == "" then null else $d end),
        response: ($r | split(",") | map(select(. != ""))), by: $by, at: $now}]' "$dec" > "$dec.tmp" && mv "$dec.tmp" "$dec"
  aa_ok "recorded $state for $id${purl:+ ($purl)} in $dec"
  exit 0
fi

[[ -n "$findings" ]] || findings="$od/findings.json"
[[ -f "$findings" ]] || aa_die "no findings: $findings (run: aastack vapt scan)"
[[ -n "$out" ]] || out="$od/vex.cdx.json"
aa_tmpdir tmp
[[ -f "$dec" ]] && cp "$dec" "$tmp/dec.json" || echo '[]' > "$tmp/dec.json"
[[ -f "$od/reach.json" ]] && cp "$od/reach.json" "$tmp/reach.json" || echo '[]' > "$tmp/reach.json"
if [[ -n "$prev" ]]; then [[ -f "$prev" ]] || aa_die "no such file: $prev"; cp "$prev" "$tmp/prev.json"; else echo '{"findings":[]}' > "$tmp/prev.json"; fi
serial="$(jq -r '.sbom // ""' "$findings")"
sbom_serial=""; sbom_ver=1
if [[ -n "$serial" && -f "$serial" ]]; then sbom_serial=$(jq -r '.serialNumber // ""' "$serial"); sbom_ver=$(jq -r '.version // 1' "$serial"); fi

vapt_jq -n --slurpfile f "$findings" --slurpfile d "$tmp/dec.json" --slurpfile r "$tmp/reach.json" --slurpfile p "$tmp/prev.json" \
  --arg now "$(aa_now)" --arg uuid "$(vapt_uuid)" --arg ss "$sbom_serial" --arg sv "$sbom_ver" --arg ver "$AA_VERSION" '
  include "vapt";
  ($r[0] | map({key: .base, value: .}) | from_entries) as $R
  | ($f[0].findings | map(.key)) as $now_keys
  | def decision($x): [$d[0][] | .id as $i | select($i == $x.id or ($x.aliases | index($i) != null)) | select(.purl == "" or .purl == $x.purl or (.purl | purl_base) == ($x.purl | purl_base))] | last;
    def evidence($x): ($R[$x.purl | purl_base]) as $e
      | if $e == null then "No reach analysis (run: aastack vapt reach)."
        else "Reach: \($e.status)" + (if ($e.files | length) > 0 then " in " + ($e.files[0:5] | join(", ")) else "" end)
             + (if ($e.members | length) > 0 then "; members used: " + ($e.members | join(", ")) else "" end)
             + (if ($e.via | length) > 0 then "; via " + ($e.via | map("\(.base) (\(.status))") | join(", ")) else "" end)
             + ". First-party static evidence only; a person decides not_affected." end;
    def ref($x): if $ss != "" then "urn:cdx:\($ss | ltrimstr("urn:uuid:"))/\($sv)#\($x.bom_ref // $x.purl)" else ($x.bom_ref // $x.purl) end;
  ([ $f[0].findings[] as $x | decision($x) as $dc
     | {x: $x, state: ($dc.state // "in_triage"), justification: ($dc.justification // null),
        response: (if $dc then $dc.response elif ($x.fixed_versions | length) > 0 then ["update"] else [] end),
        detail: (if $dc then (($dc.detail // "") + " (decided by \($dc.by) at \($dc.at))") else evidence($x) end)} ]
   + [ $p[0].findings[] | select(.key as $k | $now_keys | index($k) | not)
       | {x: ., state: "resolved", justification: null, response: ["update"], detail: "No longer reported since the previous scan."} ]) as $S
  | {cdx: {bomFormat: "CycloneDX", specVersion: "1.6", serialNumber: "urn:uuid:\($uuid)", version: 1,
           metadata: {timestamp: $now, tools: {components: [{type: "application", name: "aastack-vapt", version: $ver}]}},
           vulnerabilities: [ $S[] | {id: .x.id,
               references: [.x.aliases[] | {id: ., source: {name: (if startswith("GHSA") then "GitHub" elif startswith("CVE") then "NVD" else "OSV" end)}}],
               analysis: ({state: .state, detail: .detail, firstIssued: $now, lastUpdated: $now}
                          + (if .justification then {justification: .justification} else {} end)
                          + (if (.response | length) > 0 then {response: .response} else {} end)),
               affects: [{ref: ref(.x)}]} ]},
     openvex: {"@context": "https://openvex.dev/ns/v0.2.0", "@id": "urn:uuid:\($uuid)", author: "aastack-vapt", timestamp: $now, version: 1,
               statements: [ $S[] | {vulnerability: {name: .x.id, aliases: .x.aliases}, products: [{"@id": .x.purl}],
                   status: ({not_affected: "not_affected", false_positive: "not_affected", exploitable: "affected", in_triage: "under_investigation", resolved: "fixed", resolved_with_pedigree: "fixed"}[.state]),
                   status_notes: .detail}
                 + (if .state == "not_affected" or .state == "false_positive" then
                      {justification: ({code_not_present: "vulnerable_code_not_present", code_not_reachable: "vulnerable_code_not_in_execute_path",
                                        requires_configuration: "vulnerable_code_cannot_be_controlled_by_adversary", requires_dependency: "component_not_present",
                                        requires_environment: "vulnerable_code_cannot_be_controlled_by_adversary"}[.justification // ""] // "inline_mitigations_already_exist"),
                       impact_statement: .detail} else {} end)
                 + (if .state == "exploitable" then {action_statement: "Upgrade \(.x.name) to \(.x.fixed_versions[0] // "a fixed version")."} else {} end) ]}}' > "$tmp/vex.json"
jq '.cdx' "$tmp/vex.json" > "$out"
jq '.openvex' "$tmp/vex.json" > "$(dirname "$out")/vex.openvex.json"
aa_info "VEX: $(jq -r '[.vulnerabilities[].analysis.state] | group_by(.) | map("\(.[0]) \(length)") | join(", ")' "$out")"
printf '%s\n' "$out"
