#!/usr/bin/env bash
# Shared helpers for the aa-structure scripts (sourced, not run). Needs lib/common.sh first.

# Print the entries of a top-level YAML list in sgconfig.yml, one per line.
# Usage: sg_cfg_list CONFIG ruleDirs|utilDirs|testDir
# Handles block lists ("- dir"), flow lists ("[a, b]") and testConfigs items ("- testDir: dir").
sg_cfg_list() {
  awk -v key="$2" '
    function clean(s) { gsub(/^[ \t]+|[ \t]+$/, "", s); gsub(/^["\047]|["\047]$/, "", s); return s }
    /^[^ \t#]/ { inblk = 0 }
    key != "testDir" && $0 ~ "^" key ":" {
      rest = $0; sub("^" key ":[ \t]*", "", rest)
      if (rest ~ /^\[/) { gsub(/[\[\]]/, "", rest); n = split(rest, a, ","); for (i = 1; i <= n; i++) if (clean(a[i]) != "") print clean(a[i]) }
      else inblk = 1
      next
    }
    key == "testDir" && /^testConfigs:/ { inblk = 1; next }
    inblk && key != "testDir" && /^[ \t]*-[ \t]*/ { s = $0; sub(/^[ \t]*-[ \t]*/, "", s); sub(/[ \t]+#.*$/, "", s); print clean(s); next }
    inblk && key == "testDir" && /testDir:/ { s = $0; sub(/^.*testDir:[ \t]*/, "", s); sub(/[ \t]+#.*$/, "", s); print clean(s); next }
  ' "$1"
}

# Rule files under the ruleDirs of CONFIG (paths relative to the config's folder), sorted.
sg_rule_files() {
  local cfg="$1" base d
  base=$(cd "$(dirname "$cfg")" && pwd)
  sg_cfg_list "$cfg" ruleDirs | while IFS= read -r d; do
    [[ -n "$d" ]] || continue
    case "$d" in /*) ;; *) d="$base/$d" ;; esac
    [[ -d "$d" ]] && find "$d" -type f \( -name '*.yml' -o -name '*.yaml' \)
  done | LC_ALL=C sort
}

# Rule ids of one file ("id:" at column 0 in every YAML document).
sg_ids_of() { sed -n 's/^id:[ \t]*//p' "$1" | sed -e 's/[ \t]*#.*$//' -e "s/^[\"']//" -e "s/[\"']\$//"; }

# Validate a project config before scanning. Prints problems and returns 1 when broken.
#   1. duplicate rule ids across all rule files (ast-grep reports them, but a pipeline can hide it)
#   2. folders named in the config that do not exist (ast-grep exits 6)
#   3. the config loads at all; if not, each rule file is loaded on its own to name the broken one
sg_validate() {
  local cfg="$1" base tmp bad=0 f d dups err
  base=$(cd "$(dirname "$cfg")" && pwd)
  for key in ruleDirs utilDirs testDir; do
    while IFS= read -r d; do
      [[ -n "$d" ]] || continue
      case "$d" in /*) ;; *) d="$base/$d" ;; esac
      [[ -d "$d" ]] || { aa_warn "$key folder missing: $d (ast-grep refuses to load the config; create it with a .gitkeep)"; bad=1; }
    done < <(sg_cfg_list "$cfg" "$key")
  done
  dups=$(sg_rule_files "$cfg" | while IFS= read -r f; do sg_ids_of "$f" | sed "s|\$|	${f#"$base"/}|"; done \
    | awk -F'\t' '{ n[$1]++; w[$1] = w[$1] "\n    " $2 } END { for (i in n) if (n[i] > 1) printf "  %s%s\n", i, w[i] }')
  if [[ -n "$dups" ]]; then aa_warn "duplicate rule id(s):"; printf '%s\n' "$dups" >&2; bad=1; fi
  ((bad == 0)) || return 1
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/aastack-sg.XXXXXX")
  if err=$("${AA_SG[@]}" scan -c "$cfg" --json=stream "$tmp" 2>&1 >/dev/null); then rmdir "$tmp"; return 0; fi
  aa_warn "ast-grep cannot load $cfg:"
  printf '%s\n' "$err" | sed 's/^/    /' >&2
  while IFS= read -r f; do
    if ! err=$("${AA_SG[@]}" scan -r "$f" --json=stream "$tmp" 2>&1 >/dev/null); then
      printf '  broken rule file: %s\n' "${f#"$base"/}" >&2
      printf '%s\n' "$err" | grep '╰▻' | sed 's/^/      /' >&2
    fi
  done < <(sg_rule_files "$cfg")
  rmdir "$tmp" 2>/dev/null || true
  return 1
}
