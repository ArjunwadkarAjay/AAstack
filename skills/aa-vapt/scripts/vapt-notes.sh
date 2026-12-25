#!/usr/bin/env bash
# vapt-notes.sh — release notes between two versions, with breaking-change lines flagged.
#
# Usage: vapt-notes.sh --from V --to V [--purl PURL] [--repo URL] [--name NAME]
#                      [--changelog FILE] [--releases FILE] [--json] [--offline]
#   --from V / --to V   installed version / target version: sections with from < v <= to are kept
#   --purl PURL         find sources through purl-repo.sh (registry artifact, repository)
#   --repo URL          upstream repository (https://github.com/o/r) when there is no purl
#   --changelog FILE    use this CHANGELOG / HISTORY / NEWS file
#   --releases FILE     use this GitHub releases JSON (GET /repos/{o}/{r}/releases)
#   --json              print {source, from, to, sections[{version, flagged[]}], flagged[], markdown}
# Sources tried in order: --changelog, --releases, the changelog shipped inside the target
# version's registry artifact (npm tgz, crate, gem, sdist, Go module zip, pub archive, nupkg
# releaseNotes), GitHub releases (AA_GITHUB_API, GITHUB_TOKEN), raw CHANGELOG files (AA_GITHUB_RAW).
# Versions are ordered with sort -V. Tag prefixes v, <name>@, <name>- and release- are stripped.
# Flagged: BREAKING, deprecated, removed, renamed, dropped support, no longer, incompatible,
# migration, semver-major, "major", IMPORTANT.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
. "$HERE/../lib/vapt.sh"

from=""; to=""; purl=""; repo=""; name=""; changelog=""; releases=""; json=false
while (($#)); do
  case "$1" in
    --from) from="${2#v}"; shift 2 ;;
    --to) to="${2#v}"; shift 2 ;;
    --purl) purl="$2"; shift 2 ;;
    --repo) repo="$2"; shift 2 ;;
    --name) name="$2"; shift 2 ;;
    --changelog) changelog="$2"; shift 2 ;;
    --releases) releases="$2"; shift 2 ;;
    --json) json=true; shift ;;
    --offline) export AA_OFFLINE=1; shift ;;
    -h|--help) vapt_usage "$0"; exit 0 ;;
    *) aa_die "unknown option: $1" ;;
  esac
done
[[ -n "$from" && -n "$to" ]] || aa_die "--from and --to are required"
aa_need jq awk
aa_tmpdir tmp
if [[ -n "$purl" ]]; then
  [[ -n "$name" ]] || name=$(vapt_jq -rn --arg p "$purl" 'include "vapt"; $p | purl_parse | .name')
  tpurl=$(vapt_jq -rn --arg p "$purl" --arg v "$to" 'include "vapt"; $p | purl_parse | .version = (if .type == "golang" then "v" + ($v | ltrimstr("v")) else $v end) | purl_build')
  bash "$HERE/purl-repo.sh" "$tpurl" > "$tmp/repo.json" 2>/dev/null || echo '{}' > "$tmp/repo.json"
  [[ -n "$repo" ]] || repo=$(jq -r '.repo // ""' "$tmp/repo.json")
fi

# Sort versions with sort -V (fallback: the jq comparator).
# sort -V puts 3.0.0.rc1 after 3.0.0, so versions with letters use the jq comparator (pre-releases first).
vsort() {
  local in; in=$(cat)
  if ! grep -q '[A-Za-z]' <<<"$in" && printf '1.10\n1.9\n' | sort -V >/dev/null 2>&1; then printf '%s\n' "$in" | sort -V -u
  else printf '%s\n' "$in" | jq -Rn -L "$VAPT_LIB" -r 'include "vapt"; [inputs | select(. != "")] | unique | vsort[]'; fi
}

flagre='breaking|deprecat|remov|renam|drop(ped|s|ping)? (support|node|python)|no longer|incompatib|migrat|semver-major|[^a-z]major[^a-z]|important:|⚠'

