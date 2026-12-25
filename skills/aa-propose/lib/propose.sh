#!/usr/bin/env bash
# propose.sh — helpers shared by the aa-propose scripts. Source it after lib/common.sh:
#   . "$HERE/../lib/propose.sh"
# Needs $SKILL (the skills/aa-propose directory).

# jq with the aa-propose library on the module path (include "proposal";).
ap_jq() { jq -L "$SKILL/lib" "$@"; }

# Target repository: an explicit --root is used as given, else the git top-level of the current directory.
ap_root() { if [[ -n "$1" ]]; then [[ -d "$1" ]] || aa_die "not a directory: $1"; aa_abspath "$1"; else aa_root .; fi; }

# Default graph of a repository (prints nothing when there is none).
ap_default_graph() {
  local g="${AA_OUT:-$1/.aastack/out}/graph.json"
  if [[ -f "$g" ]]; then printf '%s\n' "$g"; fi
}

# Fail unless the file is a JSON object.
ap_check_json() {
  [[ -f "$1" ]] || aa_die "no such file: $1"
  jq -e 'type == "object"' "$1" >/dev/null 2>&1 || aa_die "$1 is not a JSON object"
}

# EARS rows of docs/ears/*.md as JSON: [{id, text, verified_by, file, line}]. Reads the ID, Requirement and "Verified by" columns
# of every table whose header has an ID column (escaped pipes "\|" inside cells are kept).
ap_ears_json() {
  local root="$1" files=()
  local f
  for f in "$root"/docs/ears/*.md; do if [[ -f "$f" ]]; then files+=("$f"); fi; done
  if ((${#files[@]} == 0)); then printf 'null\n'; return 0; fi
  awk '
  function trim(s) { gsub(/^[ \t`*]+|[ \t`*]+$/, "", s); return s }
  function strip(s) { gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
  FNR == 1 { idc = 0; vbc = 0; rqc = 0 }
  /^[ \t]*\|/ {
    line = $0; gsub(/\\\|/, "\001", line)
    n = split(line, cell, "|")
    hdr = 0
    for (i = 2; i < n; i++) { c = tolower(trim(cell[i])); if (c == "id") { idc = i; hdr = 1 } }
    if (hdr) { vbc = 0; rqc = 0; for (i = 2; i < n; i++) { c = tolower(trim(cell[i])); if (c ~ /^verified/) vbc = i; if (c == "requirement") rqc = i }; next }
    if (line ~ /^[ \t]*\|[ \t:|-]+$/) next
    if (!idc) next
    id = trim(cell[idc]); vb = (vbc ? strip(cell[vbc]) : ""); rq = (rqc ? strip(cell[rqc]) : "")
    gsub(/\001/, "|", vb); gsub(/\001/, "|", rq); gsub(/\t/, " ", vb); gsub(/\t/, " ", rq)
    if (id ~ /^[A-Z][A-Z0-9]*-[0-9]+$/) printf "%s\t%s\t%s\t%d\t%s\n", id, vb, FILENAME, FNR, rq
  }' "${files[@]}" \
  | jq -R -s --arg root "$root/" 'split("\n") | map(select(length > 0) | split("\t")
      | {id: .[0], text: (.[4] // ""), verified_by: .[1], file: (.[2] | ltrimstr($root)), line: (.[3] | tonumber)})'
}

# Next free proposal id in a directory: P-0001, P-0002, ...
ap_next_id() {
  local dir="$1" max=0 f b n
  for f in "$dir"/P-*.json; do
    [[ -e "$f" ]] || continue
    b=$(basename "$f"); n=${b#P-}; n=${n%%-*}; n=${n%%.*}
    [[ "$n" =~ ^[0-9]+$ ]] || continue
    n=$((10#$n)); if ((n > max)); then max=$n; fi
  done
  printf 'P-%04d\n' $((max + 1))
}

# File-name slug of a title.
ap_slug() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//' | cut -c1-48 | sed -E 's/-+$//'
}

# Review file that belongs to a proposal file (docs/proposals/<id>.review.json), if it exists.
ap_review_for() {
  local file="$1" id
  id=$(jq -r '.id // empty' "$file" 2>/dev/null)
  if [[ -n "$id" && -f "$(dirname "$file")/$id.review.json" ]]; then printf '%s\n' "$(dirname "$file")/$id.review.json"; fi
}
