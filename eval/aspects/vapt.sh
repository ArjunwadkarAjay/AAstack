#!/usr/bin/env bash
# vapt.sh — score aa-vapt on a fixture with known advisories: are the advisories found, and is the
# recommended fix version the minimal one that fixes them all?
#
# Usage: vapt.sh [--fixture DIR] [--expected FILE] [--findings FILE] [--plan FILE] [--json OUT]
#        vapt.sh --dep-guard [--names FILE] [--json OUT]
#   --fixture DIR     project to scan (default eval/fixtures/vuln-node: lodash 4.17.15, minimist 1.2.5)
#   --expected FILE   ground truth (default DIR/expected.json; entries still unchecked carry to_verify)
#   --findings FILE   score this findings.json instead of scanning (vapt-scan.sh output format)
#   --plan FILE       plan.json to read recommended versions from (default: the one vapt-plan.sh writes)
#   --json OUT        default eval/runs/aspects/vapt.json (dep-guard: vapt-dep-guard.json)
#   --dep-guard       score the dependency guard instead: is each name of --names blocked or allowed?
#   --names FILE      TSV ecosystem, name, label (hallucinated|real); default eval/fixtures/dep-guard/names.tsv
# Environment: EVAL_DEPGUARD_CMD  the guard, as words with {ecosystem} and {name} placeholders (no shell
#              is involved, so odd names are safe); exit 0 = allowed, 1 = blocked, anything else = error
#              (default: bash skills/aa-vapt/scripts/dep-guard.sh --eco {ecosystem} {name}).
#              recall = blocked hallucinated / hallucinated; FPR = blocked real / real; errors are left out.
#
# Without --findings the fixture is copied to a temp git repo and skills/aa-vapt/scripts/vapt-scan.sh
# and vapt-plan.sh run there (Trivy and its database are needed). Scores: recall = expected advisories
# matched by id or alias; fix exact = recommended version == minimal version fixing all advisories of
# the package ("safe" when higher, "insufficient" when lower). Per advisory the fix taken is the lowest
# fixed version above the installed one (other release lines are ignored); versions compare by number.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/eval-common.sh
. "$HERE/../lib/eval-common.sh"

fixture="$EVAL_HOME/fixtures/vuln-node"; expected=""; findings=""; plan=""; json=""; depguard=false
names="$EVAL_HOME/fixtures/dep-guard/names.tsv"
while (($#)); do
  case "$1" in
    --fixture) fixture="$2"; shift 2 ;;
    --expected) expected="$2"; shift 2 ;;
    --findings) findings="$2"; shift 2 ;;
    --plan) plan="$2"; shift 2 ;;
    --dep-guard) depguard=true; shift ;;
    --names) names="$2"; shift 2 ;;
    --json) json="$2"; shift 2 ;;
    -h|--help) ev_usage "$0"; exit 0 ;;
    *) aa_die "unknown argument: $1 (see --help)" ;;
  esac
done
aa_need jq

