#!/usr/bin/env bash
# dep-guard.sh — check packages before adding them: do they exist, how old are they, are they typosquats?
#
# Usage:
#   dep-guard.sh [--eco ECO] NAME...            e.g. dep-guard.sh --eco pypi requests reqeusts
#   dep-guard.sh pkg:npm/left-pad npm:lodash     purls or eco:name pairs
#   dep-guard.sh --diff [FILE|-]                 packages added in a unified diff of manifests
#                                                (default: git diff HEAD in the current repository)
#   options: --days N (new-package threshold, default 90) --strict (warnings fail) --json --offline
# Checks, per package (registries: npm, PyPI, crates.io, Go proxy, Maven Central, RubyGems,
# Packagist, NuGet, pub.dev, hex.pm):
#   ERROR  the package does not exist in its registry (hallucinated name, "slopsquatting")
#   WARN   first release less than N days ago, no repository link, only one version,
#          or the name is one edit (Damerau-Levenshtein) from a popular package in
#          references/popular/<eco>.txt without being that package
#   OK     otherwise
# Exit status: 1 when any ERROR (or any WARN with --strict), else 0.
# Background: Spracklen et al., USENIX Security 2025 — LLMs recommend non-existent packages, and
# repeat the same names, which attackers can register.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
. "$HERE/../lib/vapt.sh"

eco="npm"; days=90; strict=false; json=false; diff=""; usediff=false; items=()
while (($#)); do
  case "$1" in
    --eco) eco="$2"; shift 2 ;;
    --days) days="$2"; shift 2 ;;
    --strict) strict=true; shift ;;
    --json) json=true; shift ;;
    --offline) export AA_OFFLINE=1; shift ;;
    --diff) usediff=true; if [[ -n "${2:-}" && "${2:0:2}" != -- ]]; then diff="$2"; shift; fi; shift ;;
    -h|--help) vapt_usage "$0"; exit 0 ;;
    pkg:*) items+=("$(vapt_jq -rn --arg p "$1" 'include "vapt"; $p | purl_parse | "\(.type)\t\(purl_display)"')"); shift ;;
    *:*) items+=("${1%%:*}	${1#*:}"); shift ;;
    *) items+=("$eco	$1"); shift ;;
  esac
done
aa_need jq curl awk
aa_tmpdir tmp

