#!/usr/bin/env bash
# manifests.sh — list package manifests of a repository and their declared dependencies.
#
# Usage: manifests.sh [root] [--files FILE]
#   --files FILE   newline-separated relative paths to consider (default: aa_list_files)
# Output (stdout): JSON array of {dir, manifest, eco, name, deps:[{name, version, scope}]}
#   eco uses PURL types: npm pypi golang cargo maven nuget composer gem hex swift pub hackage
# Best effort: lockfiles are what the VAPT skill (Trivy) reads; manifests here are for the graph.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"

root=""; files=""
while (($#)); do
  case "$1" in
    --files) files="$2"; shift 2 ;;
    -h|--help) sed -n '2,9p' "$0"; exit 0 ;;
    *) root="$1"; shift ;;
  esac
done
aa_need jq awk
if [[ -n "$root" ]]; then root=$(aa_abspath "$root"); else root=$(aa_root .); fi
aa_tmpdir tmp
if [[ -z "$files" ]]; then aa_list_files "$root" > "$tmp/files.txt"; files="$tmp/files.txt"; fi

# One JSON object per manifest, appended to $tmp/out.jsonl.
emit() { # dir manifest eco name deps-json
  jq -cn --arg dir "$1" --arg manifest "$2" --arg eco "$3" --arg name "$4" --argjson deps "$5" \
    '{dir: $dir, manifest: $manifest, eco: $eco, name: $name, deps: $deps}' >> "$tmp/out.jsonl"
}
dir_of() { local d; d=$(dirname "$1"); [[ "$d" == "." ]] && printf '.' || printf '%s' "$d"; }
# Lines "name<TAB>version<TAB>scope" on stdin -> JSON array.
to_deps() { jq -Rsc 'split("\n") | map(select(length > 0) | split("\t") | {name: .[0], version: (.[1] // ""), scope: (.[2] // "runtime")}) | unique_by(.name)'; }