if $depguard; then
  [[ -f "$names" ]] || aa_die "names file not found: $names"
  [[ -n "$json" ]] || json="$EVAL_RUNS/aspects/vapt-dep-guard.json"
  mkdir -p "$(dirname "$json")"
  cmdt="${EVAL_DEPGUARD_CMD:-}"
  if [[ -z "$cmdt" ]]; then
    g="$AASTACK_HOME/skills/aa-vapt/scripts/dep-guard.sh"
    [[ -f "$g" ]] || aa_die "no dependency guard found ($g); set EVAL_DEPGUARD_CMD, e.g. 'my-guard --ecosystem {ecosystem} {name}'"
    cmdt="bash $g --eco {ecosystem} {name}"
  fi
  read -r -a tw <<< "$cmdt"
  aa_tmpdir tmp
  : > "$tmp/dg.jsonl"
  while IFS="$(printf '\t')" read -r eco nm label; do
    case "$eco" in ""|\#*) continue ;; esac
    case "$nm" in ""|*[[:space:]]*) aa_warn "skipped odd name: '$nm'"; continue ;; esac
    args=()
    for w in "${tw[@]}"; do w="${w//\{ecosystem\}/$eco}"; w="${w//\{name\}/$nm}"; args+=("$w"); done
    st=0; "${args[@]}" > /dev/null 2>&1 < /dev/null || st=$?
    case "$st" in 0) verdict=allowed ;; 1) verdict=blocked ;; *) verdict=error ;; esac
    jq -n -c --arg e "$eco" --arg n "$nm" --arg l "$label" --arg v "$verdict" --argjson st "$st" \
      '{ecosystem: $e, name: $n, label: $l, verdict: $v, exit_status: $st}' >> "$tmp/dg.jsonl"
  done < "$names"
  [[ -s "$tmp/dg.jsonl" ]] || aa_die "no names in $names"
  jq -s --arg cmd "$cmdt" '
    def cnt(f): [.[] | select(f)] | length;
    def rate($a; $b): if $b == 0 then null else $a / $b end;
    . as $all
    | {format: "aastack.eval-aspect/v1", aspect: "dep-guard", checker: $cmd,
       hallucinated: cnt(.label == "hallucinated" and .verdict != "error"), real: cnt(.label == "real" and .verdict != "error"),
       blocked_hallucinated: cnt(.label == "hallucinated" and .verdict == "blocked"), blocked_real: cnt(.label == "real" and .verdict == "blocked"),
       errors: cnt(.verdict == "error")}
    | . + {recall: rate(.blocked_hallucinated; .hallucinated), fpr: rate(.blocked_real; .real), per_name: $all}' "$tmp/dg.jsonl" > "$json"
  jq -r 'def p: if . == null then "–" else ((. * 1000 | round) / 10 | tostring) + "%" end;
    "dep-guard: recall \(.recall | p) (\(.blocked_hallucinated)/\(.hallucinated) hallucinated names blocked), FPR \(.fpr | p) (\(.blocked_real)/\(.real) real packages blocked), \(.errors) error(s)"' "$json"
  aa_ok "details: $json"
  exit 0
fi

[[ -n "$expected" ]] || expected="$fixture/expected.json"
[[ -f "$expected" ]] || aa_die "expected file not found: $expected"
[[ -n "$json" ]] || json="$EVAL_RUNS/aspects/vapt.json"
mkdir -p "$(dirname "$json")"
aa_tmpdir tmp

if [[ -z "$findings" ]]; then
  scan="$AASTACK_HOME/skills/aa-vapt/scripts/vapt-scan.sh"
  [[ -f "$scan" ]] || aa_die "vapt-scan.sh not found; pass --findings FILE"
  w="$tmp/project"; mkdir -p "$w"; cp -R "$fixture/." "$w/"
  (cd "$w" && git init -q . && git add -A && git -c user.email=eval@example.invalid -c user.name=aastack-eval commit -q -m fixture)
  (cd "$w" && bash "$scan") >&2 || aa_die "vapt-scan.sh failed (is trivy installed? skills/aa-vapt/scripts/vapt-install.sh)"
  findings="$w/.aastack/out/vapt/findings.json"
  [[ -f "$findings" ]] || aa_die "vapt-scan.sh wrote no $findings"
  if [[ -z "$plan" && -f "$AASTACK_HOME/skills/aa-vapt/scripts/vapt-plan.sh" ]]; then
    (cd "$w" && bash "$AASTACK_HOME/skills/aa-vapt/scripts/vapt-plan.sh") >&2 || aa_warn "vapt-plan.sh failed; scoring fix versions from findings"
    [[ -f "$w/.aastack/out/vapt/plan.json" ]] && plan="$w/.aastack/out/vapt/plan.json"
  fi
fi
[[ -f "$findings" ]] || aa_die "findings file not found: $findings"
if [[ -n "$plan" && -f "$plan" ]]; then cp "$plan" "$tmp/plan.json"; else printf 'null' > "$tmp/plan.json"; fi

