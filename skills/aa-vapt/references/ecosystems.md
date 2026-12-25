# Ecosystems — one row per ast-grep language

What aa-vapt does for each of the 27 languages ast-grep parses. "Trivy reads" lists the files
`trivy fs` uses for the dependency inventory (others are located for edits but not scanned).
Upgrade commands are the ones `vapt-plan.sh` emits; `NAME`/`V` are the package and the target.

## Package languages

| Language | Package managers | Manifest → lockfile (**Trivy reads**) | PURL type | Registry API used | Upgrade (direct) | Transitive override | Import syntax (reach) |
|---|---|---|---|---|---|---|---|
| JavaScript | npm, pnpm, yarn, bun | package.json → **package-lock.json**, **npm-shrinkwrap.json**, **yarn.lock**, **pnpm-lock.yaml**, **bun.lock** | `npm` | `registry.npmjs.org/NAME` (versions, time, repository, dist.tarball) | `npm install NAME@V` (`--save-exact` when pinned, `--save-dev` for dev) · `pnpm add` · `yarn add` · `bun add` | `npm update NAME` if parent ranges allow; parent bump; `overrides` (npm), `resolutions` (yarn), `pnpm.overrides` | `import … from 'x'`, `require('x')`, `import('x')` |
| TypeScript | as JavaScript | as JavaScript | `npm` | as JavaScript | as JavaScript | as JavaScript | `import … from 'x'`, `import x = require('x')` |
| Tsx | as JavaScript | as JavaScript | `npm` | as JavaScript | as JavaScript | as JavaScript | as TypeScript |
| Python | pip, pip-tools, poetry, uv, pipenv, pdm | requirements*.txt/.in, pyproject.toml, setup.cfg, Pipfile → **requirements.txt**, **Pipfile.lock**, **poetry.lock**, **uv.lock**, pdm.lock | `pypi` (name lowercased, `_`→`-`) | `pypi.org/pypi/NAME/json` | `pip install 'NAME==V'` · `pip-compile --upgrade-package 'NAME==V'` · `poetry add 'NAME@^V'` · `uv lock --upgrade-package 'NAME==V'` · `pipenv install` | `constraints.txt` (`pip -c`), poetry direct pin, `[tool.uv] constraint-dependencies` | `import x`, `from x import y` (import name may differ from dist name) |
| Go | go modules | **go.mod** (+ go.sum), Go binaries | `golang` | `proxy.golang.org/MOD/@v/list`, `@v/V.info`, `@latest` (upper case → `!x`) | `go get MOD@vV && go mod tidy` | same command (Go uses minimal version selection: raising the requirement in go.mod is the override) | `import "mod/pkg"` |
| Rust | cargo | Cargo.toml → **Cargo.lock** | `cargo` | `crates.io/api/v1/crates/NAME`, `static.crates.io` (crate tarball) | `cargo update -p NAME --precise V` (edit Cargo.toml when the requirement excludes V) | `cargo update -p NAME@OLD --precise V`; `[patch.crates-io]` | `use name::…`, `name::path` (`-` → `_`) |
| Java | maven, gradle | pom.xml, build.gradle(.kts), libs.versions.toml → **pom.xml**, **gradle.lockfile**, jar/war | `maven` (`group/artifact`) | `repo1.maven.org/maven2/G/A/maven-metadata.xml`, `.pom` (scm, parent) | `mvn versions:use-dep-version -Dincludes=G:A -DdepVersion=V` · edit the Gradle version | `<dependencyManagement>` (Maven), `dependencies { constraints { … } }` (Gradle) | `import g.a.Class;` (package ≠ artifact: matched by group prefix) |
| Kotlin | gradle, maven | build.gradle.kts, libs.versions.toml → **gradle.lockfile** | `maven` | as Java | as Java | as Java | `import g.a.Class` |
| Scala | sbt, maven, gradle | build.sbt → **build.sbt.lock** (sbt-dependency-lock), pom.xml | `maven` | as Java | edit `libraryDependencies` version | `dependencyOverrides += …` | `import g.a._` |
| CSharp | dotnet (NuGet), paket | *.csproj, Directory.Packages.props, packages.config → **packages.lock.json**, **packages.config**, ***.deps.json**, **Directory.Packages.props** | `nuget` | `api.nuget.org/v3-flatcontainer/ID/index.json`, `.nuspec`, registration | `dotnet add PROJ package NAME --version V` | `Directory.Packages.props` with `CentralPackageTransitivePinningEnabled` | `using Namespace;` (namespace ≈ package id) |
| Ruby | bundler, gem | Gemfile, *.gemspec → **Gemfile.lock**, gems.locked | `gem` | `rubygems.org/api/v1/gems/NAME.json`, `versions/NAME.json`, `/downloads/NAME-V.gem` | `bundle update --conservative NAME` | raise the requirement in Gemfile (`gem 'x', '>= V'`) | `require 'x'` |
| Php | composer | composer.json → **composer.lock** | `composer` (`vendor/name`) | `packagist.org/packages/V/N.json` | `composer require "vendor/name:^V"` | `composer update vendor/name --with-dependencies`; `composer why-not` | `use Vendor\Name\…;` |
| Elixir | mix (hex) | mix.exs → **mix.lock** | `hex` | `hex.pm/api/packages/NAME` | `mix deps.update NAME` (edit `~>` first if needed) | `{:name, "~> V", override: true}` | `alias Name.…`, `Name.fun()` |
| Dart | dart pub, flutter pub | pubspec.yaml → **pubspec.lock** | `pub` | `pub.dev/api/packages/NAME` | `dart pub add NAME:^V` / `flutter pub add` | `dependency_overrides:` | `import 'package:name/…';` |
| Swift | SwiftPM, CocoaPods | Package.swift, Podfile → **Package.resolved**, **Podfile.lock** | `swift` (`github.com/o/r`), `cocoapods` | repository tags; `cdn.cocoapods.org` specs | `swift package update NAME` after raising `from:` · `pod update NAME` | raise the requirement (SwiftPM has no override) | `import Module` |
| C | conan, vcpkg, system | conanfile.txt/.py, vcpkg.json → **conan.lock** | `conan`, `generic` | — (Conan Center not queried) | `conan install --update` after editing the reference | conan `override=True` | `#include <x.h>` (not mapped to packages) |
| Cpp | as C | as C | `conan`, `generic` | — | as C | as C | as C |
| Haskell | cabal, stack | *.cabal, stack.yaml → cabal.project.freeze (Trivy: none) | `hackage` | `hackage.haskell.org/package/NAME` (.cabal) | `cabal build --constraint='NAME >= V'` | `constraints:` in cabal.project | `import Module` |
| Lua | luarocks | *.rockspec (Trivy: none) | `luarocks` | — (luarocks.org not reachable here) | `luarocks install NAME V` | — | `require "x"` |
| Solidity | npm (OpenZeppelin), foundry (git submodules) | package.json → npm lockfiles; foundry.toml/lib/ (Trivy: npm only) | `npm`, `github` | as JavaScript | as JavaScript; `forge update lib/x` | as JavaScript | `import "@openzeppelin/…/X.sol";` |
| Nix | nix, flakes | flake.nix → flake.lock (Trivy: none) | `nix`, `github` | — (nixpkgs advisories via `vulnix`) | `nix flake lock --update-input nixpkgs` | overlays / `overrideAttrs` | `import ./x.nix`, `inputs.x` |

