#!/usr/bin/env bash
# sg-test.sh — run the repository's ast-grep rule tests (`ast-grep test`), snapshot checks off by default.
#
# Usage: sg-test.sh [--snapshots] [--root DIR] [ast-grep test options...]
#   --snapshots   also compare snapshots (otherwise --skip-snapshot-tests is added)
#   -f REGEX      only rules whose id matches (passed through, like every other ast-grep test option)
# Also warns about rules that have no test file. With no test files at all it warns and exits 0.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SKILL=$(cd -P "$HERE/.." && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
# shellcheck source=../lib/sg.sh
. "$SKILL/lib/sg.sh"

root="."; snap=false; cfg=""; pass=()
while (($#)); do
  case "$1" in
    --snapshots) snap=true; shift ;;
    --root) root="$2"; shift 2 ;;
    -c|--config) cfg="$2"; shift 2 ;;
    -U|--update-all|-i|--interactive) snap=true; pass+=("$1"); shift ;;
    -h|--help) sed -n '2,7p' "$0"; exit 0 ;;
    *) pass+=("$1"); shift ;;
  esac
done
aa_sg_init
root=$(aa_root "$root")
cd "$root"
[[ -n "$cfg" ]] || cfg=sgconfig.yml
[[ -f "$cfg" ]] || aa_die "no $cfg in $root (run: aastack sg init)"
sg_validate "$cfg" || aa_die "the rule configuration is broken; fix the files named above" 2

# Rules without tests.
tests=$(sg_cfg_list "$cfg" testDir | while IFS= read -r d; do [[ -d "$d" ]] && find "$d" -type f \( -name '*.yml' -o -name '*.yaml' \) -not -path '*/__snapshots__/*'; done)
tested=$(printf '%s\n' "$tests" | while IFS= read -r f; do [[ -n "$f" ]] && sg_ids_of "$f"; done | sort -u)
missing=$(sg_rule_files "$cfg" | while IFS= read -r f; do sg_ids_of "$f"; done | sort -u | while IFS= read -r i; do
  printf '%s\n' "$tested" | grep -qxF "$i" || printf '%s\n' "$i"; done)
[[ -z "$missing" ]] || aa_warn "rules without tests: $(printf '%s' "$missing" | tr '\n' ' ')"
if [[ -z "$tests" ]]; then aa_warn "no rule tests found (add <id>-test.yml files to the testDir)"; exit 0; fi

$snap || pass=(--skip-snapshot-tests "${pass[@]}")
exec "${AA_SG[@]}" test -c "$cfg" "${pass[@]}"
