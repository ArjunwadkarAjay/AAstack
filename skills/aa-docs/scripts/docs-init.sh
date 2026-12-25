#!/usr/bin/env bash
# docs-init.sh — scaffold the intent docs (docs/) of a repository from the AAstack templates.
#
# Usage: docs-init.sh [options]
#   --root DIR       repository (default: git top level of the current directory)
#   --docs DIR       docs folder to create (default: <root>/docs)
#   --system NAME    name of the system in titles and diagrams (default: the repository folder name)
#   --only LIST      only these pages, comma separated: readme,terms,c4,techstack,architecture,testcases,adr
#   --force          overwrite pages that exist (default: keep them)
#   -h, --help       show this help
#
# Creates README.md, terms.md, c4-l1-context.md, c4-l2-containers.md, techstack.md, architecture.md,
# testcases.md, adr/0001-record-architecture-decisions.md and the folders app-flows/ and ears/.
# techstack.md is prefilled with the languages (by file extension) and the manifests and build files
# found in the repository. A page that exists is never overwritten without --force.
# Next: aastack docs add-domain --name Cart --code CART --desc "..." --modules "src/cart/**"
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
# shellcheck source=../lib/docs-common.sh
. "$HERE/../lib/docs-common.sh"

usage() { awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; }
root="."; docs=""; system=""; only=""; force=false
while (($#)); do
  case "$1" in
    --root) root="$2"; shift 2 ;;
    --docs) docs="$2"; shift 2 ;;
    --system) system="$2"; shift 2 ;;
    --only) only=",$2,"; shift 2 ;;
    --force) force=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) aa_die "unknown argument: $1 (see --help)" 2 ;;
  esac
done
aa_need awk sort
root=$(aa_root "$root")
[[ -n "$docs" ]] || docs="$root/docs"
mkdir -p "$docs"
docs=$(aa_abspath "$docs")
aa_tmpdir tmp
docs_load "$root" "$docs" "$tmp"
[[ -n "$system" ]] || system=$(basename "$root")
today=$(date -u +%Y-%m-%d)