# Slice a changelog file: prints "version<TAB>text" lines of the kept sections.
slice_changelog() {
  local f="$1"
  awk '
    function ver(s,   t) { if (match(s, /[0-9]+\.[0-9]+(\.[0-9]+)?([-.][0-9A-Za-z]+[0-9A-Za-z.]*)?/)) { t = substr(s, RSTART, RLENGTH); sub(/\.$/, "", t); return t } return "" }
    { line[NR] = $0 }
    END {
      for (i = 1; i <= NR; i++) {
        l = line[i]; n = (i < NR) ? line[i + 1] : ""; h = 0
        if (l ~ /^#{1,6}[ \t]/) h = 1
        else if (n ~ /^(=+|-+)[ \t]*$/ && l !~ /^[ \t]*$/ && length(l) < 80) h = 1
        else if (l ~ /^\*\*\[?v?[0-9]+\.[0-9]/) h = 1
        else if (l ~ /^\[?v?[0-9]+\.[0-9]+[^ ]*\]?([ \t]|$)/ && length(l) < 80) h = 1
        else if (tolower(l) ~ /^(version|release)[ \t]+v?[0-9]/) h = 1
        v = h ? ver(l) : ""
        if (v != "") cur = v
        if (cur != "") print cur "\t" l
      }
    }' "$f"
}
# GitHub releases JSON -> "version<TAB>text" lines.
releases_lines() {
  jq -r --arg n "$name" '
    [.[] | select((.draft // false) | not)] as $r
    | ($r | map(.tag_name) | map(select(startswith($n + "@") or startswith($n + "-v") or startswith($n + "-")))) as $own
    | $r[] | .tag_name as $t
    | select(($own | length) == 0 or ($own | index($t) != null))
    | ($t | sub("^" + ($n | gsub("(?<c>[.+*?()\\[\\]^$|/\\\\])"; "\\\(.c)")) + "[@-]"; "") | sub("^(release|rel)[-_/]?"; "") | sub("^[vV]"; "")) as $v
    | ("## " + $t + (if .name and .name != $t then " — " + .name else "" end) + (if .published_at then " (" + (.published_at | .[0:10]) + ")" else "" end)), ((.body // "") | split("\n")[] | sub("\r$"; ""))
    | "\($v)\t\(.)"' "$1"
}
# Changelog shipped in the target version's registry artifact.
from_artifact() {
  local url ext member
  url=$(jq -r '.artifact_url // ""' "$tmp/repo.json" 2>/dev/null)
  [[ -n "$url" ]] || return 1
  case "$url" in *.zip|*.nupkg|*.whl) ext=zip ;; *.gem) ext=gem ;; *) ext=tgz ;; esac
  vapt_download "$url" "$tmp/art" >/dev/null 2>&1 || return 1
  mkdir -p "$tmp/ax"
  if [[ "$ext" == gem ]]; then
    tar -xf "$tmp/art" -C "$tmp/ax" data.tar.gz 2>/dev/null || return 1
    mv "$tmp/ax/data.tar.gz" "$tmp/art"; ext=tgz
  fi
  if [[ "$ext" == zip ]]; then
    command -v unzip >/dev/null 2>&1 || { aa_warn "unzip not installed: cannot read $url"; return 1; }
    member=$(unzip -Z1 "$tmp/art" 2>/dev/null | awk -F/ 'tolower($NF) ~ /^(changelog|changes|history|news|releases|release-notes|release_notes)(\.(md|markdown|rst|txt))?$/ { print NF "\t" $0 }' | sort -n | head -n 1 | cut -f2)
    if [[ -n "$member" ]]; then unzip -p "$tmp/art" "$member" > "$tmp/CHANGES" 2>/dev/null; src="artifact:$url#$member"; return 0; fi
    member=$(unzip -Z1 "$tmp/art" 2>/dev/null | grep -E '\.nuspec$' | head -n 1)
    if [[ -n "$member" ]]; then
      unzip -p "$tmp/art" "$member" | tr -d '\r' | awk '/<releaseNotes>/ { p = 1 } p { print } /<\/releaseNotes>/ { exit }' | sed 's/<[^>]*releaseNotes>//g' > "$tmp/rn.txt"
      [[ -s "$tmp/rn.txt" ]] || return 1
      { printf '## %s\n' "$to"; cat "$tmp/rn.txt"; } > "$tmp/CHANGES"; src="artifact:$url#releaseNotes"; return 0
    fi
    return 1
  fi
  member=$(tar -tzf "$tmp/art" 2>/dev/null | awk -F/ 'tolower($NF) ~ /^(changelog|changes|history|news|releases|release-notes|release_notes)(\.(md|markdown|rst|txt))?$/ { print NF "\t" $0 }' | sort -n | head -n 1 | cut -f2)
  [[ -n "$member" ]] || return 1
  tar -xzf "$tmp/art" -C "$tmp/ax" "$member" 2>/dev/null || return 1
  cp "$tmp/ax/$member" "$tmp/CHANGES"; src="artifact:$url#$member"
}

src=""; : > "$tmp/lines.tsv"
if [[ -n "$changelog" ]]; then [[ -f "$changelog" ]] || aa_die "no such file: $changelog"; slice_changelog "$changelog" > "$tmp/lines.tsv"; src="changelog:$changelog"
elif [[ -n "$releases" ]]; then [[ -f "$releases" ]] || aa_die "no such file: $releases"; releases_lines "$releases" > "$tmp/lines.tsv"; src="releases:$releases"
elif [[ -n "$purl" ]] && from_artifact; then slice_changelog "$tmp/CHANGES" > "$tmp/lines.tsv"
elif [[ "$repo" == https://github.com/* ]]; then
  or=${repo#https://github.com/}
  if vapt_get "$AA_GITHUB_API/repos/$or/releases?per_page=100" > "$tmp/rel.json" 2>/dev/null && [[ "$(jq 'length' "$tmp/rel.json")" -gt 0 ]]; then
    releases_lines "$tmp/rel.json" > "$tmp/lines.tsv"; src="github-releases:$repo"
  else
    for f in CHANGELOG.md HISTORY.md History.md CHANGES.md NEWS.md CHANGELOG.rst CHANGES.rst RELEASES.md; do
      if vapt_get "$AA_GITHUB_RAW/$or/HEAD/$f" "" text/plain > "$tmp/CHANGES" 2>/dev/null; then slice_changelog "$tmp/CHANGES" > "$tmp/lines.tsv"; src="raw:$repo/$f"; break; fi
    done
  fi
fi

# Keep sections with from < version <= to (ordering by sort -V).
cut -f1 "$tmp/lines.tsv" | sort -u > "$tmp/vers.txt"
{ cat "$tmp/vers.txt"; echo "$from"; echo "$to"; } | vsort > "$tmp/order.txt"
awk -v f="$from" -v t="$to" -F'\t' 'NR == FNR { r[$0] = FNR; next }
  { if (r[$1] > r[f] && r[$1] <= r[t]) print }' "$tmp/order.txt" "$tmp/lines.tsv" > "$tmp/kept.tsv"

if $json; then
  jq -Rn --arg src "${src:-none}" --arg from "$from" --arg to "$to" --arg re "$flagre" '
    [inputs | split("\t") | {v: .[0], t: (.[1:] | join("\t"))}] as $l
    | ($l | group_by(.v) | map({version: .[0].v, lines: (map(.t) | length),
         flagged: [.[].t | select(ascii_downcase | test($re)) | gsub("^\\s+"; "") | .[0:240]]})) as $s
    | {source: $src, from: $from, to: $to, sections: $s, flagged: [$s[].flagged[]],
       markdown: ($l | map(.t) | join("\n"))}' "$tmp/kept.tsv"
else
  [[ -n "$src" ]] || { aa_warn "no release notes found (give --changelog, --releases, --purl or --repo)"; exit 0; }
  printf '<!-- source: %s; versions > %s and <= %s -->\n' "$src" "$from" "$to"
  cut -f2- "$tmp/kept.tsv" | awk -v re="$flagre" '{ l = tolower($0); if (l ~ re && l !~ /^#/) print $0 "   <!-- FLAG -->"; else print }'
fi