## Configuration and markup languages (no package registry)

| Language | What applies | Command |
|---|---|---|
| Bash | No dependency manifest. Trivy `secret` scanning; shellcheck for scripts. Tools a script installs (`curl … | sh`) are invisible to an SBOM. | `trivy fs --scanners secret .` |
| Hcl | Terraform/OpenTofu: Trivy `misconfig` (IaC checks). Provider and module versions live in `.terraform.lock.hcl` / `required_providers` (Terraform registry: `registry.terraform.io/v1/providers/NS/NAME/versions`). | `trivy config .` · `terraform init -upgrade` |
| Yaml | Kubernetes, Helm, Compose, CI workflows: Trivy `misconfig`; container images referenced here can be scanned with `trivy image`. GitHub Actions pins (`uses: o/r@v`) are `pkg:githubactions/o/r@v`. | `trivy config .` · `trivy image IMAGE` |
| Json | Data/config; package manifests in JSON are handled by their ecosystem (package.json, composer.json, packages.lock.json). Trivy `misconfig` reads CloudFormation/ARM JSON. | `trivy config .` |
| Html | Script tags pulling libraries from a CDN (`<script src=".../jquery-3.4.1.min.js">`) are not in an SBOM; Trivy does not read them. Retire.js-style checks are out of scope. | — |
| Css | No dependencies of its own (`@import` of CDN stylesheets is not tracked). | — |

## Notes

- Dev dependencies: `vapt-sbom.sh` passes `--include-dev-deps` (npm, yarn, pnpm, poetry, uv,
  Gradle…), so test-only packages show up with `direct` set; drop them with `--no-dev`.
- Language packs differ in what Trivy needs: Go and Rust binaries, Java jars and .NET `*.deps.json`
  are read inside build outputs; npm needs a lockfile (package.json alone gives no versions).
- Registries reachable from this environment were checked: npm, PyPI, crates.io, Go proxy, Maven
  Central, RubyGems, Packagist, NuGet, pub.dev, hex.pm, Hackage, the CocoaPods CDN and the OSV
  data bucket. api.osv.dev, deps.dev and ecosyste.ms were blocked, so `vapt-advisory.sh` uses the
  OSV bucket as a fallback; set `AA_*_URL` for internal mirrors.
