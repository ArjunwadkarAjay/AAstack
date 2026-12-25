#!/usr/bin/env bash
# sg-init.sh — set up ast-grep rules in a repository (sgconfig.yml + .aastack/ rule folders).
#
# Usage: sg-init.sh [--root DIR] [--with PACK[,PACK]] [--all] [--list] [--force]
#   --with LIST   copy these library packs (rules + rule tests) into .aastack/
#   --all         copy every pack
#   --list        list the library packs and exit
#   --force       overwrite files that already exist (sgconfig.yml, copied rules)
#   --root DIR    target repository (default: current directory)
#
# Creates (never overwrites without --force):
#   sgconfig.yml            ruleDirs [.aastack/rules], testConfigs [.aastack/rule-tests], utilDirs [.aastack/utils]
#   .aastack/rules/<pack>/  rule files        .aastack/rule-tests/  <id>-test.yml files
#   .aastack/utils/         shared utility rules (a .gitkeep keeps the folder: ast-grep fails if it is missing)
#   .gitignore              gains the line .aastack/out/
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SKILL=$(cd -P "$HERE/.." && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"

root="."; packs=""; all=false; list=false; force=false
while (($#)); do
  case "$1" in
    --root) root="$2"; shift 2 ;;
    --with) packs="${packs:+$packs,}$2"; shift 2 ;;
    --all) all=true; shift ;;
    --list) list=true; shift ;;
    --force) force=true; shift ;;
    -h|--help) sed -n '2,17p' "$0"; exit 0 ;;
    *) aa_die "unknown option: $1 (see --help)" ;;
  esac
done

LIB="$SKILL/rules"
pack_names() { local d; for d in "$LIB"/*/; do basename "$d"; done; }

if $list; then
  printf '%-14s %5s  %-40s %s\n' PACK RULES LANGUAGES DESCRIPTION
  for p in $(pack_names); do
    n=$(ls "$LIB/$p"/*.yml 2>/dev/null | wc -l | tr -d ' ')
    langs=$(sed -n 's/^language: *//p' "$LIB/$p"/*.yml | sort -u | tr '\n' ' ')
    desc=$(sed -n '1s/^# *[^:]*: *//p' "$LIB/$p/README.md" 2>/dev/null)
    printf '%-14s %5s  %-40s %s\n' "$p" "$n" "$langs" "$desc"
  done
  exit 0
fi

root=$(aa_root "$root")
cd "$root"
$all && packs=$(pack_names | tr '\n' ',' | sed 's/,$//')

# 1. sgconfig.yml
cfg_body='ruleDirs:
  - .aastack/rules
testConfigs:
  - testDir: .aastack/rule-tests
utilDirs:
  - .aastack/utils'
if [[ -f sgconfig.yml ]] && ! $force; then
  if grep -q '\.aastack/rules' sgconfig.yml; then aa_info "sgconfig.yml exists"
  else aa_warn "sgconfig.yml exists without .aastack/rules; add it under ruleDirs (or rerun with --force)"; fi
else
  printf '# ast-grep project config (managed by AAstack: aastack sg init)\n%s\n' "$cfg_body" > sgconfig.yml
  aa_ok "wrote sgconfig.yml"
fi

# 2. folders (each keeps a .gitkeep so a fresh clone still has every configured folder)
for d in .aastack/rules .aastack/rule-tests .aastack/utils; do
  mkdir -p "$d"
  [[ -e "$d/.gitkeep" ]] || : > "$d/.gitkeep"
done

# 3. packs
copied=0; skipped=0
if [[ -n "$packs" ]]; then
  IFS=',' read -r -a plist <<< "$packs"
  for p in "${plist[@]}"; do
    p=$(printf '%s' "$p" | tr -d ' ')
    [[ -n "$p" ]] || continue
    [[ -d "$LIB/$p" ]] || aa_die "unknown pack: $p (packs: $(pack_names | tr '\n' ' '))"
    mkdir -p ".aastack/rules/$p"
    for f in "$LIB/$p"/*.yml; do
      id=$(basename "$f" .yml)
      for pair in "$f|.aastack/rules/$p/$id.yml" "$SKILL/rule-tests/$id-test.yml|.aastack/rule-tests/$id-test.yml"; do
        src=${pair%%|*}; dst=${pair#*|}
        [[ -f "$src" ]] || continue
        if [[ -f "$dst" ]] && ! $force; then skipped=$((skipped + 1)); continue; fi
        cp "$src" "$dst"; copied=$((copied + 1))
      done
    done
  done
  aa_ok "packs $packs: $copied file(s) copied, $skipped already present (kept)"
fi

# 4. .gitignore
if [[ -f .gitignore ]] && grep -qxF '.aastack/out/' .gitignore; then :; else
  printf '.aastack/out/\n' >> .gitignore; aa_info "added .aastack/out/ to .gitignore"
fi

# 5. validate the configuration once
aa_sg_init
mkdir -p "$(aa_out "$root")/sg-empty"
if ! err=$("${AA_SG[@]}" scan -c sgconfig.yml --json=stream "$(aa_out "$root")/sg-empty" 2>&1 >/dev/null); then
  printf '%s\n' "$err" >&2
  aa_die "the rule configuration does not load; run: aastack sg check (it names the broken rule)"
fi
aa_info "next: aastack sg test   then   aastack sg check --baseline write"
