#!/usr/bin/env bash
# sg-check.sh — scan a repository with its ast-grep rules (sgconfig.yml) and gate on the findings.
#
# Usage: sg-check.sh [options] [paths...]
#   --changed [BASE]       only files changed against BASE (plus untracked files); BASE defaults to the
#                          merge-base with main/master (origin/ too), else HEAD. Also --changed=BASE.
#   --files F...           only these files (until the next option)
#   --baseline write       record the current findings in .aastack/baseline.json and exit 0
#   --baseline check       report and fail only on findings that are not in the baseline
#   --baseline-file FILE   baseline location (default: .aastack/baseline.json)
#   --format FMT           text (default) | json | sarif | github
#   --severity LEVEL       fail on findings at or above LEVEL: error (default) | warning | info | hint
#   -c, --config FILE      ast-grep config (default: sgconfig.yml at the repository root)
#   --root DIR             repository (default: current directory)
#
# Before scanning, the rule configuration is validated: missing rule/util/test folders, duplicate rule
# ids, and rules that ast-grep cannot load (each broken file is named). A broken configuration exits 2.
# Fingerprints are ruleId + file + hash of the whitespace-normalised match text (no line numbers), so a
# baseline survives code moving around; identical findings in one file are counted.
# Exit: 0 clean, 1 findings at or above --severity, 2 configuration or usage error.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SKILL=$(cd -P "$HERE/.." && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
# shellcheck source=../lib/sg.sh
. "$SKILL/lib/sg.sh"

root="."; cfg=""; mode=all; base=""; baseline=""; bfile=""; fmt=text; sev=error
files=(); paths=()
while (($#)); do
  case "$1" in
    --changed=*) mode=changed; base="${1#*=}"; shift ;;
    --changed)
      mode=changed; shift
      if (($#)) && [[ "$1" != -* ]] && git rev-parse --verify --quiet "$1^{commit}" >/dev/null 2>&1; then base="$1"; shift; fi ;;
    --files) mode=files; shift; while (($#)) && [[ "$1" != -* ]]; do files+=("$1"); shift; done ;;
    --baseline) baseline="$2"; shift 2 ;;
    --baseline=*) baseline="${1#*=}"; shift ;;
    --baseline-file) bfile="$2"; shift 2 ;;
    --format) fmt="$2"; shift 2 ;;
    --format=*) fmt="${1#*=}"; shift ;;
    --severity) sev="$2"; shift 2 ;;
    -c|--config) cfg="$2"; shift 2 ;;
    --root) root="$2"; shift 2 ;;
    -h|--help) sed -n '2,22p' "$0"; exit 0 ;;
    -*) aa_die "unknown option: $1 (see --help)" 2 ;;
    *) paths+=("$1"); shift ;;
  esac
done
case "$fmt" in text|json|sarif|github) ;; *) aa_die "unknown --format: $fmt" 2 ;; esac
case "$sev" in error|warning|info|hint) ;; *) aa_die "unknown --severity: $sev" 2 ;; esac
case "$baseline" in ""|write|check) ;; *) aa_die "--baseline takes write or check" 2 ;; esac

aa_need jq git
aa_sg_init
root=$(aa_root "$root")
cd "$root"
[[ -n "$cfg" ]] || cfg=sgconfig.yml
[[ -f "$cfg" ]] || aa_die "no $cfg in $root (run: aastack sg init)" 2
[[ -n "$bfile" ]] || bfile=.aastack/baseline.json
sg_validate "$cfg" || aa_die "the rule configuration is broken; fix the files named above" 2
aa_tmpdir tmp

# ------------------------------------------------------------------ targets
partial=false
if [[ "$mode" == changed ]]; then
  partial=true
  if [[ -z "$base" ]]; then
    for b in main master origin/main origin/master; do
      if git rev-parse --verify --quiet "$b^{commit}" >/dev/null; then base=$(git merge-base HEAD "$b" 2>/dev/null || true); [[ -n "$base" ]] && break; fi
    done
    [[ -n "$base" ]] || base=HEAD
  fi
  { git diff --name-only --diff-filter=ACMR "$base" -- 2>/dev/null || aa_die "cannot diff against $base" 2
    git ls-files --others --exclude-standard
  } | LC_ALL=C sort -u > "$tmp/targets"