# Languages by file extension (the ast-grep grammars; same map as aa_lang_of).
lang_table() {
  awk '
    function lang(p,   f, b, e) {
      f = tolower(p); b = f; sub(/^.*\//, "", b)
      if (f ~ /\.d\.ts$/) return "TypeScript"
      if (index(b, ".") == 0) return ""
      e = b; sub(/^.*\./, "", e)
      if (e ~ /^(ts|mts|cts)$/) return "TypeScript"; if (e == "tsx") return "Tsx"
      if (e ~ /^(js|jsx|mjs|cjs)$/) return "JavaScript"; if (e ~ /^(py|pyi)$/) return "Python"
      if (e == "go") return "Go"; if (e == "java") return "Java"; if (e ~ /^(kt|kts)$/) return "Kotlin"
      if (e == "cs") return "CSharp"; if (e == "rs") return "Rust"; if (e ~ /^(rb|rake|gemspec)$/) return "Ruby"
      if (e == "php") return "Php"; if (e == "swift") return "Swift"; if (e ~ /^(c|h)$/) return "C"
      if (e ~ /^(cc|cpp|cxx|hpp|hh|hxx|ipp)$/) return "Cpp"; if (e ~ /^(scala|sc)$/) return "Scala"
      if (e == "lua") return "Lua"; if (e ~ /^(ex|exs)$/) return "Elixir"; if (e == "hs") return "Haskell"
      if (e ~ /^(sh|bash|zsh|ksh)$/) return "Bash"; if (e == "dart") return "Dart"; if (e == "sol") return "Solidity"
      if (e == "nix") return "Nix"; if (e ~ /^(tf|tfvars|hcl)$/) return "Hcl"; if (e ~ /^(html|htm)$/) return "Html"
      if (e == "css") return "Css"; if (e == "json") return "Json"; if (e ~ /^(yml|yaml)$/) return "Yaml"
      return ""
    }
    { l = lang($0); if (l != "") { c[l]++; n++ } }
    END {
      if (n == 0) { print "No source files with an ast-grep grammar were found."; exit }
      m = 0; for (k in c) { m++; K[m] = k }
      for (i = 1; i <= m; i++) for (j = i + 1; j <= m; j++)
        if (c[K[j]] > c[K[i]] || (c[K[j]] == c[K[i]] && K[j] < K[i])) { t = K[i]; K[i] = K[j]; K[j] = t }
      print "| Language | Files | Share |"
      print "| --- | --- | --- |"
      for (i = 1; i <= m; i++) printf "| %s | %d | %d%% |\n", K[i], c[K[i]], int(c[K[i]] * 100 / n + 0.5)
    }' "$tmp/files.txt"
}

# Package manifests, lockfiles, build and CI files (not under fixtures, testdata or vendor folders).
manifest_table() {
  awk '
    function kind(p,   b) {
      if (p ~ /(^|\/)\.github\/workflows\/[^\/]+\.ya?ml$/) return "GitHub Actions workflow"
      if (p ~ /(^|\/)\.circleci\/config\.ya?ml$/) return "CircleCI"
      b = p; sub(/^.*\//, "", b)
      if (b == "package.json") return "npm package (Node.js)"
      if (b == "package-lock.json" || b == "npm-shrinkwrap.json") return "npm lockfile"
      if (b == "yarn.lock") return "Yarn lockfile"; if (b == "pnpm-lock.yaml") return "pnpm lockfile"
      if (b == "pnpm-workspace.yaml") return "pnpm workspace"; if (b == "bun.lock" || b == "bun.lockb") return "Bun lockfile"
      if (b == "deno.json" || b == "deno.jsonc") return "Deno"; if (b == "tsconfig.json") return "TypeScript compiler"
      if (b == "pyproject.toml") return "Python project (pyproject)"; if (b == "setup.py" || b == "setup.cfg") return "Python setuptools"
      if (b ~ /^requirements.*\.txt$/) return "pip requirements"; if (b == "Pipfile") return "Pipenv"
      if (b == "Pipfile.lock") return "Pipenv lockfile"; if (b == "poetry.lock") return "Poetry lockfile"; if (b == "uv.lock") return "uv lockfile"
      if (b == "go.mod") return "Go module"; if (b == "go.work") return "Go workspace"
      if (b == "Cargo.toml") return "Cargo (Rust)"; if (b == "Cargo.lock") return "Cargo lockfile"
      if (b == "pom.xml") return "Maven"; if (b == "build.gradle" || b == "build.gradle.kts") return "Gradle"
      if (b == "settings.gradle" || b == "settings.gradle.kts") return "Gradle settings"; if (b == "gradle.lockfile") return "Gradle lockfile"
      if (b == "build.sbt") return "sbt (Scala)"
      if (b ~ /\.(cs|fs|vb)proj$/) return ".NET project (NuGet)"; if (b ~ /\.sln$/) return ".NET solution"
      if (b == "Directory.Packages.props") return "NuGet central versions"; if (b == "packages.lock.json") return "NuGet lockfile"
      if (b == "global.json") return ".NET SDK pin"
      if (b == "Gemfile") return "Bundler (Ruby)"; if (b == "Gemfile.lock") return "Bundler lockfile"; if (b ~ /\.gemspec$/) return "RubyGems spec"
      if (b == "composer.json") return "Composer (PHP)"; if (b == "composer.lock") return "Composer lockfile"
      if (b == "Package.swift") return "Swift Package Manager"; if (b == "Package.resolved") return "SwiftPM lockfile"
      if (b == "Podfile") return "CocoaPods"; if (b == "Podfile.lock") return "CocoaPods lockfile"
      if (b == "pubspec.yaml") return "pub (Dart, Flutter)"; if (b == "pubspec.lock") return "pub lockfile"
      if (b == "mix.exs") return "Mix (Elixir)"; if (b == "mix.lock") return "Mix lockfile"
      if (b ~ /\.cabal$/) return "Cabal (Haskell)"; if (b == "cabal.project") return "Cabal project"; if (b == "stack.yaml") return "Stack (Haskell)"
      if (b ~ /\.rockspec$/) return "LuaRocks"
      if (b == "foundry.toml") return "Foundry (Solidity)"; if (b ~ /^hardhat\.config\.(js|ts|cjs|mjs)$/) return "Hardhat (Solidity)"
      if (b == "CMakeLists.txt") return "CMake"; if (b == "Makefile" || b == "GNUmakefile") return "Make"; if (b == "meson.build") return "Meson"
      if (b == "conanfile.txt" || b == "conanfile.py") return "Conan (C/C++)"; if (b == "vcpkg.json") return "vcpkg (C/C++)"
      if (b == "MODULE.bazel" || b == "WORKSPACE" || b == "WORKSPACE.bazel") return "Bazel"
      if (b == "flake.nix") return "Nix flake"; if (b == "default.nix" || b == "shell.nix") return "Nix"
      if (b == "main.tf") return "Terraform"; if (b == "Chart.yaml") return "Helm chart"; if (b == "kustomization.yaml") return "Kustomize"
      if (b == "Dockerfile" || b == "Containerfile" || b ~ /\.Dockerfile$/) return "Container image"
      if (b ~ /^(docker-)?compose\.ya?ml$/) return "Docker Compose"
      if (b == ".gitlab-ci.yml") return "GitLab CI"; if (b == "Jenkinsfile") return "Jenkins"; if (b == "azure-pipelines.yml") return "Azure Pipelines"
      if (b == "sgconfig.yml") return "ast-grep rules"
      return ""
    }
    $0 !~ /(^|\/)(fixtures?|__fixtures__|testdata|test-data|vendor|third_party|node_modules)\// {
      k = kind($0); if (k == "") next
      n++; P[n] = $0; E[n] = k; D[n] = gsub(/\//, "/", $0)
    }
    END {
      if (n == 0) { print "No package manifests or build files were found."; exit }
      for (i = 1; i <= n; i++) for (j = i + 1; j <= n; j++)
        if (D[j] < D[i] || (D[j] == D[i] && P[j] < P[i])) { t = P[i]; P[i] = P[j]; P[j] = t; t = E[i]; E[i] = E[j]; E[j] = t; t = D[i]; D[i] = D[j]; D[j] = t }
      print "| File | Ecosystem / tool |"
      print "| --- | --- |"
      for (i = 1; i <= n && i <= 40; i++) printf "| `%s` | %s |\n", P[i], E[i]
      if (n > 40) printf "\n%d more are not listed.\n", n - 40
    }' "$tmp/files.txt"
}

wanted() { [[ -z "$only" || "$only" == *",$1,"* ]]; }
created=0; kept=0
put() { # key template page KEY=VALUE...
  local key="$1" tpl="$2" page="$3"; shift 3
  wanted "$key" || return 0
  if [[ -e "$docs/$page" ]] && ! $force; then
    aa_info "kept   ${docs#"$root"/}/$page (exists; --force overwrites)"; kept=$((kept + 1)); return 0
  fi
  mkdir -p "$(dirname "$docs/$page")"
  docs_render "$DOCS_TEMPLATES/$tpl" "$docs/$page" "SYSTEM=$system" "DATE=$today" "$@"
  aa_ok "wrote  ${docs#"$root"/}/$page"; created=$((created + 1))
}

put readme README.md README.md
put terms terms.md terms.md
put c4 c4-l1-context.md c4-l1-context.md
put c4 c4-l2-containers.md c4-l2-containers.md
put techstack techstack.md techstack.md "LANGUAGES_TABLE=$(lang_table)" "MANIFESTS_TABLE=$(manifest_table)"
put architecture architecture.md architecture.md
put testcases testcases.md testcases.md
put adr adr-0001.md adr/0001-record-architecture-decisions.md
for d in app-flows ears; do
  mkdir -p "$docs/$d"
  if [[ -z "$(ls -A "$docs/$d")" ]]; then : > "$docs/$d/.gitkeep"; fi
done

# Fill the generated region of testcases.md so that docs-check starts clean.
if [[ -f "$docs/testcases.md" ]]; then "$HERE/docs-trace.sh" --root "$root" --docs "$docs" >/dev/null 2>&1 || true; fi
aa_ok "docs init: $created page(s) written, $kept kept, in ${docs#"$root"/}/"
aa_info "next: aastack docs add-domain --name <Name> --code <CODE> --desc \"<one sentence>\" --modules \"<glob>\""
