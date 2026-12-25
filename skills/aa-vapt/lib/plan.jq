# plan.jq — fix plan logic for vapt-plan.sh (target version, commands, npm parent analysis, Markdown).
include "vapt";

# Release line = major version (the plan keeps upgrades inside it when a fix exists there).
def line_of: sub("^[vV]"; "") | split(".") | .[0] // "0";

# Input: {version, intervals[], fixed_versions[]} -> {target, same_line, major_upgrade, candidates[]}
def choose_target:
  .version as $v | (.intervals // []) as $iv
  | ([$iv[] | .fixed // empty] + (.fixed_versions // []) | map(select(. != null and . != "")) | unique | vsort
     | map(select(vcmp(.; $v) > 0)) | map(. as $c | select(($iv | affected_by($c)) | not))) as $cand
  | ($cand | map(select(line_of == ($v | line_of)))) as $same
  | {candidates: $cand,
     target: ($same[0] // $cand[0] // null),
     same_line: (($same | length) > 0),
     major_upgrade: (($same | length) == 0 and ($cand | length) > 0)};

# npm: can each parent recorded in package-lock.json resolve a safe version of $child?
# Input: package-lock.json. Output: [{parent, parent_version, range, ok, safe_candidate}]
def npm_parents($child; $iv; $cands):
  [ (.packages // {}) | to_entries[] | select(.key != "")
    | (.value.dependencies // {}) + (.value.optionalDependencies // {}) + (.value.peerDependencies // {}) | to_entries[]
    | select(.key == $child) ] as $_
  | [ (.packages // {}) | to_entries[] | select(.key != "") | .key as $path | .value as $pkg
      | ((($pkg.dependencies // {}) + ($pkg.optionalDependencies // {}))[$child]) as $r | select($r != null)
      | ($path | sub("^.*node_modules/"; "")) as $pname
      | ([$cands[] | select(. as $c | ($r | semver_satisfies($c)) == true)] | vsort) as $ok
      | ($r | test("^[0-9]+\\.[0-9]+\\.[0-9]+$")) as $exact
      | {parent: $pname, parent_version: $pkg.version, range: $r,
         ok: (if $exact then (($iv | affected_by($r)) | not) else ($ok | length) > 0 end),
         safe_candidate: ($ok[0] // null)} ];

# Lowest version of a parent (registry document) above $pv whose dependency on $child is safe.
def npm_parent_bump($child; $pv; $iv; $cands):
  [ .versions // {} | to_entries[] | .value | select(vcmp(.version; $pv) > 0) | select((.version | test("-")) | not)
    | (.dependencies // {})[$child] as $r | select($r != null)
    | select(if ($r | test("^[0-9]+\\.[0-9]+\\.[0-9]+$")) then (($iv | affected_by($r)) | not)
             else any($cands[]; . as $c | ($r | semver_satisfies($c)) == true) end)
    | {version, range: $r} ]
  | sort_by(.version | vkey)
  | (map(select((.version | line_of) == ($pv | line_of))) | .[0]) // .[0] // null;

# Commands. Input: {eco, manager, name, group, artifact, target, direct, dev, installed, manifests[], lockfiles[], parents[], bump}
def commands:
  . as $c | $c.target as $t | $c.name as $n
  | if $c.eco == "npm" then
      ($c.manager) as $m
      | (if $c.direct then
           {commands: [
              (if $m == "pnpm" then "pnpm add \(if $c.dev then "-D " else "" end)\($n)@\($t)"
               elif $m == "yarn" then "yarn add \(if $c.dev then "--dev " else "" end)\($n)@\($t)"
               elif $m == "bun" then "bun add \(if $c.dev then "--dev " else "" end)\($n)@\($t)"
               else "npm install \(if $c.dev then "--save-dev " else "" end)\(if $c.exact then "--save-exact " else "" end)\($n)@\($t)" end)],
            verify: ["\($m) ls \($n)"]}
         else
           ([$c.parents[] | select(.ok | not)] | length == 0) as $inrange
           | {commands: (if $inrange and ($c.parents | length) > 0 then
                           [(if $m == "pnpm" then "pnpm update --depth Infinity \($n)" elif $m == "yarn" then "yarn upgrade \($n)" else "npm update \($n)" end)]
                         elif ($c.bumps // [] | map(select(.direct)) | length) > 0 then
                           [$c.bumps[] | select(.direct) | "\(if $m == "pnpm" then "pnpm add" elif $m == "yarn" then "yarn add" elif $m == "bun" then "bun add" else "npm install" end) \(.parent)@\(.version)"]
                         else ["# no in-range update or parent release fixes it: add the override below to package.json", "\($m) install"] end),
              override: (if $m == "pnpm" then {file: "package.json", snippet: "\"pnpm\": { \"overrides\": { \"\($n)\": \"\($t)\" } }", then: "pnpm install"}
                         elif $m == "yarn" then {file: "package.json", snippet: "\"resolutions\": { \"\($n)\": \"\($t)\" }", then: "yarn install"}
                         else {file: "package.json", snippet: "\"overrides\": { \"\($n)\": \"\($t)\" }", then: "\($m) install"} end),
              verify: ["\($m) ls \($n)"]} end)
    elif $c.eco == "pypi" then
      ($c.manager) as $m
      | if $m == "poetry" then {commands: [if $c.direct then "poetry add '\($n)@^\($t)'" else "poetry update \($n)" end],
                                override: (if $c.direct then null else {file: "pyproject.toml", snippet: "\($n) = \">=\($t)\"   # under [tool.poetry.dependencies]: pins the transitive version", then: "poetry lock && poetry install"} end), verify: ["poetry show \($n)"]}
        elif $m == "uv" then {commands: ["uv lock --upgrade-package '\($n)==\($t)'"], override: (if $c.direct then null else {file: "pyproject.toml", snippet: "[tool.uv]\nconstraint-dependencies = [\"\($n)>=\($t)\"]", then: "uv lock && uv sync"} end), verify: ["uv tree --package \($n)"]}
        elif $m == "pipenv" then {commands: [if $c.direct then "pipenv install '\($n)==\($t)'" else "pipenv update \($n)" end], verify: ["pipenv graph"]}
        elif $m == "pip-tools" then {commands: ["pip-compile --upgrade-package '\($n)==\($t)' \($c.manifests[0] // "requirements.in")", "pip-sync"], verify: ["pip show \($n)"]}
        else {commands: (if $c.direct then ["pip install '\($n)==\($t)'"] else ["pip install -c constraints.txt -r requirements.txt"] end),
              override: (if $c.direct then null else {file: "constraints.txt", snippet: "\($n)>=\($t)", then: "pip install -c constraints.txt -r requirements.txt"} end),
              verify: ["pip show \($n)"]} end
    elif $c.eco == "golang" then
      (if $n == "stdlib" or $n == "toolchain" then {commands: ["go get toolchain@go\($t | ltrimstr("v"))", "go mod tidy"], verify: ["go version"], note: "install Go \($t | ltrimstr("v")) and rebuild"}
       else {commands: ["go get \($n)@v\($t | ltrimstr("v"))", "go mod tidy"], verify: ["go list -m \($n)", "govulncheck ./..."]} end)
    elif $c.eco == "cargo" then
      {commands: (if $c.direct then ["cargo update -p \($n) --precise \($t)"] else ["cargo update -p \($n)@\($c.installed) --precise \($t)"] end),
       fallback: (if $c.direct then null else "if cargo reports a requirement conflict, bump the crate that depends on \($n) (cargo tree -i \($n)) or add a [patch.crates-io] entry" end),
       verify: ["cargo tree -i \($n)", "cargo audit"]}
    elif $c.eco == "maven" then
      ($c.group + ":" + $c.artifact) as $ga
      | if $c.manager == "gradle" then
          {commands: (if $c.direct then ["edit the dependency version to \($t) (see the edits above)"] else [] end),
           override: (if $c.direct then null else {file: "build.gradle(.kts)", snippet: "dependencies {\n  constraints {\n    implementation(\"\($ga):\($t)\") { because(\"\($c.ids | join(", "))\") }\n  }\n}", then: "./gradlew dependencies --write-locks (only if dependency locking is on)"} end),
           verify: ["./gradlew dependencyInsight --dependency \($ga) --configuration runtimeClasspath"]}
        else
          {commands: (if $c.direct then ["mvn versions:use-dep-version -Dincludes=\($ga) -DdepVersion=\($t) -DforceVersion=true -DgenerateBackupPoms=false"] else [] end),
           override: (if $c.direct then null else {file: "pom.xml", snippet: "<dependencyManagement>\n  <dependencies>\n    <dependency>\n      <groupId>\($c.group)</groupId>\n      <artifactId>\($c.artifact)</artifactId>\n      <version>\($t)</version>\n    </dependency>\n  </dependencies>\n</dependencyManagement>", then: "mvn -q dependency:resolve"} end),
           verify: ["mvn dependency:tree -Dincludes=\($ga)"]} end
    elif $c.eco == "nuget" then
      {commands: ["dotnet add \($c.manifests[0] // "<project>.csproj") package \($n) --version \($t)"],
       override: (if $c.direct then null else {file: "Directory.Packages.props", snippet: "<PackageVersion Include=\"\($n)\" Version=\"\($t)\" />   (with <CentralPackageTransitivePinningEnabled>true</CentralPackageTransitivePinningEnabled>)", then: "dotnet restore"} end),
       verify: ["dotnet list package --vulnerable --include-transitive"]}
    elif $c.eco == "gem" then
      {commands: ["bundle update --conservative \($n)"],
       fallback: "if Bundler cannot move \($n) to \($t), set the Gemfile requirement: gem '\($n)', '>= \($t)'",
       verify: ["bundle exec gem list \($n)", "bundle exec bundle-audit check --update"]}
    elif $c.eco == "composer" then
      {commands: (if $c.direct then ["composer require \"\($c.group)/\($n):^\($t)\""] else ["composer update \($c.group)/\($n) --with-dependencies"] end),
       fallback: "composer why-not \($c.group)/\($n) \($t)   # shows which constraint blocks the update",
       verify: ["composer audit", "composer show \($c.group)/\($n)"]}
    elif $c.eco == "hex" then
      {commands: ["mix deps.update \($n)"],
       fallback: "if the requirement blocks it, set {:\($n), \"~> \($t)\"} in mix.exs (add override: true for a transitive dependency)",
       verify: ["mix deps.tree | grep \($n)", "mix hex.audit"]}
    elif $c.eco == "pub" then
      ($c.manager) as $m
      | {commands: [if $c.direct then "\($m) pub add \($n):^\($t)" else "\($m) pub upgrade \($n)" end],
         override: (if $c.direct then null else {file: "pubspec.yaml", snippet: "dependency_overrides:\n  \($n): \($t)", then: "\($m) pub get"} end),
         verify: ["\($m) pub deps | grep \($n)"]}
    elif $c.eco == "swift" then
      {commands: ["set .package(url: …\($n)…, from: \"\($t)\") in Package.swift", "swift package update \($n)"], verify: ["swift package show-dependencies"]}
    elif $c.eco == "cocoapods" then {commands: ["pod update \($n)"], verify: ["grep '\($n) (' Podfile.lock"]}
    elif $c.eco == "hackage" then {commands: ["cabal build --constraint='\($n) >= \($t)'"], fallback: "add `constraints: \($n) >= \($t)` to cabal.project", verify: ["cabal list --installed \($n)"]}
    else {commands: ["upgrade \($n) to \($t) with the project's package manager"], verify: []} end;

def md:
  "# Fix plan\n\n"
  + "Generated \(.generatedAt) for `\(.root)` from `\(.findings)`. \(.items | length) findings, in priority order.\n"
  + "Each section gives the target version, the exact lines to change, the commands, how to verify, and the tests to run.\n"
  + (.items | map(
      "\n## \(.rank). \(.id) · \(.name) \(.version) → \(.target // "no fix") · \(.severity | ascii_upcase)\(if .cvss then " \(.cvss)" else "" end)"
      + " · \(if .direct == true then "direct" elif .direct == false then "transitive" else "dependency type unknown" end) · reach: \(.reach.status)\n\n"
      + (if (.aliases | length) > 0 then "- Aliases: \(.aliases | join(", "))\n" else "" end)
      + "- Advisory: \(.title // "")\(if .url then " (\(.url))" else "" end) — source: \(.advisory.source)\n"
      + (if (.advisory.intervals | length) > 0 then "- Affected: " + (.advisory.intervals | map(">=\(.introduced)" + (if .fixed then " <\(.fixed)" elif .last_affected then " <=\(.last_affected)" else "" end)) | join("; ")) + "\n" else "" end)
      + (if (.advisory.fix_refs | length) > 0 then "- Fix commits: " + (.advisory.fix_refs[0:3] | join(" ")) + "\n" else "" end)
      + (if .shared_with then "- Same upgrade as §\(.shared_with): \(.name) → \(.target).\n"
         elif .target == null then "- **No fixed version is published.** Options: replace the package, apply a mitigation, or record a VEX decision (`aastack vapt vex`).\n"
         else
           "- Target: **\(.target)** — " + (if .major_upgrade then "**major upgrade, expect breaking changes**: no fix exists on the \(.version | line_of).x line; read the release notes below.\n" else "lowest fixed version on the installed \(.version | line_of).x line.\n" end)
           + (if (.also_fixes | length) > 0 then "- Also fixes: \(.also_fixes | join(", "))\n" else "" end)
           + (if .latest then "- Latest release: \(.latest)\n" else "" end)
           + (if (.paths | length) > 0 then "- Pulled in by: " + (.paths | map(join(" > ")) | join("; ")) + "\n" else "" end)
           + (if (.parents | length) > 0 then "- Parent ranges (package-lock.json): " + (.parents | map("\(.parent)@\(.parent_version) wants \"\(.range)\" (\(if .ok then "a fixed version is allowed" else "blocks the fix" end))") | join("; ")) + "\n" else "" end)
           + ((.bumps // []) | map("- Parent release that fixes it: \(.parent) \(.from) → \(.version) (depends on \"\(.range)\")\(if .direct then "; direct dependency, bump it" else "; transitive, comes with the direct bump" end).\n") | join(""))
           + "\n### Edits\n\n"
           + (if (.edits | length) == 0 then "No declaration found in the repository's manifests; the lockfile is regenerated by the command.\n"
              else (.edits | map("- `\(.file):\(.line)` (\(.kind)): `\(.current | gsub("^\\s+"; ""))`" + (if (.proposed // "") != "" then " → `\(.proposed | gsub("^\\s+"; ""))`" else " (regenerated by the command)" end)) | join("\n")) + "\n" end)
           + (if .fix.override then "\nIf the command leaves \(.name) below \(.target), pin it in `\(.fix.override.file)`:\n\n```\n\(.fix.override.snippet)\n```\n\nthen run `\(.fix.override.then)`.\n" else "" end)
           + "\n### Commands\n\n```bash\n" + ((.fix.commands // []) | join("\n")) + "\n```\n"
           + (if .fix.fallback then "\nIf that fails: \(.fix.fallback)\n" else "" end)
           + (if .fix.note then "\nNote: \(.fix.note)\n" else "" end)
           + "\n### Verify\n\n```bash\n" + (((.fix.verify // []) + ["aastack vapt scan && aastack vapt triage --id \(.id)"]) | join("\n")) + "\n```\n"
         end)
      + (if (.reach.sites | length) > 0 then "\n### Usage in this repository\n\n" + (.reach.sites[0:10] | map("- `\(.file)\(if .line then ":\(.line)" else "" end)` \(.relation)\(if (.members | length) > 0 then " — members: " + (.members | join(", ")) else "" end) (\(.source))") | join("\n")) + "\n"
         elif .reach.status == "not_found" then "\n### Usage in this repository\n\nNo import found in first-party code" + (if (.reach.via | length) > 0 then "; pulled in by " + (.reach.via | map("\(.base) (\(.status))") | join(", ")) else "" end) + ".\n" else "" end)
      + (if .notes then "\n### Release notes \(.version) → \(.target)\n\nSource: \(.notes.source). " + (if (.notes.flagged | length) == 0 then "No breaking-change lines flagged.\n" else "Flagged lines:\n\n" + (.notes.flagged[0:15] | map("- \(.)") | join("\n")) + "\n" end)
         + (if (.breaking_hits | length) > 0 then "\nCall sites to check (members used here appear in flagged lines): " + (.breaking_hits | join(", ")) + "\n" else "" end) else "" end)
      + (if .vex_hint then "\n### VEX\n\n\(.vex_hint)\n" else "" end)
      + "\n### Tests\n\n```bash\n" + ((.tests | if length == 0 then ["# no test command detected: run the project's test suite"] else . end) | join("\n")) + "\n```\n"
      + (if (.test_files | length) > 0 then "\nTests that import the affected files: " + (.test_files | map("`\(.)`") | join(", ")) + "\n" else "" end)
    ) | join(""));
