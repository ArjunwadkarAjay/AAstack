# locate.awk — find the manifest and lockfile lines that declare a package version.
# Usage: awk -v eco=npm -v name=lodash -v group= -v ver=4.17.20 -v target=4.17.21 -f locate.awk FILE...
# Prints: file<TAB>line<TAB>kind<TAB>current<TAB>proposed   (kind: manifest | lockfile | property)
function esc(s) { gsub(/[][\\.*^$+?(){}|\/]/, "\\\\&", s); return s }
function base(f,   b) { b = f; sub(/^.*\//, "", b); return b }
function norm(s) { s = tolower(s); gsub(/[-_.]+/, "-", s); return s }
function vtok(s) { return match(s, /[0-9]+(\.[0-9A-Za-z]+)+(-[0-9A-Za-z.]+)?/) }
function propose(l,   i, out) {
  if (target == "") return ""
  i = index(l, ver)
  if (ver != "" && i > 0) return substr(l, 1, i - 1) target substr(l, i + length(ver))
  if (vtok(l)) return substr(l, 1, RSTART - 1) target substr(l, RSTART + RLENGTH)
  return ""
}
function emit(kind, l, p) { gsub(/\t/, " ", l); gsub(/\t/, " ", p); print FILENAME "\t" FNR "\t" kind "\t" l "\t" p }
BEGIN { n = esc(name); g = esc(group); want = 0 }
FNR == 1 { b = base(FILENAME); want = 0; prop = "" }
{
  l = $0
  if (want > 0) {
    want--
    if ((ver != "" && index(l, ver) > 0) || l ~ wantre) { emit(wantkind, l, (wantkind == "lockfile") ? "" : propose(l)); want = 0
      if (l ~ /\$\{[^}]+\}/) { prop = l; sub(/^.*\$\{/, "", prop); sub(/\}.*$/, "", prop) } }
    next
  }
  if (eco == "npm") {
    if (b == "package.json" && l ~ "\"" n "\"[ \t]*:") emit("manifest", l, propose(l))
    else if ((b == "package-lock.json" || b == "npm-shrinkwrap.json") && l ~ "\"node_modules/(.*/)?" n "\"[ \t]*:") { want = 3; wantkind = "lockfile"; wantre = "\"version\"" }
    else if (b == "yarn.lock" && l ~ "^\"?" n "@") { want = 3; wantkind = "lockfile"; wantre = "^[ \t]+version" }
    else if (b == "pnpm-lock.yaml" && ver != "" && (index(l, name "@" ver) > 0 || index(l, "/" name "/" ver) > 0)) emit("lockfile", l, "")
    else if (b == "bun.lock" && ver != "" && index(l, "\"" name "@" ver "\"") > 0) emit("lockfile", l, "")
  } else if (eco == "pypi") {
    if (b ~ /^requirements.*\.(txt|in)$/ || b ~ /\.in$/ || b == "constraints.txt") { t = l; sub(/[ \t]*[=<>!~;\[@ #].*$/, "", t); if (t != "" && norm(t) == norm(name)) emit("manifest", l, propose(l)) }
    else if (b == "pyproject.toml" || b == "setup.cfg" || b == "setup.py" || b == "Pipfile") {
      t = tolower(l); if (t ~ "[\"' ]" tolower(n) "[\"' =<>!~;\\[]" || t ~ "^" tolower(n) "[ \t]*=") emit("manifest", l, propose(l)) }
    else if ((b == "poetry.lock" || b == "uv.lock" || b == "pdm.lock") && tolower(l) ~ "^name = \"" tolower(n) "\"") { want = 2; wantkind = "lockfile"; wantre = "^version = " }
    else if (b == "Pipfile.lock" && tolower(l) ~ "\"" tolower(n) "\": \\{") { want = 12; wantkind = "lockfile"; wantre = "\"version\": \"==" }
  } else if (eco == "golang") {
    if (b == "go.mod" && l ~ "^[ \t]*(require[ \t]+)?" n "[ \t]+v[0-9]") emit("manifest", l, propose(l))
  } else if (eco == "cargo") {
    if (b == "Cargo.toml" && (l ~ "^[ \t]*" n "[ \t]*=" || l ~ "^\\[(.*\\.)?dependencies\\." n "\\]")) { if (l ~ /\]$/) { want = 3; wantkind = "manifest"; wantre = "^version" } else emit("manifest", l, propose(l)) }
    else if (b == "Cargo.lock" && l ~ "^name = \"" n "\"") { want = 1; wantkind = "lockfile"; wantre = "^version = " }
  } else if (eco == "maven") {
    if (b == "pom.xml" && l ~ "<artifactId>" n "</artifactId>") { want = 3; wantkind = "manifest"; wantre = "<version>" }
    else if (b == "pom.xml" && prop != "" && l ~ "<" esc(prop) ">") { emit("property", l, propose(l)) }
    else if ((b ~ /^build\.gradle(\.kts)?$/ || b ~ /\.versions\.toml$/) && (index(l, group ":" name) > 0 || (b ~ /toml$/ && l ~ "name[ \t]*=[ \t]*\"" n "\""))) emit("manifest", l, propose(l))
    else if (b == "gradle.lockfile" && index(l, group ":" name ":") == 1) emit("lockfile", l, "")
  } else if (eco == "nuget") {
    t = tolower(l)
    if ((b ~ /\.(cs|fs|vb)proj$/ || b == "Directory.Packages.props" || b == "Directory.Build.props") && index(t, "include=\"" tolower(name) "\"") > 0) {
      if (t ~ /version=/) emit("manifest", l, propose(l)); else { want = 2; wantkind = "manifest"; wantre = "<Version>" } }
    else if (b == "packages.config" && index(t, "id=\"" tolower(name) "\"") > 0) emit("manifest", l, propose(l))
    else if (b == "packages.lock.json" && index(t, "\"" tolower(name) "\": {") > 0) { want = 3; wantkind = "lockfile"; wantre = "\"resolved\"" }
  } else if (eco == "gem") {
    if ((b == "Gemfile" || b == "gems.rb" || b ~ /\.gemspec$/) && l ~ "(gem|dependency)[ \t(]+['\"]" n "['\"]") emit("manifest", l, propose(l))
    else if ((b == "Gemfile.lock" || b == "gems.locked") && l ~ "^    " n " \\(") emit("lockfile", l, "")
  } else if (eco == "composer") {
    if (b == "composer.json" && l ~ "\"" g "/" n "\"[ \t]*:") emit("manifest", l, propose(l))
    else if (b == "composer.lock" && l ~ "\"name\": \"" g "/" n "\"") { want = 2; wantkind = "lockfile"; wantre = "\"version\"" }
  } else if (eco == "hex") {
    if (b == "mix.exs" && l ~ "\\{:" n ",") emit("manifest", l, propose(l))
    else if (b == "mix.lock" && l ~ "\"" n "\": \\{") emit("lockfile", l, "")
  } else if (eco == "pub") {
    if (b == "pubspec.yaml" && l ~ "^[ \t]+" n ":") emit("manifest", l, propose(l))
    else if (b == "pubspec.lock" && l ~ "^  " n ":") { want = 6; wantkind = "lockfile"; wantre = "^    version:" }
  } else if (eco == "swift") {
    if (b == "Package.swift" && l ~ "\\.package\\(" && index(l, "/" name) > 0) emit("manifest", l, propose(l))
    else if (b == "Package.resolved" && l ~ "\"identity\" : \"" tolower(n) "\"") { want = 6; wantkind = "lockfile"; wantre = "\"version\"" }
  } else if (eco == "cocoapods") {
    if (b == "Podfile" && l ~ "pod[ \t]+['\"]" n "['\"/]") emit("manifest", l, propose(l))
    else if (b == "Podfile.lock" && l ~ "^  - " n " \\(") emit("lockfile", l, "")
  } else if (eco == "hackage") {
    if (b ~ /\.cabal$/ && l ~ "(^|[ ,])" n "([ \t]*[<>=^]|[ \t]*,|[ \t]*$)") emit("manifest", l, propose(l))
    else if (b ~ /freeze$/ && index(l, "any." name " ==") > 0) emit("lockfile", l, "")
  }
}