if $usediff; then
  if [[ -z "$diff" ]]; then git diff HEAD > "$tmp/d.diff" 2>/dev/null || aa_die "git diff failed (pass --diff FILE)"
  elif [[ "$diff" == - ]]; then cat > "$tmp/d.diff"; else cp "$diff" "$tmp/d.diff"; fi
  while IFS= read -r l; do items+=("$l"); done < <(awk '
    /^\+\+\+ / { f = $2; sub(/^b\//, "", f); b = f; sub(/^.*\//, "", b); next }
    /^\+/ && !/^\+\+\+/ {
      l = substr($0, 2)
      if (b == "package.json" && match(l, /^[ \t]*"(@[a-z0-9._-]+\/)?[a-z0-9._-]+"[ \t]*:[ \t]*"[~^<>=*0-9x]/)) { n = l; sub(/^[ \t]*"/, "", n); sub(/".*$/, "", n); print "npm\t" n }
      else if (b ~ /^requirements.*\.(txt|in)$/ && l ~ /^[A-Za-z0-9]/) { n = l; sub(/[ \t]*[=<>!~;\[@ #].*$/, "", n); print "pypi\t" n }
      else if (b == "pyproject.toml" && match(l, /^[ \t]*"[A-Za-z0-9][A-Za-z0-9._-]*[ \t]*([=<>!~;\[]|")/)) { n = l; sub(/^[ \t]*"/, "", n); sub(/[ \t]*[=<>!~;\["].*$/, "", n); print "pypi\t" n }
      else if (b == "go.mod" && match(l, /^[ \t]*(require[ \t]+)?[a-z0-9.-]+\.[a-z]+\/[^ \t]+[ \t]+v[0-9]/)) { n = l; sub(/^[ \t]*(require[ \t]+)?/, "", n); sub(/[ \t].*$/, "", n); print "golang\t" n }
      else if (b == "Cargo.toml" && match(l, /^[A-Za-z0-9_-]+[ \t]*=[ \t]*("|\{)/)) { n = l; sub(/[ \t]*=.*$/, "", n); if (n != "name" && n != "version" && n != "edition" && n != "authors" && n != "license" && n != "description") print "cargo\t" n }
      else if ((b == "Gemfile" || b ~ /\.gemspec$/) && match(l, /(gem|dependency)[ \t(]+["\x27][A-Za-z0-9_.-]+["\x27]/)) { n = substr(l, RSTART, RLENGTH); sub(/^.*["\x27]([^"\x27]*)["\x27]$/, "&", n); gsub(/^.*[("\x27 ]["\x27]?|["\x27]$/, "", n); print "gem\t" n }
      else if (b == "composer.json" && match(l, /^[ \t]*"[a-z0-9_.-]+\/[a-z0-9_.-]+"[ \t]*:/)) { n = l; sub(/^[ \t]*"/, "", n); sub(/".*$/, "", n); if (n !~ /^(php|ext-)/) print "composer\t" n }
      else if (b == "pubspec.yaml" && match(l, /^  [a-z0-9_]+:[ \t]*[\^0-9>]/)) { n = l; sub(/^  /, "", n); sub(/:.*$/, "", n); print "pub\t" n }
      else if (b == "mix.exs" && match(l, /\{:[a-z0-9_]+,/)) { n = substr(l, RSTART + 2, RLENGTH - 3); print "hex\t" n }
      else if (b ~ /\.(cs|fs|vb)proj$/ && match(l, /Include="[^"]+"/)) { n = substr(l, RSTART + 9, RLENGTH - 10); print "nuget\t" n }
    }' "$tmp/d.diff" | sort -u)
fi
((${#items[@]})) || { aa_info "dep-guard: nothing to check"; exit 0; }

now=$(date -u +%s)
# epoch seconds of an ISO-8601 timestamp, via jq (portable; no GNU date -d).
epoch() { jq -rn --arg t "$1" '$t | sub("\\.[0-9]+"; "") | sub("(?<z>[+-][0-9]{2}):?(?<m>[0-9]{2})$"; "Z") | fromdateiso8601? // empty'; }

# lookup ECO NAME -> JSON {exists, created, versions, repo, note}
lookup() {
  local e="$1" n="$2" u rc=0 f="$tmp/r.json"
  case "$e" in
    npm) u=$(vapt_urlenc "$n"); u=${u/\%40/@}
      vapt_get "$AA_NPM_REGISTRY/$u" > "$f" 2>/dev/null || rc=$?
      ((rc)) || jq -c '{exists: true, created: .time.created, versions: (.versions | length), repo: (.repository.url // .repository // null), note: (if (.versions[."dist-tags".latest].deprecated // null) then "deprecated" else null end)}' "$f" ;;
    pypi) vapt_get "$AA_PYPI_URL/pypi/$(vapt_urlenc "$n")/json" > "$f" 2>/dev/null || rc=$?
      ((rc)) || jq -c '{exists: true, created: ([.releases[][] | .upload_time_iso_8601] | min), versions: (.releases | length),
        repo: ([(.info.project_urls // {}) | to_entries[] | .value | select(test("github.com|gitlab.com|bitbucket.org|codeberg.org"))] + [.info.home_page // empty | select(test("github.com|gitlab.com"))] | .[0] // null), note: null}' "$f" ;;
    cargo) vapt_get "$AA_CRATES_URL/api/v1/crates/$(vapt_urlenc "$n")" > "$f" 2>/dev/null || rc=$?
      ((rc)) || jq -c '{exists: true, created: .crate.created_at, versions: (.versions | length), repo: .crate.repository, note: null}' "$f" ;;
    golang) local m; m=$(printf '%s' "$n" | awk '{ s = ""; for (i = 1; i <= length($0); i++) { c = substr($0, i, 1); s = s (c ~ /[A-Z]/ ? "!" tolower(c) : c) }; print s }')
      vapt_get "$AA_GOPROXY_URL/$m/@v/list" "" text/plain > "$tmp/l.txt" 2>/dev/null || rc=$?
      if ((rc == 0)); then
        local first t; first=$(grep -v '^$' "$tmp/l.txt" | jq -Rn -L "$VAPT_LIB" -r 'include "vapt"; [inputs] | vsort | .[0] // ""')
        if [[ -z "$first" ]]; then vapt_get "$AA_GOPROXY_URL/$m/@latest" > "$f" 2>/dev/null || rc=$?; ((rc)) || jq -c --arg n "$n" '{exists: true, created: .Time, versions: 1, repo: (if ($n | test("^(github.com|gitlab.com|bitbucket.org)/")) then $n else null end), note: "pseudo-versions only"}' "$f"
        else
          t=$(vapt_get "$AA_GOPROXY_URL/$m/@v/$first.info" 2>/dev/null | jq -r '.Time // ""')
          jq -cn --arg t "$t" --arg n "$n" --argjson c "$(grep -c . "$tmp/l.txt")" '{exists: true, created: (if $t == "" then null else $t end), versions: $c, repo: (if ($n | test("^(github.com|gitlab.com|bitbucket.org|golang.org/x|gopkg.in|go.uber.org|google.golang.org|k8s.io|sigs.k8s.io|cloud.google.com|go.opentelemetry.io|go.etcd.io|go.mongodb.org|gorm.io)/")) then $n else null end), note: null}'
        fi
      fi ;;
    maven) local g a; g=${n%%:*}; a=${n#*:}
      [[ "$g" != "$n" ]] || { echo '{"exists": null, "note": "use group:artifact"}'; return 0; }
      vapt_get "$AA_MAVEN_URL/$(printf '%s' "$g" | tr '.' '/')/$a/maven-metadata.xml" "" application/xml > "$tmp/m.xml" 2>/dev/null || rc=$?
      ((rc)) || jq -cn --argjson c "$(grep -c '<version>' "$tmp/m.xml")" '{exists: true, created: null, versions: $c, repo: "n/a", note: "Maven metadata has no first-release date"}' ;;
    gem) vapt_get "$AA_RUBYGEMS_URL/api/v1/versions/$(vapt_urlenc "$n").json" > "$f" 2>/dev/null || rc=$?
      if ((rc == 0)); then
        vapt_get "$AA_RUBYGEMS_URL/api/v1/gems/$(vapt_urlenc "$n").json" > "$tmp/g.json" 2>/dev/null || echo '{}' > "$tmp/g.json"
        jq -c -s '{exists: true, created: (.[0] | map(.created_at) | min), versions: (.[0] | length), repo: (.[1].source_code_uri // ([.[1].homepage_uri // empty | select(test("github.com|gitlab.com"))] | .[0]) // null), note: null}' "$f" "$tmp/g.json"
      fi ;;
    composer) vapt_get "$AA_PACKAGIST_URL/packages/$n.json" > "$f" 2>/dev/null || rc=$?
      ((rc)) || jq -c '{exists: true, created: .package.time, versions: (.package.versions | length), repo: (.package.repository // null), note: (if .package.abandoned then "abandoned" else null end)}' "$f" ;;
    nuget) local lid; lid=$(printf '%s' "$n" | tr 'A-Z' 'a-z')
      vapt_get "$AA_NUGET_URL/v3-flatcontainer/$lid/index.json" > "$f" 2>/dev/null || rc=$?
      if ((rc == 0)); then
        local fv pub=""; fv=$(jq -r '.versions[0]' "$f")
        vapt_get "$AA_NUGET_URL/v3/registration5-semver1/$lid/$fv.json" > "$tmp/leaf.json" 2>/dev/null && pub=$(jq -r '.published // ""' "$tmp/leaf.json")
        vapt_get "$AA_NUGET_URL/v3-flatcontainer/$lid/$(jq -r '.versions[-1]' "$f")/$lid.nuspec" "" application/xml > "$tmp/n.xml" 2>/dev/null || : > "$tmp/n.xml"
        jq -cn --arg p "$pub" --argjson c "$(jq '.versions | length' "$f")" --arg r "$(sed -n 's:.*<repository[^>]*url="\([^"]*\)".*:\1:p; s:.*<projectUrl>\([^<]*\)</projectUrl>.*:\1:p' "$tmp/n.xml" | head -n 1)" \
          '{exists: true, created: (if $p == "" then null else $p end), versions: $c, repo: (if $r == "" then null else $r end), note: null}'
      fi ;;
    pub) vapt_get "$AA_PUB_URL/api/packages/$(vapt_urlenc "$n")" > "$f" 2>/dev/null || rc=$?
      ((rc)) || jq -c '{exists: true, created: (.versions | map(.published) | min), versions: (.versions | length), repo: (.latest.pubspec.repository // ([.latest.pubspec.homepage // empty | select(test("github.com|gitlab.com"))] | .[0]) // null), note: (if .isDiscontinued then "discontinued" else null end)}' "$f" ;;
    hex) vapt_get "$AA_HEX_URL/api/packages/$(vapt_urlenc "$n")" > "$f" 2>/dev/null || rc=$?
      ((rc)) || jq -c '{exists: true, created: .inserted_at, versions: (.releases | length), repo: ([(.meta.links // {}) | to_entries[] | .value | select(test("github.com|gitlab.com|bitbucket.org"))] | .[0] // null), note: (if .retirements and (.retirements | length) > 0 then "has retired releases" else null end)}' "$f" ;;
    *) echo '{"exists": null, "note": "ecosystem not supported by dep-guard"}'; return 0 ;;
  esac
  if ((rc == 4)); then echo '{"exists": false}'; elif ((rc)); then echo '{"exists": null, "note": "registry unreachable"}'; fi
}

# Popular names within edit distance 1 (Damerau-Levenshtein / optimal string alignment).
near_popular() {
  local e="$1" n="$2" list="$HERE/../references/popular/$1.txt"
  [[ -f "$list" ]] || return 0
  awk -v n="$n" -v e="$e" '
    function norm(s) { s = tolower(s); if (e == "pypi") gsub(/[-_.]+/, "-", s); return s }
    function d1(a, b,   la, lb, i, j, k, x, y) {
      la = length(a); lb = length(b)
      if (a == b) return 0
      if (la - lb > 1 || lb - la > 1) return 2
      if (la == lb) {
        for (i = 1; i <= la && substr(a, i, 1) == substr(b, i, 1); i++) ;
        if (substr(a, i + 1) == substr(b, i + 1)) return 1
        if (i < la && substr(a, i, 1) == substr(b, i + 1, 1) && substr(a, i + 1, 1) == substr(b, i, 1) && substr(a, i + 2) == substr(b, i + 2)) return 1
        return 2
      }
      if (la < lb) { x = a; a = b; b = x; x = la; la = lb; lb = x }
      for (i = 1; i <= lb && substr(a, i, 1) == substr(b, i, 1); i++) ;
      return (substr(a, i + 1) == substr(b, i)) ? 1 : 2
    }
    BEGIN { m = norm(n) }
    { p = norm($0); if (p == "") next; if (p == m) { exact = 1; exit } if (length(m) >= 4 && length(p) >= 4 && d1(m, p) == 1) hits = hits (hits ? "," : "") $0 }
    END { if (!exact && hits != "") print hits }' "$list"
}

: > "$tmp/out.jsonl"
for it in "${items[@]}"; do
  e=${it%%	*}; n=${it#*	}
  r=$(lookup "$e" "$n")
  near=$(near_popular "$e" "$n")
  created=$(jq -r '.created // ""' <<<"$r")
  age=""; [[ -n "$created" ]] && { s=$(epoch "$created"); [[ -n "$s" ]] && age=$(( (now - s) / 86400 )); }
  jq -c --arg e "$e" --arg n "$n" --arg near "$near" --arg age "$age" --argjson days "$days" '
    . as $r
    | ([ if $r.exists == false then {level: "ERROR", msg: "not found in the \($e) registry (hallucinated or private name?)"} else empty end,
         if $r.exists == null then {level: "WARN", msg: ($r.note // "could not check")} else empty end,
         if $r.exists and $age != "" and ($age | tonumber) < $days then {level: "WARN", msg: "first released \($age) days ago"} else empty end,
         if $r.exists and ($r.repo // null) == null then {level: "WARN", msg: "no source repository link"} else empty end,
         if $r.exists and ($r.versions // 0) == 1 then {level: "WARN", msg: "only one version published"} else empty end,
         if $r.exists and ($r.note // null) != null and $r.note != "Maven metadata has no first-release date" then {level: "WARN", msg: $r.note} else empty end,
         if $near != "" then {level: (if $r.exists == false then "ERROR" else "WARN" end), msg: "one edit away from popular package(s): \($near) — typosquat?"} else empty end ]) as $p
    | {ecosystem: $e, name: $n, status: (if any($p[]; .level == "ERROR") then "ERROR" elif ($p | length) > 0 then "WARN" else "OK" end),
       exists: $r.exists, age_days: (if $age == "" then null else ($age | tonumber) end), versions: ($r.versions // null), repo: ($r.repo // null),
       problems: [$p[].msg]}' <<<"$r" >> "$tmp/out.jsonl"
done
if $json; then jq -s . "$tmp/out.jsonl"
else jq -r '"\(.status)\t\(.ecosystem):\(.name)\t" + (if (.problems | length) > 0 then (.problems | join("; ")) else "exists, \(.versions // "?") versions, \(.age_days // "?") days old" end)' "$tmp/out.jsonl"; fi
if jq -e -s 'any(.[]; .status == "ERROR")' "$tmp/out.jsonl" >/dev/null; then exit 1; fi
if $strict && jq -e -s 'any(.[]; .status == "WARN")' "$tmp/out.jsonl" >/dev/null; then exit 1; fi
exit 0
