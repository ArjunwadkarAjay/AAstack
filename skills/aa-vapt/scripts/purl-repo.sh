#!/usr/bin/env bash
# purl-repo.sh — map a package URL to its upstream repository, homepage, changelog and registry page.
#
# Usage: purl-repo.sh [--offline] <purl>...
# Output: one JSON object per purl:
#   {purl, repo, homepage, registry_url, latest, changelog_candidates[], artifact_url, source}
# repo is normalised to https://<host>/<owner>/<name> when it is on GitHub, GitLab or Bitbucket.
# Registries: npm, PyPI, crates.io, Go module proxy (+ module-path rules), Maven Central (POM <scm>),
# RubyGems, Packagist, NuGet (registration + nuspec <repository>), pub.dev, hex.pm, Hackage,
# CocoaPods (trunk, then CDN podspec); github/bitbucket/swift purls map directly.
# Fallbacks when the registry gives no repository: deps.dev v3, then ecosyste.ms.
# Base URLs: AA_NPM_REGISTRY AA_PYPI_URL AA_CRATES_URL AA_GOPROXY_URL AA_MAVEN_URL AA_RUBYGEMS_URL
#   AA_PACKAGIST_URL AA_NUGET_URL AA_PUB_URL AA_HEX_URL AA_HACKAGE_URL AA_COCOAPODS_TRUNK
#   AA_COCOAPODS_CDN AA_DEPSDEV_URL AA_ECOSYSTEMS_URL (see lib/vapt.sh).
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
. "$HERE/../lib/vapt.sh"

args=()
while (($#)); do
  case "$1" in
    --offline) export AA_OFFLINE=1; shift ;;
    -h|--help) vapt_usage "$0"; exit 0 ;;
    *) args+=("$1"); shift ;;
  esac