elif [[ "$mode" == files ]]; then
  partial=true
  : > "$tmp/targets"
  for f in "${files[@]}"; do
    case "$f" in "$root"/*) f="${f#"$root"/}" ;; esac
    printf '%s\n' "$f" >> "$tmp/targets"
  done
fi
if $partial; then
  : > "$tmp/existing"
  while IFS= read -r f; do [[ -f "$f" ]] && printf '%s\n' "$f" >> "$tmp/existing"; done < "$tmp/targets"
  mv "$tmp/existing" "$tmp/targets"
  if [[ ! -s "$tmp/targets" ]]; then aa_info "no files to scan"; fi
fi

# ------------------------------------------------------------------ scan
: > "$tmp/raw.jsonl"
run_scan() { # paths...
  local rc=0
  "${AA_SG[@]}" scan -c "$cfg" --json=stream --include-metadata "$@" >> "$tmp/raw.jsonl" 2> "$tmp/err" || rc=$?
  if ((rc != 0 && rc != 1)); then cat "$tmp/err" >&2; aa_die "ast-grep scan failed (exit $rc)" 2; fi
}
if $partial; then
  batch=()
  while IFS= read -r f; do
    batch+=("$f")
    if ((${#batch[@]} >= 200)); then run_scan "${batch[@]}"; batch=(); fi
  done < "$tmp/targets"
  ((${#batch[@]} == 0)) || run_scan "${batch[@]}"
else
  ((${#paths[@]})) || paths=(.)
  run_scan "${paths[@]}"
fi

# ------------------------------------------------------------------ normalise + fingerprint
jq -c -s '
  def mod(m): . - ((. / m) | floor) * m;
  def h(mult): reduce explode[] as $c (5381; (. * mult + $c) | mod(4294967296));
  def hex8: . as $n | [range(7; -1; -1) as $i | (($n / pow(16; $i)) | floor) | mod(16)]
            | map("0123456789abcdef"[.:(. + 1)]) | join("");
  def norm: gsub("\\s+"; " ") | sub("^ "; "") | sub(" $"; "");
  map((.text | norm) as $t
    | { ruleId, severity: (.severity // "hint" | ascii_downcase), file: (.file | sub("^\\./"; "")),
        line: (.range.start.line + 1), column: (.range.start.column + 1),
        endLine: (.range.end.line + 1), endColumn: (.range.end.column + 1),
        message: (.message // ""), note: (.note // ""),
        standard: (.metadata.standard // ""), rationale: (.metadata.rationale // ""),
        text: $t, snippet: ($t[0:80]),
        fingerprint: (.ruleId + ":" + (.file | sub("^\\./"; "")) + ":" + ($t | h(33) | hex8) + ($t | h(65599) | hex8)) })
  | sort_by(.file, .line, .column, .ruleId)
' "$tmp/raw.jsonl" > "$tmp/findings.json"

# Scanned files (for merging a partial baseline).
if $partial; then jq -R . "$tmp/targets" | jq -s . > "$tmp/scope.json"; else echo null > "$tmp/scope.json"; fi

# ------------------------------------------------------------------ baseline write
if [[ "$baseline" == write ]]; then
  mkdir -p "$(dirname "$bfile")"
  [[ -f "$bfile" ]] && cp "$bfile" "$tmp/old.json" || echo '{"findings":[]}' > "$tmp/old.json"
  jq -n --slurpfile cur "$tmp/findings.json" --slurpfile old "$tmp/old.json" --slurpfile scope "$tmp/scope.json" \
        --arg now "$(aa_now)" --arg rev "$(aa_rev "$root")" '
    ($scope[0]) as $s
    | ($cur[0] | group_by(.fingerprint) | map(.[0] + {count: length} | {fingerprint, ruleId, file, count, snippet})) as $new
    | (if $s == null then [] else ($old[0].findings // [] | map(select(.file as $f | ($s | index([$f])) | not))) end) as $kept
    | ($kept + $new | sort_by(.file, .ruleId, .fingerprint)) as $all
    | {format: "aastack.sg-baseline/v1", generatedAt: $now, rev: $rev,
       total: ($all | map(.count) | add // 0), findings: $all}
  ' > "$tmp/new.json"
  mv "$tmp/new.json" "$bfile"
  aa_ok "baseline written: $bfile ($(jq '.total' "$bfile") finding(s) recorded)"
  exit 0
fi

# ------------------------------------------------------------------ baseline check
if [[ "$baseline" == check ]]; then
  [[ -f "$bfile" ]] || aa_die "no baseline at $bfile (run: aastack sg check --baseline write)" 2
  jq --slurpfile b "$bfile" '
    ($b[0].findings // [] | map({key: .fingerprint, value: .count}) | from_entries) as $allowed
    | group_by(.fingerprint)
    | map(($allowed[.[0].fingerprint] // 0) as $n | to_entries | map(.value + {new: (.key >= $n)}))
    | flatten | sort_by(.file, .line, .column, .ruleId)
  ' "$tmp/findings.json" > "$tmp/marked.json"
else
  jq 'map(. + {new: true})' "$tmp/findings.json" > "$tmp/marked.json"
fi

# ------------------------------------------------------------------ report
rank='def rank: {"error": 3, "warning": 2, "info": 1, "hint": 0}[.] // 0;'
total=$(jq 'length' "$tmp/marked.json")
newc=$(jq 'map(select(.new)) | length' "$tmp/marked.json")
failing=$(jq --arg s "$sev" "$rank"' ($s | rank) as $t | map(select(.new and ((.severity | rank) >= $t))) | length' "$tmp/marked.json")

case "$fmt" in
  json)
    jq --argjson failing "$failing" --arg s "$sev" '{summary: {total: length, new: (map(select(.new)) | length),
      baselined: (map(select(.new | not)) | length), failing: $failing, threshold: $s}, findings: .}' "$tmp/marked.json" ;;
  sarif)
    jq --arg ver "$AA_VERSION" '
      def level: {"error": "error", "warning": "warning"}[.] // "note";
      map(select(.new)) as $f
      | {"$schema": "https://json.schemastore.org/sarif-2.1.0.json", version: "2.1.0",
         runs: [{tool: {driver: {name: "ast-grep (aastack sg check)", version: $ver, informationUri: "https://ast-grep.github.io",
                  rules: ($f | group_by(.ruleId) | map(.[0] | {id: .ruleId, shortDescription: {text: .message},
                          fullDescription: {text: (if .standard != "" then .standard else .message end)},
                          help: {text: ([.standard, .rationale, .note] | map(select(. != "")) | join("\n\n"))},
                          defaultConfiguration: {level: (.severity | level)}}))}},
                 results: ($f | map({ruleId, level: (.severity | level), message: {text: .message},
                   locations: [{physicalLocation: {artifactLocation: {uri: .file},
                     region: {startLine: .line, startColumn: .column, endLine: .endLine, endColumn: .endColumn}}}],
                   partialFingerprints: {"aastack/v1": .fingerprint}}))}]}' "$tmp/marked.json" ;;
  github)
    jq -r '
      def esc: gsub("%"; "%25") | gsub("\r"; "%0D") | gsub("\n"; "%0A");
      def prop: esc | gsub(":"; "%3A") | gsub(","; "%2C");
      .[] | select(.new)
      | "::\({"error": "error", "warning": "warning"}[.severity] // "notice") file=\(.file | prop),line=\(.line),col=\(.column),endLine=\(.endLine),endColumn=\(.endColumn),title=\(.ruleId | prop)::\((.message + (if .standard != "" then " Standard: " + .standard else "" end)) | esc)"
    ' "$tmp/marked.json" ;;
  text)
    jq -r '.[] | select(.new) | "\(.file):\(.line):\(.column)  \(.severity)  \(.ruleId)  \(.message)\n    \(.snippet)"' "$tmp/marked.json" ;;
esac

summary="$total finding(s)"
[[ "$baseline" == check ]] && summary="$summary, $newc new, $((total - newc)) in baseline"
if ((failing > 0)); then
  aa_warn "$summary; $failing at or above '$sev' -> failing"
  exit 1
fi
aa_ok "$summary; none at or above '$sev'"