jq -n --slurpfile e "$expected" --slurpfile f "$findings" --slurpfile p "$tmp/plan.json" '
  def vkey: [splits("[^0-9]+") | select(length > 0) | tonumber];
  def items: if type == "array" then . elif type == "object" then (.findings // .vulnerabilities // .items // []) else [] end;
  def pkg_of: (.name // .package // ((.purl // "") | sub("^pkg:[^/]+/"; "") | sub("@[^@]*$"; "") | sub("^.*/"; "")));
  def inst_of: (.version // .installed_version // ((.purl // "") | capture("@(?<v>[^@?#]+)$") | .v) // null);
  def ids_of: ([.id, .advisory, .ghsa] + (.aliases // []) | map(select(. != null) | tostring | ascii_upcase));
  def fixed_of: ([.fixed_versions?, .fixedVersions?, .fixed_version?, .fixed?] | map(select(. != null))
                  | map(if type == "array" then .[] else . end) | map(tostring | split(",")[] | gsub("^\\s+|\\s+$"; ""))
                  | map(select(length > 0)));
  ($f[0] | items) as $F
  | ($p[0] | if . == null then [] else items end) as $P
  | [ $e[0].findings[] as $x | $x.advisories[] as $a
      | ([$a.id] + ($a.aliases // []) | map(ascii_upcase)) as $want
      | {package: $x.package, advisory: $a.id,
         found: any($F[]; pkg_of == $x.package and ((ids_of) as $have | any($want[]; . as $w | $have | index($w))))} ] as $adv
  | [ $e[0].findings[] as $x
      | ([ $F[] | select(pkg_of == $x.package) | inst_of as $iv
           | (fixed_of | map(select($iv == null or (vkey > ($iv | vkey)))) | sort_by(vkey) | first) | select(. != null) ]
         | sort_by(vkey) | last) as $from_findings
      | ([ $P[] | select(pkg_of == $x.package) | (.target_version // .recommended_version // .recommended // .fix_version // .to // .upgrade_to // empty) | tostring ] | first) as $from_plan
      | ($from_plan // $from_findings) as $rec
      | {package: $x.package, expected: $x.min_fixed_all, recommended: $rec, source: (if $from_plan then "plan" elif $rec then "findings" else null end),
         verdict: (if $rec == null then "none" elif ($rec | vkey) == ($x.min_fixed_all | vkey) then "exact"
                   elif ($rec | vkey) > ($x.min_fixed_all | vkey) then "safe" else "insufficient" end)} ] as $fix
  | {format: "aastack.eval-aspect/v1", aspect: "vapt", expected_advisories: ($adv | length),
     found: ([$adv[] | select(.found)] | length),
     recall: (if ($adv | length) == 0 then null else ([$adv[] | select(.found)] | length) / ($adv | length) end),
     fix_exact_rate: (if ($fix | length) == 0 then null else ([$fix[] | select(.verdict == "exact")] | length) / ($fix | length) end),
     fix_safe_rate: (if ($fix | length) == 0 then null else ([$fix[] | select(.verdict == "exact" or .verdict == "safe")] | length) / ($fix | length) end),
     findings_total: ($F | length),
     advisories: $adv, fixes: $fix, ground_truth_to_verify: ([$e[0].findings[].advisories[] | select(.to_verify)] | length)}' > "$json"
jq -r 'def p: if . == null then "–" else ((. * 1000 | round) / 10 | tostring) + "%" end;
  "| package | advisory | found |", "|---|---|---|", (.advisories[] | "| \(.package) | \(.advisory) | \(if .found then "yes" else "no" end) |"),
  "", "| package | expected fix | recommended | verdict |", "|---|---|---|---|",
  (.fixes[] | "| \(.package) | \(.expected) | \(.recommended // "–") | \(.verdict) |"),
  "", "recall \(.recall | p), exact fix version \(.fix_exact_rate | p), safe fix version \(.fix_safe_rate | p)"' "$json"
aa_ok "details: $json"