: > "$tmp/out.jsonl"
while IFS= read -r rel; do
  f="$root/$rel"; base=$(basename "$rel"); d=$(dir_of "$rel")
  [[ -f "$f" ]] || continue
  case "$base" in
    package.json)
      jq -c --arg dir "$d" --arg m "$rel" '{dir: $dir, manifest: $m, eco: "npm", name: (.name // ($dir | split("/")[-1])),
        deps: ([(.dependencies // {} | to_entries[] | {name: .key, version: .value, scope: "runtime"}),
                (.devDependencies // {} | to_entries[] | {name: .key, version: .value, scope: "dev"}),
                (.peerDependencies // {} | to_entries[] | {name: .key, version: .value, scope: "peer"}),
                (.optionalDependencies // {} | to_entries[] | {name: .key, version: .value, scope: "optional"})] | unique_by(.name))}' \
        "$f" >> "$tmp/out.jsonl" 2>/dev/null || aa_warn "cannot parse $rel"
      ;;
    composer.json)
      jq -c --arg dir "$d" --arg m "$rel" '{dir: $dir, manifest: $m, eco: "composer", name: (.name // ($dir | split("/")[-1])),
        deps: ([(.require // {} | to_entries[] | {name: .key, version: .value, scope: "runtime"}),
                (.["require-dev"] // {} | to_entries[] | {name: .key, version: .value, scope: "dev"})]
               | map(select(.name != "php" and (.name | startswith("ext-") | not))) | unique_by(.name))}' \
        "$f" >> "$tmp/out.jsonl" 2>/dev/null || aa_warn "cannot parse $rel"
      ;;
    go.mod)
      name=$(awk '$1 == "module" {print $2; exit}' "$f")
      deps=$(awk '
        /^require[ \t]*\(/ {blk=1; next}
        blk && /^\)/ {blk=0; next}
        blk && NF >= 2 && $1 !~ /^\/\// {print $1 "\t" $2 "\t" (($0 ~ /\/\/ indirect/) ? "indirect" : "runtime")}
        /^require[ \t]+[^ (]/ {print $2 "\t" $3 "\t" (($0 ~ /\/\/ indirect/) ? "indirect" : "runtime")}
      ' "$f" | to_deps)
      emit "$d" "$rel" golang "${name:-$d}" "$deps"
      ;;
    Cargo.toml)
      name=$(awk '/^\[package\]/{p=1; next} /^\[/{p=0} p && $1 == "name" {gsub(/[" ]/, "", $0); sub(/^name=/, ""); print; exit}' "$f")
      deps=$(awk '
        /^\[(dependencies|workspace\.dependencies)\]/ {s="runtime"; next}
        /^\[dev-dependencies\]/ {s="dev"; next}
        /^\[build-dependencies\]/ {s="build"; next}
        /^\[/ {s=""; next}
        s != "" && /^[A-Za-z0-9_-]+[ \t]*=/ {
          n=$0; sub(/[ \t]*=.*/, "", n); v=$0; sub(/^[^=]*=[ \t]*/, "", v)
          if (v ~ /version[ \t]*=/) { sub(/.*version[ \t]*=[ \t]*"/, "", v); sub(/".*/, "", v) } else { gsub(/"/, "", v) }
          print n "\t" v "\t" s
        }' "$f" | to_deps)
      emit "$d" "$rel" cargo "${name:-$(basename "$d")}" "$deps"
      ;;
    pyproject.toml)
      name=$(awk '/^\[(project|tool\.poetry)\]/{p=1; next} /^\[/{p=0} p && $1 == "name" {sub(/^[^=]*=[ \t]*/, ""); gsub(/["'\'' ]/, ""); print; exit}' "$f")
      deps=$(awk '
        function emitdep(s, scope,   n) { gsub(/["'\'',]/, "", s); gsub(/^[ \t]+|[ \t]+$/, "", s); if (s == "") return
          n = s; sub(/[ \t]*[\[<>=!~;(].*$/, "", n); v = s; sub(/^[^<>=!~]*/, "", v); sub(/;.*/, "", v)
          if (n != "") print tolower(n) "\t" v "\t" scope }
        /^\[project\]/ {proj=1; next}
        /^\[tool\.poetry\.(dependencies|group\.[a-z]+\.dependencies)\]/ {poetry=1; next}
        /^\[/ {proj=0; poetry=0; arr=0}
        proj && /^dependencies[ \t]*=[ \t]*\[/ { line=$0; sub(/^[^\[]*\[/, "", line)
          if (line ~ /\]/) { sub(/\].*/, "", line); n=split(line, a, ","); for (i=1;i<=n;i++) emitdep(a[i], "runtime"); next }
          arr=1; if (line != "") emitdep(line, "runtime"); next }
        arr { if ($0 ~ /\]/) { l=$0; sub(/\].*/, "", l); emitdep(l, "runtime"); arr=0; next } emitdep($0, "runtime"); next }
        poetry && /^[A-Za-z0-9_.-]+[ \t]*=/ { n=$1; if (tolower(n) != "python") { v=$0; sub(/^[^=]*=[ \t]*/, "", v); gsub(/["{} ]/, "", v); print tolower(n) "\t" v "\truntime" } }
      ' "$f" | to_deps)
      emit "$d" "$rel" pypi "${name:-$(basename "$d")}" "$deps"
      ;;
    requirements.txt|requirements-*.txt|requirements_*.txt)
      # Only when no pyproject.toml sits next to it (otherwise it is folded in below).
      scope=runtime; [[ "$base" =~ dev|test ]] && scope=dev
      deps=$(awk -v s="$scope" '
        /^[ \t]*(#|-)/ || NF == 0 {next}
        { l=$0; sub(/[ \t]*#.*/, "", l); n=l; sub(/[ \t]*[\[<>=!~;@].*$/, "", n); v=l; sub(/^[^<>=!~]*/, "", v); sub(/;.*/, "", v)
          if (n != "") print tolower(n) "\t" v "\t" s }' "$f" | to_deps)
      emit "$d" "$rel" pypi "$(basename "$d")" "$deps"
      ;;
    pom.xml)
      deps=$(awk '
        /<parent>/ {par=1} /<\/parent>/ {par=0}
        /<dependency>/ {dep=1; g=""; a=""; v=""; s="runtime"}
        dep && /<groupId>/ {g=$0; gsub(/.*<groupId>|<\/groupId>.*/, "", g)}
        dep && /<artifactId>/ {a=$0; gsub(/.*<artifactId>|<\/artifactId>.*/, "", a)}
        dep && /<version>/ {v=$0; gsub(/.*<version>|<\/version>.*/, "", v)}
        dep && /<scope>/ {s=$0; gsub(/.*<scope>|<\/scope>.*/, "", s)}
        /<\/dependency>/ {dep=0; if (g != "" && a != "") print g "/" a "\t" v "\t" s}
        !dep && !par && !done_g && /<groupId>/ {pg=$0; gsub(/.*<groupId>|<\/groupId>.*/, "", pg); done_g=1}
        !dep && !par && !done_a && /<artifactId>/ {pa=$0; gsub(/.*<artifactId>|<\/artifactId>.*/, "", pa); done_a=1}
        END {print "#NAME\t" pg "/" pa}' "$f")
      name=$(printf '%s\n' "$deps" | awk -F'\t' '$1 == "#NAME" {print $2}')
      emit "$d" "$rel" maven "${name:-$(basename "$d")}" "$(printf '%s\n' "$deps" | grep -v '^#NAME' | to_deps)"
      ;;
    build.sbt)
      # "org" %% "name" % "ver" [% Test]: %% appends the Scala binary suffix, which jvm_dep_score strips.
      deps=$(awk '/"[^"]+"[ \t]*%%?[ \t]*"[^"]+"[ \t]*%[ \t]*"[^"]+"/ {
               l=$0; n=split(l, q, "\""); if (n < 7) next
               sc = (l ~ /%[ \t]*(Test|"test")/) ? "dev" : "runtime"
               print q[2] "/" q[4] "\t" q[6] "\t" sc }' "$f" | to_deps)
      name=$(grep -oE '^[ \t]*name[ \t]*:=[ \t]*"[^"]+"' "$f" | head -1 | sed 's/.*"\([^"]*\)".*/\1/')
      emit "$d" "$rel" maven "${name:-$(basename "$d")}" "$deps"
      ;;
    build.gradle|build.gradle.kts)
      deps=$(grep -oE "(implementation|api|compileOnly|runtimeOnly|testImplementation|kapt|ksp)[ (]*['\"][^'\":]+:[^'\":]+(:[^'\"]+)?['\"]" "$f" 2>/dev/null \
        | awk '{ s = ($0 ~ /^test/) ? "dev" : "runtime"; c=$0; sub(/^[^'\''"]*['\''"]/, "", c); sub(/['\''"].*$/, "", c); n=split(c, p, ":"); print p[1] "/" p[2] "\t" (n > 2 ? p[3] : "") "\t" s }' | to_deps)
      emit "$d" "$rel" maven "$(basename "$d")" "$deps"
      ;;
    *.csproj|*.fsproj|*.vbproj)
      deps=$(grep -oE '<PackageReference[^>]*Include="[^"]+"[^>]*' "$f" 2>/dev/null \
        | awk '{ n=$0; sub(/.*Include="/, "", n); sub(/".*/, "", n); v=""; if ($0 ~ /Version="/) { v=$0; sub(/.*Version="/, "", v); sub(/".*/, "", v) } print n "\t" v "\truntime" }' | to_deps)
      emit "$d" "$rel" nuget "${base%.*}" "$deps"
      ;;
    Gemfile)
      deps=$(awk '/^[ \t]*gem[ \t]+["'\'']/ { l=$0; sub(/^[ \t]*gem[ \t]+["'\'']/, "", l); n=l; sub(/["'\''].*/, "", n); v=""; if (l ~ /,[ \t]*["'\'']/) { v=l; sub(/^[^,]*,[ \t]*["'\'']/, "", v); sub(/["'\''].*/, "", v) } print n "\t" v "\truntime" }' "$f" | to_deps)
      emit "$d" "$rel" gem "$(basename "$d")" "$deps"
      ;;
    mix.exs)
      name=$(grep -oE 'app:[ \t]*:[a-z0-9_]+' "$f" | head -1 | sed 's/.*://')
      deps=$(grep -oE '\{:[a-z0-9_]+,[ \t]*"[^"]*"' "$f" | awk '{ n=$0; sub(/^\{:/, "", n); sub(/,.*/, "", n); v=$0; sub(/^[^"]*"/, "", v); sub(/"$/, "", v); print n "\t" v "\truntime" }' | to_deps)
      emit "$d" "$rel" hex "${name:-$(basename "$d")}" "$deps"
      ;;
    Package.swift)
      deps=$(grep -oE '\.package\([^)]*url:[ \t]*"[^"]+"[^)]*' "$f" | awk '{ u=$0; sub(/.*url:[ \t]*"/, "", u); sub(/".*/, "", u); sub(/^https?:\/\//, "", u); sub(/\.git$/, "", u); v=""; if ($0 ~ /(from|exact):[ \t]*"/) { v=$0; sub(/.*(from|exact):[ \t]*"/, "", v); sub(/".*/, "", v) } print u "\t" v "\truntime" }' | to_deps)
      emit "$d" "$rel" swift "$(basename "$d")" "$deps"
      ;;
    pubspec.yaml)
      name=$(awk '/^name:/ {print $2; exit}' "$f")
      deps=$(awk '/^(dependencies|dev_dependencies):/ {s = ($1 == "dependencies:") ? "runtime" : "dev"; next} /^[^ \t]/ {s=""} s != "" && /^  [a-z0-9_]+:/ { n=$1; sub(/:$/, "", n); v=$2; print n "\t" v "\t" s }' "$f" | to_deps)
      emit "$d" "$rel" pub "${name:-$(basename "$d")}" "$deps"
      ;;
    *.cabal)
      name=$(awk 'tolower($1) == "name:" {print $2; exit}' "$f")
      # build-depends runs until the next field or stanza header (`executable x`, `test-suite y`
      # start in column 0); the package's own library (used by its executables) is not a dependency.
      deps=$(awk -v self="$name" 'tolower($0) ~ /build-depends:/ {b=1; sub(/.*[Bb]uild-[Dd]epends:/, "")} b { if (($0 ~ /^[ \t]*[A-Za-z-]+:/ && tolower($0) !~ /build-depends/) || $0 ~ /^[^ \t-]/) {b=0; next} n=split($0, a, ","); for (i=1;i<=n;i++) { x=a[i]; gsub(/^[ \t]+/, "", x); split(x, w, /[ \t<>=^]/); if (w[1] != "" && w[1] != "base" && w[1] != self) print w[1] "\t\truntime" } }' "$f" | to_deps)
      emit "$d" "$rel" hackage "${name:-$(basename "$d")}" "$deps"
      ;;
  esac
done < <(grep -E '(^|/)(package\.json|composer\.json|go\.mod|Cargo\.toml|pyproject\.toml|requirements([-_][A-Za-z0-9]+)?\.txt|pom\.xml|build\.gradle(\.kts)?|build\.sbt|[^/]+\.(cs|fs|vb)proj|Gemfile|mix\.exs|Package\.swift|pubspec\.yaml|[^/]+\.cabal)$' "$files" || true)

# Fold requirements*.txt into a pyproject.toml of the same directory; merge per (dir, eco).
jq -s 'group_by([.dir, .eco]) | map(
         (map(select(.manifest | test("requirements") | not)) + map(select(.manifest | test("requirements")))) as $g
         | $g[0] + {deps: ($g | map(.deps) | add | unique_by(.name)), manifest: ($g | map(.manifest) | join(","))})' "$tmp/out.jsonl"
