#!/usr/bin/env bash
# sg-new-rule.sh — scaffold an ast-grep rule and its rule-test file from a plain-language standard.
#
# Usage: sg-new-rule.sh --id ID --lang LANG --message TEXT --standard TEXT [options]
#   --id ID            rule id, unique in the repository, e.g. no-direct-fetch-ts
#   --lang LANG        ast-grep language id (TypeScript, Tsx, JavaScript, Python, Go, Java, Rust, ...)
#   --message TEXT     one-line message shown at each finding ($VARS from the pattern are allowed)
#   --standard TEXT    the coding standard in plain words (metadata.standard; shown in docs/standards.md)
#   --pattern CODE     ast-grep pattern, e.g. 'fetch($$$ARGS)' (else a TODO kind rule is written)
#   --kind KIND        match a node kind instead of a pattern (find kinds with: aastack sg explain)
#   --severity LEVEL   warning (default: new rules start as warnings) | error | info | hint
#   --rationale TEXT   why the standard exists (metadata.rationale)
#   --aa-standard KEY  key shared by the per-language variants of one standard (default: id minus -<lang>)
#   --valid CODE       a snippet that follows the standard (repeatable)
#   --invalid CODE     a snippet that breaks it (repeatable)
#   --dir DIR          rules folder (default: .aastack/rules)   --test-dir DIR (default: .aastack/rule-tests)
#   --force            overwrite existing files      --root DIR   repository (default: current directory)
#
# Always writes both <dir>/<id>.yml and <test-dir>/<id>-test.yml, then checks that the rule loads and,
# when snippets were given, runs `ast-grep test` for this rule. Promote to error once the rule is quiet.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"

root="."; id=""; lang=""; msg=""; std=""; pat=""; kind=""; sev=warning; why=""; key=""
dir=.aastack/rules; tdir=.aastack/rule-tests; force=false; valid=(); invalid=()
while (($#)); do
  case "$1" in
    --id) id="$2"; shift 2 ;;
    --lang) lang="$2"; shift 2 ;;
    --message) msg="$2"; shift 2 ;;
    --standard) std="$2"; shift 2 ;;
    --pattern) pat="$2"; shift 2 ;;
    --kind) kind="$2"; shift 2 ;;
    --severity) sev="$2"; shift 2 ;;
    --rationale) why="$2"; shift 2 ;;
    --aa-standard) key="$2"; shift 2 ;;
    --valid) valid+=("$2"); shift 2 ;;
    --invalid) invalid+=("$2"); shift 2 ;;
    --dir) dir="$2"; shift 2 ;;
    --test-dir) tdir="$2"; shift 2 ;;
    --force) force=true; shift ;;
    --root) root="$2"; shift 2 ;;
    -h|--help) sed -n '2,21p' "$0"; exit 0 ;;
    *) aa_die "unknown option: $1 (see --help)" ;;
  esac
done
[[ -n "$id" && -n "$lang" && -n "$msg" && -n "$std" ]] || aa_die "--id, --lang, --message and --standard are required (see --help)"
[[ "$id" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || aa_die "rule id may only use letters, digits, '.', '_' and '-'"
case "$sev" in error|warning|info|hint) ;; *) aa_die "unknown --severity: $sev" ;; esac
found=false
for l in "${AA_ALL_LANGS[@]}"; do
  if [[ "$(printf '%s' "$l" | tr '[:upper:]' '[:lower:]')" == "$(printf '%s' "$lang" | tr '[:upper:]' '[:lower:]')" ]]; then lang="$l"; found=true; fi
done
$found || aa_die "unknown language: $lang (one of: ${AA_ALL_LANGS[*]})"
[[ -n "$key" ]] || key=$(printf '%s' "$id" | sed -E 's/-(ts|tsx|js|jsx|py|go|java|kt|cs|rs|rb|php|swift|c|cpp|scala|lua|ex|hs|sh|dart|sol|nix|hcl|html|css|json|yaml)$//')

root=$(aa_root "$root")
cd "$root"
rule_file="$dir/$id.yml"; test_file="$tdir/$id-test.yml"
for f in "$rule_file" "$test_file"; do
  [[ ! -e "$f" ]] || $force || aa_die "$f exists (use --force to overwrite)"
done
if grep -rqs --include='*.yml' --include='*.yaml' -E "^id:[[:space:]]*['\"]?$id['\"]?[[:space:]]*$" "$dir" 2>/dev/null && ! $force; then
  aa_die "rule id $id is already used under $dir"
fi
mkdir -p "$dir" "$tdir"

# YAML single-quoted scalar.
q() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/''/g")"; }
# YAML double-quoted scalar (for code snippets: keeps newlines as \n).
dq() { printf '"%s"' "$(printf '%s' "$1" | awk 'BEGIN { ORS = "" } { gsub(/\\/, "\\\\"); gsub(/"/, "\\\""); gsub(/\t/, "\\t"); if (NR > 1) print "\\n"; print }')"; }

{
  printf 'id: %s\nlanguage: %s\nseverity: %s\nmessage: %s\n' "$id" "$lang" "$sev" "$(q "$msg")"
  printf 'metadata:\n  aa_standard: %s\n  standard: %s\n  rationale: %s\n' "$key" "$(q "$std")" "$(q "${why:-TODO: why this standard exists}")"
  printf 'rule:\n'
  if [[ -n "$pat" ]]; then printf '  pattern: %s\n' "$(q "$pat")"
  elif [[ -n "$kind" ]]; then printf '  kind: %s\n' "$kind"
  else printf '  # TODO: describe the code that breaks the standard (aastack sg explain shows node kinds)\n  pattern: TODO_REPLACE_WITH_PATTERN\n'
  fi
} > "$rule_file"

{
  printf 'id: %s\nvalid:\n' "$id"
  if ((${#valid[@]})); then for v in "${valid[@]}"; do printf '  - %s\n' "$(dq "$v")"; done
  else printf '  - "TODO: code that follows the standard"\n'; fi
  printf 'invalid:\n'
  if ((${#invalid[@]})); then for v in "${invalid[@]}"; do printf '  - %s\n' "$(dq "$v")"; done
  else printf '  - "TODO: code that breaks the standard"\n'; fi
} > "$test_file"
aa_ok "wrote $rule_file and $test_file"

aa_sg_init
aa_tmpdir tmp
if ! err=$("${AA_SG[@]}" scan -r "$rule_file" --json=stream "$tmp" 2>&1 >/dev/null); then
  printf '%s\n' "$err" >&2
  aa_die "the new rule does not load; fix $rule_file"
fi
if ((${#valid[@]} || ${#invalid[@]})); then
  cfg="$root/sgconfig.yml"
  if [[ ! -f "$cfg" ]]; then
    cfg="$tmp/sgconfig.yml"
    printf 'ruleDirs:\n  - %s\ntestConfigs:\n  - testDir: %s\n' "$root/$dir" "$root/$tdir" > "$cfg"
  fi
  [[ -n "$pat$kind" ]] || { aa_warn "no --pattern/--kind yet: edit $rule_file, then run: aastack sg test -f '^$id\$'"; exit 0; }
  "${AA_SG[@]}" test -c "$cfg" --skip-snapshot-tests -f "^$id\$" || aa_die "rule test failed: adjust the rule or the snippets"
else
  aa_warn "add valid/invalid snippets to $test_file, then run: aastack sg test -f '^$id\$'"
fi