done
((${#args[@]})) || aa_die "usage: purl-repo.sh <purl>..."
aa_need jq curl
aa_tmpdir tmp

# Normalise a repository URL (git+https, git://, ssh, .git, trees) on stdin to https://host/owner/name.
NORM='def repo_norm:
  if . == null or . == "" then null else
  tostring | sub("^git\\+"; "") | sub("^git://"; "https://") | sub("^ssh://git@"; "https://") | sub("^git@(?<h>[^:]+):"; "https://\(.h)/")
  | sub("^http://"; "https://") | sub("\\.git$"; "") | sub("/$"; "")
  | if test("^https://(www\\.)?(github\\.com|gitlab\\.com|bitbucket\\.org|codeberg\\.org)/") then
      capture("^https://(www\\.)?(?<h>[^/]+)/(?<o>[^/#?]+)/(?<r>[^/#?]+)") as $c | "https://\($c.h)/\($c.o)/\($c.r | sub("\\.git$"; ""))"
    elif test("^https?://") then . else null end end;'

one() {
  local purl="$1" p type ns name ver disp body src="registry" e n j=""
  p=$(vapt_jq -c -n --arg p "$purl" 'include "vapt"; $p | purl_parse | . + {disp: purl_display}') || { aa_warn "invalid purl: $purl"; return 0; }
  type=$(jq -r .type <<<"$p"); ns=$(jq -r '.namespace // ""' <<<"$p"); name=$(jq -r .name <<<"$p"); ver=$(jq -r '.version // ""' <<<"$p"); disp=$(jq -r .disp <<<"$p")
  echo '{}' > "$tmp/r.json"
  case "$type" in
    npm)
      e=$(vapt_urlenc "$disp"); e=${e/\%40/@}
      if vapt_get "$AA_NPM_REGISTRY/$e" > "$tmp/d.json" 2>/dev/null; then
        jq --arg v "$ver" --arg n "$disp" '(."dist-tags".latest) as $l | (.versions[($v | if . == "" then $l else . end)] // .versions[$l] // {}) as $x
          | {repo: ($x.repository.url // $x.repository // .repository.url // .repository), homepage: ($x.homepage // .homepage),
             registry_url: "https://www.npmjs.com/package/\($n)", latest: $l, artifact_url: ($x.dist.tarball // null)}' "$tmp/d.json" > "$tmp/r.json"
      fi ;;
    pypi)
      if vapt_get "$AA_PYPI_URL/pypi/$(vapt_urlenc "$name")/json" > "$tmp/d.json" 2>/dev/null; then
        jq --arg v "$ver" '.info as $i | ($i.project_urls // {}) as $u
          | ([$u | to_entries[] | select(.key | test("(?i)source|repo|code|github|gitlab")) | .value] + [$u | to_entries[] | .value | select(test("github.com|gitlab.com|bitbucket.org"))] + [$i.home_page // empty | select(test("github.com|gitlab.com|bitbucket.org"))]) as $rc
          | {repo: ($rc[0] // null), homepage: ($i.home_page // $u.Homepage // $u.homepage // null), registry_url: ($i.package_url // $i.project_url),
             latest: $i.version, changelog_url: ([$u | to_entries[] | select(.key | test("(?i)change|release|history|news")) | .value] | .[0] // null),
             artifact_url: ((.releases[$v] // []) | map(select(.packagetype == "sdist")) | .[0].url // null)}' "$tmp/d.json" > "$tmp/r.json"
      fi ;;
    cargo)
      if vapt_get "$AA_CRATES_URL/api/v1/crates/$(vapt_urlenc "$name")" > "$tmp/d.json" 2>/dev/null; then
        jq --arg v "$ver" --arg s "$AA_CRATES_STATIC" '.crate as $c | {repo: $c.repository, homepage: ($c.homepage // $c.documentation), registry_url: "https://crates.io/crates/\($c.id)",
          latest: ($c.max_stable_version // $c.max_version), artifact_url: (if $v != "" then "\($s)/crates/\($c.id)/\($c.id)-\($v).crate" else null end)}' "$tmp/d.json" > "$tmp/r.json"
      fi ;;
    golang)
      local mod="$disp" emod
      emod=$(printf '%s' "$mod" | awk '{ s = ""; for (i = 1; i <= length($0); i++) { c = substr($0, i, 1); if (c ~ /[A-Z]/) s = s "!" tolower(c); else s = s c }; print s }')
      j=$(vapt_get "$AA_GOPROXY_URL/$emod/@latest" 2>/dev/null || true)
      jq -n --arg m "$mod" --argjson l "${j:-null}" --arg p "$AA_GOPROXY_URL/$emod" --arg v "$ver" '
        ($m | split("/")) as $s
        | {repo: (if ($s[0] | IN("github.com", "gitlab.com", "bitbucket.org")) then "https://\($s[0])/\($s[1])/\($s[2])"
                  elif $s[0] == "golang.org" and $s[1] == "x" then "https://github.com/golang/\($s[2])"
                  elif $s[0] == "gopkg.in" then ($s[1] | capture("^(?<n>[^.]+)") .n) as $n | (if ($s | length) > 2 then "https://github.com/\($s[1])/\($s[2] | sub("\\.v[0-9]+$"; ""))" else "https://github.com/go-\($n)/\($n)" end)
                  elif $s[0] == "go.uber.org" then "https://github.com/uber-go/\($s[1])"
                  elif $s[0] == "google.golang.org" and $s[1] == "grpc" then "https://github.com/grpc/grpc-go"
                  elif $s[0] == "google.golang.org" and $s[1] == "protobuf" then "https://github.com/protocolbuffers/protobuf-go"
                  elif $s[0] == "k8s.io" then "https://github.com/kubernetes/\($s[1])"
                  else null end),
           homepage: "https://pkg.go.dev/\($m)", registry_url: "https://pkg.go.dev/\($m)", latest: ($l.Version // null),
           artifact_url: (if $v != "" then "\($p)/@v/\($v).zip" else null end)}' > "$tmp/r.json" ;;
    maven)
      local gp mvv pg pa pv scm="" url="" lvl=0
      gp=$(printf '%s' "$ns" | tr '.' '/')
      mvv="$ver"
      if [[ -z "$mvv" ]] && vapt_get "$AA_MAVEN_URL/$gp/$name/maven-metadata.xml" "" application/xml > "$tmp/m.xml" 2>/dev/null; then
        mvv=$(sed -n 's:.*<release>\(.*\)</release>.*:\1:p' "$tmp/m.xml" | head -n 1)
      fi
      pg="$ns"; pa="$name"; pv="$mvv"
      # Walk up to three parent POMs until one has <scm><url>.
      while [[ -n "$pv" && -z "$scm" && $lvl -lt 4 ]]; do
        vapt_get "$AA_MAVEN_URL/$(printf '%s' "$pg" | tr '.' '/')/$pa/$pv/$pa-$pv.pom" "" application/xml 2>/dev/null | tr -d '\n\r' > "$tmp/pom.xml" || break
        scm=$(sed -n 's:.*<scm>\(.*\)</scm>.*:\1:p' "$tmp/pom.xml" | sed -n 's:.*<url>\([^<]*\)</url>.*:\1:p' | head -n 1)
        [[ $lvl -eq 0 ]] && url=$(sed 's:<parent>.*</parent>::; s:<dependencies>.*</dependencies>::; s:<scm>.*</scm>::' "$tmp/pom.xml" | sed -n 's:.*<url>\([^<]*\)</url>.*:\1:p' | head -n 1)
        pg=$(sed -n 's:.*<parent>\(.*\)</parent>.*:\1:p' "$tmp/pom.xml" | sed -n 's:.*<groupId>\([^<]*\)</groupId>.*:\1:p')
        pa=$(sed -n 's:.*<parent>\(.*\)</parent>.*:\1:p' "$tmp/pom.xml" | sed -n 's:.*<artifactId>\([^<]*\)</artifactId>.*:\1:p')
        pv=$(sed -n 's:.*<parent>\(.*\)</parent>.*:\1:p' "$tmp/pom.xml" | sed -n 's:.*<version>\([^<]*\)</version>.*:\1:p')
        lvl=$((lvl + 1))
      done
      jq -n --arg r "$scm" --arg h "$url" --arg g "$ns" --arg a "$name" --arg l "$mvv" \
        '{repo: (if $r == "" then null else $r end), homepage: (if $h == "" then null else $h end), registry_url: "https://central.sonatype.com/artifact/\($g)/\($a)", latest: (if $l == "" then null else $l end)}' > "$tmp/r.json" ;;
    gem)
      if vapt_get "$AA_RUBYGEMS_URL/api/v1/gems/$(vapt_urlenc "$name").json" > "$tmp/d.json" 2>/dev/null; then
        jq --arg v "$ver" --arg b "$AA_RUBYGEMS_URL" '{repo: (.source_code_uri // ([.homepage_uri // empty | select(test("github.com|gitlab.com"))] | .[0])), homepage: .homepage_uri,
             registry_url: .project_uri, latest: .version, changelog_url: (.changelog_uri // null),
             artifact_url: (if $v != "" then "\($b)/downloads/\(.name)-\($v).gem" else null end)}' "$tmp/d.json" > "$tmp/r.json"
      fi ;;
    composer)
      if vapt_get "$AA_PACKAGIST_URL/packages/$ns/$name.json" > "$tmp/d.json" 2>/dev/null; then
        jq '.package as $p | ($p.versions | to_entries | map(select(.key | test("dev") | not)) | .[0].value // {}) as $x
          | {repo: $p.repository, homepage: ($x.homepage // null), registry_url: "https://packagist.org/packages/\($p.name)", latest: ($x.version // null)}' "$tmp/d.json" > "$tmp/r.json"
      fi ;;
    nuget)
      local lid lv
      lid=$(printf '%s' "$name" | tr 'A-Z' 'a-z')
      if vapt_get "$AA_NUGET_URL/v3-flatcontainer/$lid/index.json" > "$tmp/d.json" 2>/dev/null; then
        lv=$(jq -r '[.versions[] | select(test("-") | not)] | last // .versions[-1]' "$tmp/d.json")
        [[ -n "$ver" ]] && lv="$ver"
        vapt_get "$AA_NUGET_URL/v3-flatcontainer/$lid/$lv/$lid.nuspec" "" application/xml > "$tmp/n.xml" 2>/dev/null || : > "$tmp/n.xml"
        jq -n --arg r "$(sed -n 's:.*<repository[^>]*url="\([^"]*\)".*:\1:p' "$tmp/n.xml" | head -n 1)" \
              --arg h "$(sed -n 's:.*<projectUrl>\([^<]*\)</projectUrl>.*:\1:p' "$tmp/n.xml" | head -n 1)" \
              --arg l "$(jq -r '[.versions[] | select(test("-") | not)] | last // .versions[-1]' "$tmp/d.json")" --arg n "$name" --arg a "$AA_NUGET_URL/v3-flatcontainer/$lid/$lv/$lid.$lv.nupkg" \
          '{repo: (if $r == "" then null else $r end), homepage: (if $h == "" then null else $h end), registry_url: "https://www.nuget.org/packages/\($n)", latest: $l, artifact_url: $a}' > "$tmp/r.json"
      fi ;;
    pub)
      if vapt_get "$AA_PUB_URL/api/packages/$(vapt_urlenc "$name")" > "$tmp/d.json" 2>/dev/null; then
        jq --arg v "$ver" '.latest as $L | ((.versions | map(select(.version == $v)) | .[0]) // $L) as $x
          | {repo: ($x.pubspec.repository // ([$x.pubspec.homepage // empty | select(test("github.com|gitlab.com"))] | .[0])), homepage: $x.pubspec.homepage,
             registry_url: "https://pub.dev/packages/\(.name)", latest: .latest.version, artifact_url: ($x.archive_url // null)}' "$tmp/d.json" > "$tmp/r.json"
      fi ;;
    hex)
      if vapt_get "$AA_HEX_URL/api/packages/$(vapt_urlenc "$name")" > "$tmp/d.json" 2>/dev/null; then
        jq '{repo: ([(.meta.links // {}) | to_entries[] | .value | select(test("github.com|gitlab.com|bitbucket.org"))] | .[0] // null),
             homepage: (.docs_html_url // .html_url), registry_url: .html_url, latest: (.latest_stable_version // .latest_version),
             changelog_url: ([(.meta.links // {}) | to_entries[] | select(.key | test("(?i)change")) | .value] | .[0] // null)}' "$tmp/d.json" > "$tmp/r.json"
      fi ;;
    hackage)
      if vapt_get "$AA_HACKAGE_URL/package/$name/$name.cabal" "" text/plain > "$tmp/c.txt" 2>/dev/null; then
        jq -n --arg r "$(awk 'tolower($0) ~ /^source-repository/ { s = 1 } s && tolower($1) == "location:" { print $2; exit }' "$tmp/c.txt")" \
              --arg h "$(awk 'tolower($1) == "homepage:" { print $2; exit }' "$tmp/c.txt")" --arg n "$name" \
          '{repo: (if $r == "" then null else $r end), homepage: (if $h == "" then null else $h end), registry_url: "https://hackage.haskell.org/package/\($n)"}' > "$tmp/r.json"
      fi ;;
    cocoapods)
      if vapt_get "$AA_COCOAPODS_TRUNK/api/v1/pods/$name" > "$tmp/d.json" 2>/dev/null; then
        jq --arg n "$name" '{repo: null, homepage: null, registry_url: "https://cocoapods.org/pods/\($n)", latest: (.versions | last | .name // null)}' "$tmp/d.json" > "$tmp/r.json"
      fi
      local md shard pv
      if command -v md5sum >/dev/null 2>&1; then md=$(printf '%s' "$name" | md5sum | cut -c1-3); else md=$(printf '%s' "$name" | md5 -q | cut -c1-3); fi
      shard="${md:0:1}/${md:1:1}/${md:2:1}"
      pv="$ver"
      if [[ -z "$pv" ]] && vapt_get "$AA_COCOAPODS_CDN/all_pods_versions_${md:0:1}_${md:1:1}_${md:2:1}.txt" "" text/plain > "$tmp/pods.txt" 2>/dev/null; then
        pv=$(awk -F/ -v n="$name" '$1 == n { print $NF }' "$tmp/pods.txt")
      fi
      if [[ -n "$pv" ]] && vapt_get "$AA_COCOAPODS_CDN/Specs/$shard/$name/$pv/$name.podspec.json" > "$tmp/ps.json" 2>/dev/null; then
        jq -s --arg n "$name" --arg v "$pv" '.[1] as $s | (.[0] // {}) + {repo: ($s.source.git // null), homepage: ($s.homepage // null), registry_url: "https://cocoapods.org/pods/\($n)", latest: $v}' "$tmp/r.json" "$tmp/ps.json" > "$tmp/r2.json" && mv "$tmp/r2.json" "$tmp/r.json"
      fi ;;
    github|bitbucket)
      local host=github.com; [[ "$type" == bitbucket ]] && host=bitbucket.org
      jq -n --arg r "https://$host/$ns/$name" '{repo: $r, homepage: $r, registry_url: $r}' > "$tmp/r.json"; src=direct ;;
    swift)
      jq -n --arg r "https://$ns/$name" '{repo: $r, homepage: $r, registry_url: $r}' > "$tmp/r.json"; src=direct ;;
  esac
  # Fallbacks: deps.dev, then ecosyste.ms (only when the registry gave no repository).
  if [[ "$(jq -r '.repo // ""' "$tmp/r.json")" == "" ]]; then
    local sys
    sys=$(jq -rn --arg t "$type" '{npm: "NPM", pypi: "PYPI", golang: "GO", maven: "MAVEN", cargo: "CARGO", nuget: "NUGET", gem: "RUBYGEMS"}[$t] // ""')
    if [[ -n "$sys" && -n "$ver" ]] && vapt_get "$AA_DEPSDEV_URL/v3/systems/$sys/packages/$(vapt_urlenc "$(jq -rn --arg t "$type" --arg ns "$ns" --arg n "$name" --arg d "$disp" 'if $t == "maven" then "\($ns):\($n)" else $d end')")/versions/$(vapt_urlenc "$ver")" > "$tmp/dd.json" 2>/dev/null; then
      jq -s '.[0] + {repo: ([.[1].links[]? | select(.label == "SOURCE_REPO") | .url] | .[0] // null), homepage: (.[0].homepage // ([.[1].links[]? | select(.label == "HOMEPAGE") | .url] | .[0]))}' "$tmp/r.json" "$tmp/dd.json" > "$tmp/r2.json" && mv "$tmp/r2.json" "$tmp/r.json"; src="deps.dev"
    fi
  fi
  if [[ "$(jq -r '.repo // ""' "$tmp/r.json")" == "" ]]; then
    local base
    base=$(vapt_jq -rn --arg p "$purl" 'include "vapt"; $p | purl_base')
    if vapt_get "$AA_ECOSYSTEMS_URL/api/v1/packages/lookup?purl=$(vapt_urlenc "$base")" > "$tmp/ec.json" 2>/dev/null; then
      jq -s '.[0] + {repo: (.[1][0].repository_url // null), homepage: (.[0].homepage // .[1][0].homepage), registry_url: (.[0].registry_url // .[1][0].registry_url), latest: (.[0].latest // .[1][0].latest_release_number)}' "$tmp/r.json" "$tmp/ec.json" > "$tmp/r2.json" && mv "$tmp/r2.json" "$tmp/r.json"; src="ecosyste.ms"
    fi
  fi
  jq -c --arg purl "$purl" --arg src "$src" "$NORM"'
    (.repo | repo_norm) as $r
    | {purl: $purl, repo: $r, homepage: (.homepage // null), registry_url: (.registry_url // null), latest: (.latest // null),
       changelog_candidates: ([.changelog_url // empty]
         + (if $r and ($r | test("^https://github.com/")) then
              ["CHANGELOG.md", "HISTORY.md", "History.md", "CHANGES.md", "CHANGES.rst", "NEWS.md", "RELEASES.md", "CHANGELOG.rst", "CHANGELOG"]
              | map("\($r | sub("^https://github.com/"; "https://raw.githubusercontent.com/"))/HEAD/\(.)") + ["\($r)/releases"]
            elif $r then ["\($r)/-/releases", "\($r)/-/blob/HEAD/CHANGELOG.md"] else [] end)),
       artifact_url: (.artifact_url // null), source: (if (.repo // "") == "" and (.homepage // "") == "" and (.latest // "") == "" then "none" else $src end)}' "$tmp/r.json"
}
for p in "${args[@]}"; do one "$p"; done
