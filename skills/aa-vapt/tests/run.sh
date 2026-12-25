#!/usr/bin/env bash
# run.sh — aa-vapt tests. Offline: a local fake server (python3) serves registry and OSV fixtures.
# Usage: tests/run.sh [-v]      AA_LIVE=1 tests/run.sh   also runs live registry checks.
set -eo pipefail
T=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
S="$T/../scripts"; F="$T/fixtures"
verbose=false; [[ "${1:-}" == -v ]] && verbose=true
command -v python3 >/dev/null || { echo "tests need python3 (for the fake HTTP server)" >&2; exit 2; }
base="${AA_TEST_TMP:-${TMPDIR:-/tmp}}"
W=$(mktemp -d "$base/aa-vapt-test.XXXXXX")
cleanup() { [[ -n "${srv:-}" ]] && kill "$srv" 2>/dev/null; rm -rf "$W"; }
trap cleanup EXIT

pass=0; fail=0
ok() { pass=$((pass + 1)); $verbose && printf 'ok   %s\n' "$1"; return 0; }
bad() { fail=$((fail + 1)); printf 'FAIL %s\n' "$1"; [[ -n "${2:-}" ]] && printf '     %s\n' "$2" | head -n 20; return 0; }
check() { local name="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$name"; else bad "$name"; fi; }
eq() { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1" "want [$3] got [$2]"; fi; }
has() { if printf '%s' "$2" | grep -q -F -- "$3"; then ok "$1"; else bad "$1" "missing [$3] in: $(printf '%s' "$2" | head -c 600)"; fi; }

# ---------------------------------------------------------------- fake server
python3 "$T/fake_server.py" "$F/http" "$W/port" & srv=$!
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do [[ -s "$W/port" ]] && break; sleep 0.2; done
[[ -s "$W/port" ]] || { echo "fake server did not start" >&2; exit 2; }
U="http://127.0.0.1:$(cat "$W/port")"
export NO_PROXY="127.0.0.1,localhost${NO_PROXY:+,$NO_PROXY}" no_proxy="127.0.0.1,localhost${no_proxy:+,$no_proxy}"
export AA_VAPT_CACHE="$W/cache" AA_OSV_URL="$U/osv" AA_OSV_BUCKET_URL="$U/osvbucket" AA_NPM_REGISTRY="$U/npm"
export AA_PYPI_URL="$U/pypi" AA_CRATES_URL="$U/crates" AA_GOPROXY_URL="$U/goproxy" AA_MAVEN_URL="$U/maven" AA_RUBYGEMS_URL="$U/rubygems"
export AA_PACKAGIST_URL="$U/packagist" AA_NUGET_URL="$U/nuget" AA_PUB_URL="$U/pub" AA_HEX_URL="$U/hex" AA_TRIVY_RELEASES="$U/trivy"
export AA_DEPSDEV_URL="$U/depsdev" AA_ECOSYSTEMS_URL="$U/ecosystems" AA_GITHUB_API="$U/ghapi" AA_GITHUB_RAW="$U/ghraw"
export AA_EPSS_URL="$U/epss" AA_KEV_URL="$U/kev"

# ---------------------------------------------------------------- lint
for f in "$S"/*.sh "$T"/run.sh; do
  check "bash -n $(basename "$f")" bash -n "$f"
  [[ "$f" == "$T/run.sh" ]] || check "executable $(basename "$f")" test -x "$f"
  [[ "$f" == "$T/run.sh" ]] || check "--help $(basename "$f")" bash "$f" --help
done
# bash 3.2 portability is checked by the top-level tests/run.sh --lint-only.
if grep -n -i -E 'User-Agent: [^"]*@|ajay' "$S"/*.sh "$T/../lib"/*.sh >/dev/null; then bad "no personal data in requests"; else ok "no personal data in requests"; fi

# ---------------------------------------------------------------- purl
eq "purl parse npm scoped" "$(bash "$S/purl.sh" parse 'pkg:npm/%40babel/core@7.0.0' | jq -r '"\(.namespace)/\(.name)@\(.version)"')" "@babel/core@7.0.0"
eq "purl pypi normalise" "$(bash "$S/purl.sh" build '{"type":"pypi","name":"Django_REST.framework","version":"3.0"}')" "pkg:pypi/django-rest.framework@3.0"
eq "purl maven" "$(bash "$S/purl.sh" parse 'pkg:maven/org.apache.logging.log4j/log4j-core@2.14.1?type=jar' | jq -r '.qualifiers.type')" "jar"
eq "purl base" "$(bash "$S/purl.sh" base 'pkg:golang/github.com/gin-gonic/gin@v1.9.0#sub')" "pkg:golang/github.com/gin-gonic/gin"

# ---------------------------------------------------------------- version logic
J() { jq -L "$T/../lib" -n -r "$@"; }
eq "vsort" "$(J 'include "vapt"; ["1.10.0","1.2.0-rc.1","1.2","0.9"] | vsort | join(" ")')" "0.9 1.2.0-rc.1 1.2 1.10.0"
eq "semver ^" "$(J 'include "vapt"; ["1.2.6","2.0.0","1.2.4"] | map(. as $v | "^1.2.5" | semver_satisfies($v)) | map(tostring) | join(" ")')" "true false false"
eq "semver ~ and ||" "$(J 'include "vapt"; ["1.2.9","1.3.0","3.1.0"] | map(. as $v | "~1.2.0 || >=3" | semver_satisfies($v)) | map(tostring) | join(" ")')" "true false true"

# ---------------------------------------------------------------- scan (fixture SBOM; Trivy is not needed)
cp -R "$F/repo-npm" "$W/repo-npm"; R="$W/repo-npm"
mkdir -p "$R/.aastack/out"; cp "$F/graph-npm.json" "$R/.aastack/out/graph.json"
out=$(bash "$S/vapt-scan.sh" --root "$R" --sbom "$F/sbom/trivy-npm.cdx.json" 2>&1) || bad "scan runs" "$out"
FJ="$R/.aastack/out/vapt/findings.json"
eq "scan total" "$(jq -r '.summary.total' "$FJ")" "5"
eq "scan direct/transitive" "$(jq -r '"\(.summary.direct)/\(.summary.transitive)"' "$FJ")" "3/2"
eq "scan first is critical" "$(jq -r '.findings[0].severity' "$FJ")" "critical"
eq "scan qs introduced by express" "$(jq -r '.findings[] | select(.name == "qs") | .introduced_by | join(",")' "$FJ")" "express@4.17.1"
eq "scan manifest location" "$(jq -r '.findings[] | select(.name == "lodash") | .locations | index("package.json") != null' "$FJ" | head -n 1)" "true"

# ---------------------------------------------------------------- advisory: API, then bucket fallback
out=$(bash "$S/vapt-advisory.sh" --root "$R" --findings "$FJ" 2>&1) || bad "advisory runs" "$out"
A="$R/.aastack/out/vapt/advisories.json"
eq "advisory source api" "$(jq -r '[.[].source] | unique | join(",")' "$A")" "osv-api"
eq "advisory qs fixed on 6.7 line" "$(jq -r 'to_entries[] | select(.key | test("qs")) | .value.intervals[] | select(.introduced == "6.7.0") | .fixed' "$A")" "6.7.3"
eq "advisory lodash affected" "$(jq -r 'to_entries[] | select(.key | startswith("CVE-2021-23337")) | .value.affected_installed' "$A")" "true"
rm -rf "$W/cache"
out=$(AA_OSV_URL="http://127.0.0.1:9" bash "$S/vapt-advisory.sh" --root "$R" --findings "$FJ" 2>&1) || bad "advisory bucket runs" "$out"
eq "advisory bucket fallback" "$(jq -r '[.[] | select(.source == "osv-bucket")] | length' "$A")" "2"
out=$(bash "$S/vapt-advisory.sh" --root "$R" --findings "$FJ" 2>&1) || true
has "advisory single purl" "$(bash "$S/vapt-advisory.sh" 'pkg:npm/qs@6.7.0' 2>&1)" "GHSA-hrpp-h998-j3pp"

# ---------------------------------------------------------------- reach
out=$(bash "$S/vapt-reach.sh" --root "$R" --findings "$FJ" 2>&1) || bad "reach runs" "$out"
RJ="$R/.aastack/out/vapt/reach.json"
eq "reach lodash called" "$(jq -r '.[] | select(.name == "lodash") | .status' "$RJ")" "called"
eq "reach lodash members" "$(jq -r '.[] | select(.name == "lodash") | .members | join(",")' "$RJ")" "merge,template"
eq "reach minimist not_found" "$(jq -r '.[] | select(.name == "minimist") | .status' "$RJ")" "not_found"
eq "reach qs via express" "$(jq -r '.[] | select(.name == "qs") | .via[0].base' "$RJ")" "pkg:npm/express"
if command -v ast-grep >/dev/null 2>&1 || command -v sg >/dev/null 2>&1; then
  out=$(bash "$S/vapt-reach.sh" --root "$R" --findings "$FJ" --graph "$W/none.json" --out "$W/reach2.json" 2>&1) || bad "reach ast-grep runs" "$out"
  eq "reach ast-grep lodash" "$(jq -r '.[] | select(.name == "lodash") | .status' "$W/reach2.json")" "imported"
fi

# ---------------------------------------------------------------- triage
printf 'cve,epss,percentile\nCVE-2021-23337,0.9,0.99\nCVE-2021-44906,0.01,0.5\n' > "$W/epss.csv"
printf '{"vulnerabilities":[{"cveID":"CVE-2021-23337","dateAdded":"2024-01-01"}]}' > "$W/kev.json"
out=$(bash "$S/vapt-triage.sh" --root "$R" --findings "$FJ" --epss "$W/epss.csv" --kev "$W/kev.json" --format tsv 2>&1) || bad "triage runs" "$out"
TJ="$R/.aastack/out/vapt/triage.json"
eq "triage rank 1 = KEV + called" "$(jq -r '.[0].id' "$TJ")" "CVE-2021-23337"
eq "triage kev flag" "$(jq -r '.[0].kev != null' "$TJ")" "true"
eq "triage --reachable" "$(bash "$S/vapt-triage.sh" --root "$R" --findings "$FJ" --reachable --format json 2>/dev/null | jq -r 'map(.name) | unique | join(",")')" "express,lodash"
has "triage md" "$(bash "$S/vapt-triage.sh" --root "$R" --findings "$FJ" --format md --top 2 2>/dev/null)" "CVE-"

# ---------------------------------------------------------------- notes
N=$(bash "$S/vapt-notes.sh" --changelog "$F/notes/qs-CHANGELOG.md" --from 6.7.0 --to 6.7.3 --json 2>&1) || bad "notes runs" "$N"
eq "notes qs sections" "$(jq -r '[.sections[].version] | join(" ")' <<<"$N")" "6.7.1 6.7.2 6.7.3"
N=$(bash "$S/vapt-notes.sh" --changelog "$F/notes/express-History.md" --from 4.17.1 --to 4.20.0 --json 2>&1) || bad "notes express runs" "$N"
eq "notes express first/last" "$(jq -r '[.sections[0].version, .sections[-1].version] | join(" ")' <<<"$N")" "4.17.2 4.20.0"
check "notes express flags breaking lines" jq -e '.flagged | length > 0' <<<"$N"

# ---------------------------------------------------------------- plan (npm)
out=$(bash "$S/vapt-plan.sh" --root "$R" --no-notes 2>&1) || bad "plan runs" "$out"
PJ="$R/.aastack/out/vapt/plan.json"; PM="$R/.aastack/out/vapt/plan.md"
pt() { jq -r --arg n "$1" "[.items[] | select(.name == \$n)][0] | $2" "$PJ"; }
eq "plan lodash same-major target" "$(pt lodash .target)" "4.17.21"
eq "plan lodash command" "$(pt lodash '.fix.commands[0]')" "npm install lodash@4.17.21"
eq "plan lodash manifest edit" "$(pt lodash '.edits[] | select(.kind == "manifest") | "\(.file):\(.line) \(.proposed | gsub("^ +"; ""))"')" 'package.json:10 "lodash": "^4.17.21"'
eq "plan express lowest fix on 4.x" "$(pt express .target)" "4.19.2"
eq "plan express exact pin kept" "$(pt express '.fix.commands[0]')" "npm install --save-exact express@4.19.2"
eq "plan minimist in-range update" "$(pt minimist '.fix.commands[0]')" "npm update minimist"
eq "plan qs blocked by parents" "$(pt qs '[.parents[] | select(.ok | not)] | length')" "2"
eq "plan qs bump direct parent" "$(pt qs '.fix.commands[0]')" "npm install express@4.17.3"
eq "plan qs override snippet" "$(pt qs '.fix.override.snippet')" '"overrides": { "qs": "6.7.3" }'
eq "plan shared upgrade" "$(jq -r '[.items[] | select(.name == "lodash")][1].shared_with' "$PJ")" "1"
has "plan ends with tests" "$(tail -n 4 "$PM")" "npm test"
has "plan vex hint is a suggestion" "$(cat "$PM")" "--state not_affected --justification code_not_reachable"
check "plan not major" jq -e '[.items[].major_upgrade] | all(. == false)' "$PJ"

# ---------------------------------------------------------------- plan (other ecosystems, offline)
cp -R "$F/repo-multi" "$W/repo-multi"; M="$W/repo-multi"
out=$(bash "$S/vapt-plan.sh" --root "$M" --findings "$F/findings-multi.json" --offline 2>&1) || bad "plan multi runs" "$out"
PJ="$M/.aastack/out/vapt/plan.json"; PM="$M/.aastack/out/vapt/plan.md"
eq "plan pypi" "$(pt requests '.fix.commands[0]')" "pip install 'requests==2.31.0'"
eq "plan pypi edit" "$(pt requests '.edits[0] | "\(.file):\(.line)"')" "requirements.txt:2"
eq "plan go" "$(pt golang.org/x/net '.fix.commands | join(" && ")')" "go get golang.org/x/net@v0.23.0 && go mod tidy"
eq "plan go edit" "$(pt golang.org/x/net '.edits[0].proposed | gsub("^\\s+"; "")')" "golang.org/x/net v0.23.0 // indirect"
eq "plan cargo transitive" "$(pt smallvec '.fix.commands[0]')" "cargo update -p smallvec@1.6.0 --precise 1.6.1"
eq "plan maven lowest fix on 2.x" "$(pt org.apache.logging.log4j:log4j-core .target)" "2.15.0"
eq "plan maven property edit" "$(pt org.apache.logging.log4j:log4j-core '.edits[] | select(.kind == "property") | .proposed | gsub("^\\s+"; "")')" "<log4j.version>2.15.0</log4j.version>"
has "plan maven command" "$(pt org.apache.logging.log4j:log4j-core '.fix.commands[0]')" "versions:use-dep-version -Dincludes=org.apache.logging.log4j:log4j-core -DdepVersion=2.15.0"
eq "plan nuget major" "$(pt Newtonsoft.Json '.major_upgrade')" "true"
eq "plan nuget command" "$(pt Newtonsoft.Json '.fix.commands[0]')" "dotnet add App.csproj package Newtonsoft.Json --version 13.0.1"
has "plan major flagged" "$(cat "$PM")" "major upgrade, expect breaking changes"
eq "plan gem same line" "$(pt rack .target)" "2.2.6.3"
eq "plan gem command" "$(pt rack '.fix.commands[0]')" "bundle update --conservative rack"
eq "plan composer" "$(pt guzzlehttp/guzzle '.fix.commands[0]')" 'composer require "guzzlehttp/guzzle:^7.4.5"'
eq "plan hex" "$(pt plug '.fix.commands[0]')" "mix deps.update plug"
eq "plan pub" "$(pt http '.fix.commands[0]')" "dart pub add http:^0.13.6"
for c in "go test ./..." "cargo test" "mvn -q test" "mix test"; do has "plan tests: $c" "$(pt requests '.tests | join("|")')" "$c"; done

# ---------------------------------------------------------------- vex
out=$(bash "$S/vapt-vex.sh" --root "$R" 2>&1) || bad "vex runs" "$out"
V="$R/.aastack/out/vapt/vex.cdx.json"
eq "vex never auto not_affected" "$(jq -r '[.vulnerabilities[].analysis.state] | unique | join(",")' "$V")" "in_triage"
check "vex refuses not_affected without justification" bash -c "! bash '$S/vapt-vex.sh' --root '$R' --id CVE-2021-44906 --state not_affected --detail x"
check "vex refuses not_affected without detail" bash -c "! bash '$S/vapt-vex.sh' --root '$R' --id CVE-2021-44906 --state not_affected --justification code_not_reachable"
check "vex refuses bad justification" bash -c "! bash '$S/vapt-vex.sh' --root '$R' --id CVE-2021-44906 --state not_affected --justification because --detail x"
out=$(bash "$S/vapt-vex.sh" --root "$R" --id CVE-2021-44906 --purl pkg:npm/minimist@1.2.5 --state not_affected --justification code_not_reachable --detail "dev-only build tool" --by tester 2>&1) || bad "vex decision" "$out"
bash "$S/vapt-vex.sh" --root "$R" >/dev/null 2>&1
eq "vex human decision" "$(jq -r '.vulnerabilities[] | select(.id == "CVE-2021-44906") | "\(.analysis.state) \(.analysis.justification)"' "$V")" "not_affected code_not_reachable"
eq "vex others stay in_triage" "$(jq -r '[.vulnerabilities[] | select(.id != "CVE-2021-44906") | .analysis.state] | unique | join(",")' "$V")" "in_triage"
eq "vex bom-link" "$(jq -r '.vulnerabilities[0].affects[0].ref | startswith("urn:cdx:")' "$V")" "true"
eq "openvex mapping" "$(jq -r '.statements[] | select(.vulnerability.name == "CVE-2021-44906") | "\(.status) \(.justification)"' "$R/.aastack/out/vapt/vex.openvex.json")" "not_affected vulnerable_code_not_in_execute_path"
jq '.findings |= map(select(.name != "lodash"))' "$FJ" > "$W/f2.json"
bash "$S/vapt-vex.sh" --root "$R" --findings "$W/f2.json" --previous "$FJ" --out "$W/v2.json" >/dev/null 2>&1
eq "vex resolved from previous scan" "$(jq -r '[.vulnerabilities[] | select(.analysis.state == "resolved") | .id] | sort | join(",")' "$W/v2.json")" "CVE-2020-28500,CVE-2021-23337"

# ---------------------------------------------------------------- dep-guard (fake npm registry)
out=$(bash "$S/dep-guard.sh" lodash 2>&1); rc=$?
eq "guard existing ok" "$rc:$(cut -f1 <<<"$out")" "0:OK"
out=$(bash "$S/dep-guard.sh" lodahs 2>&1) && rc=0 || rc=$?
eq "guard missing typosquat exits 1" "$rc" "1"
has "guard typosquat hint" "$out" "lodash"
has "guard missing" "$out" "not found"
out=$(bash "$S/dep-guard.sh" --json pypi:reqeusts cargo:serde_jsno 2>/dev/null) || true
has "guard typosquat pypi" "$out" "requests"
has "guard typosquat cargo (transposition)" "$out" "serde_json"
out=$(bash "$S/dep-guard.sh" --json --diff "$F/guard.diff" 2>/dev/null) || true
eq "guard diff names" "$(jq -r 'map("\(.ecosystem):\(.name)") | sort | join(" ")' <<<"$out")" "gem:rack-attack golang:github.com/spf13/cobra npm:@types/node npm:expres pypi:huggingface-cli"
eq "guard diff expres flagged" "$(jq -r '.[] | select(.name == "expres") | .problems | map(select(test("typosquat"))) | length' <<<"$out")" "1"

# ---------------------------------------------------------------- install (fake release)
mkdir -p "$W/rel/x" "$F/http/trivy/download/v9.9.9" 2>/dev/null || true
printf '#!/bin/sh\necho "Version: 9.9.9"\n' > "$W/rel/x/trivy"; chmod +x "$W/rel/x/trivy"
case "$(uname -s)" in Darwin) os=macOS ;; *) os=Linux ;; esac
case "$(uname -m)" in arm64|aarch64) arch=ARM64 ;; *) arch=64bit ;; esac
asset="trivy_9.9.9_${os}-${arch}.tar.gz"
mkdir -p "$W/srv/trivy/download/v9.9.9"
(cd "$W/rel/x" && tar -czf "$W/srv/trivy/download/v9.9.9/$asset" trivy)
sum=$( (command -v sha256sum >/dev/null && sha256sum "$W/srv/trivy/download/v9.9.9/$asset" || shasum -a 256 "$W/srv/trivy/download/v9.9.9/$asset") | awk '{print $1}')
printf '%s  %s\n' "$sum" "$asset" > "$W/srv/trivy/download/v9.9.9/trivy_9.9.9_checksums.txt"
rmdir "$F/http/trivy/download/v9.9.9" "$F/http/trivy/download" "$F/http/trivy" 2>/dev/null || true
python3 "$T/fake_server.py" "$W/srv" "$W/port2" & srv2=$!
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do [[ -s "$W/port2" ]] && break; sleep 0.2; done
U2="http://127.0.0.1:$(cat "$W/port2")"
out=$(AA_TRIVY_RELEASES="$U2/trivy" bash "$S/vapt-install.sh" --version 9.9.9 --dir "$W/bin" 2>&1) || bad "install runs" "$out"
check "install binary" test -x "$W/bin/trivy"
printf 'deadbeef  %s\n' "$asset" > "$W/srv/trivy/download/v9.9.9/trivy_9.9.9_checksums.txt"
check "install rejects bad checksum" bash -c "! AA_TRIVY_RELEASES='$U2/trivy' bash '$S/vapt-install.sh' --version 9.9.9 --dir '$W/bin2' --force"
kill "$srv2" 2>/dev/null || true

# ---------------------------------------------------------------- live (AA_LIVE=1)
if [[ "${AA_LIVE:-0}" == 1 ]]; then
  unset AA_OSV_URL AA_OSV_BUCKET_URL AA_NPM_REGISTRY AA_PYPI_URL AA_CRATES_URL AA_GOPROXY_URL AA_MAVEN_URL AA_RUBYGEMS_URL AA_PACKAGIST_URL AA_NUGET_URL AA_PUB_URL AA_HEX_URL AA_TRIVY_RELEASES AA_DEPSDEV_URL AA_ECOSYSTEMS_URL AA_GITHUB_API AA_GITHUB_RAW AA_EPSS_URL AA_KEV_URL
  export AA_VAPT_CACHE="$W/livecache"
  has "live repo npm" "$(bash "$S/purl-repo.sh" pkg:npm/express 2>&1)" "github.com/expressjs/express"
  has "live repo pypi" "$(bash "$S/purl-repo.sh" pkg:pypi/requests 2>&1)" "github.com/psf/requests"
  has "live repo cargo" "$(bash "$S/purl-repo.sh" pkg:cargo/serde 2>&1)" "github.com/serde-rs/serde"
  has "live repo golang" "$(bash "$S/purl-repo.sh" pkg:golang/github.com/gin-gonic/gin 2>&1)" "github.com/gin-gonic/gin"
  has "live repo gem" "$(bash "$S/purl-repo.sh" pkg:gem/rack 2>&1)" "github.com/rack/rack"
  has "live notes npm artifact" "$(bash "$S/vapt-notes.sh" --purl pkg:npm/qs --from 6.7.0 --to 6.7.3 --json 2>&1)" "6.7.3"
  has "live advisory (API or bucket)" "$(bash "$S/vapt-advisory.sh" --root "$R" --findings "$FJ" 2>&1; jq -r '[.[].source] | unique | join(",")' "$R/.aastack/out/vapt/advisories.json")" "osv"
  out=$(bash "$S/dep-guard.sh" lodash pypi:requests cargo:serde gem:rails 2>&1); rc=$?
  eq "live guard ok" "$rc" "0"
  out=$(bash "$S/dep-guard.sh" npm:aastack-surely-missing-pkg-0000 2>&1) && rc=0 || rc=$?
  eq "live guard missing" "$rc" "1"
fi

printf 'aa-vapt: %d passed, %d failed\n' "$pass" "$fail"
((fail == 0))
