#!/usr/bin/env bash
# Tests for the aa-structure skill: the rule library (ast-grep test) and every script on a temp repo.
# Usage: skills/aa-structure/tests/run.sh   (exit 1 on any failure)
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SKILL=$(cd -P "$HERE/.." && pwd)
S="$SKILL/scripts"
# shellcheck source=../../../lib/common.sh
. "$SKILL/../../lib/common.sh"
aa_sg_init
aa_tmpdir T

fails=0
ok()   { printf '  ok    %s\n' "$1"; }
bad()  { printf '  FAIL  %s\n' "$1"; fails=$((fails + 1)); }
check() { local name="$1"; shift; if "$@" >"$T/log" 2>&1; then ok "$name"; else bad "$name"; sed 's/^/        /' "$T/log" | tail -20; fi; }
expect_exit() { # name code cmd...
  local name="$1" want="$2" rc=0; shift 2
  "$@" >"$T/log" 2>&1 || rc=$?
  if ((rc == want)); then ok "$name"; else bad "$name (exit $rc, want $want)"; sed 's/^/        /' "$T/log" | tail -20; fi
}

echo "== library"
ids=$(cat "$SKILL"/rules/*/*.yml | sed -n 's/^id: *//p' | sort)
dups=$(printf '%s\n' "$ids" | uniq -d)
[[ -z "$dups" ]] && ok "rule ids are unique" || bad "duplicate rule ids: $dups"
missing=""
for f in "$SKILL"/rules/*/*.yml; do
  id=$(basename "$f" .yml)
  [[ "$(sed -n 's/^id: *//p' "$f")" == "$id" ]] || missing="$missing $id(id!=file)"
  [[ -f "$SKILL/rule-tests/$id-test.yml" ]] || missing="$missing $id(no-test)"
  for k in '^severity:' '^  standard:' '^  rationale:' '^  aa_standard:'; do grep -q "$k" "$f" || missing="$missing $id(${k#^})"; done
  grep -q "\`$id\`" "$SKILL/references/standards-catalog.md" || missing="$missing $id(not-in-catalog)"
done
[[ -z "$missing" ]] && ok "every rule: file name = id, has a test, metadata and a catalog line" || bad "rule problems:$missing"
printf 'ruleDirs:\n  - %s\ntestConfigs:\n  - testDir: %s\n' "$SKILL/rules" "$SKILL/rule-tests" > "$T/lib-sg.yml"
check "ast-grep test over the library ($(printf '%s\n' "$ids" | wc -l | tr -d ' ') rules)" "${AA_SG[@]}" test -c "$T/lib-sg.yml" --skip-snapshot-tests

echo "== scripts"
R="$T/repo"
mkdir -p "$R/src/domain" "$R/src/infra"
cd "$R"
git init -q .
git config user.email test@example.invalid; git config user.name test
printf 'export function total(xs: number[]): number {\n  console.log(xs);\n  return xs.length;\n}\n' > src/a.ts
printf "import { db } from '../infra/db';\nexport const order = db;\n" > src/domain/order.ts
printf 'export const db = 1;\n' > src/infra/db.ts
git add -A; git commit -qm init

for s in "$S"/*.sh; do expect_exit "$(basename "$s") --help" 0 "$s" --help; done
check "sg-init --list" "$S/sg-init.sh" --list
check "sg-init --with hygiene,architecture,typescript" "$S/sg-init.sh" --with hygiene,architecture,typescript
check "sg-init is idempotent" "$S/sg-init.sh" --with hygiene
grep -qxF '.aastack/out/' .gitignore && ok ".gitignore has .aastack/out/" || bad ".gitignore misses .aastack/out/"
[[ -f .aastack/utils/.gitkeep ]] && ok "utils folder kept with .gitkeep" || bad "no .aastack/utils/.gitkeep"
check "sg-test" "$S/sg-test.sh"

expect_exit "sg-check finds the layer violation (error)" 1 "$S/sg-check.sh"
expect_exit "sg-check --severity warning still fails" 1 "$S/sg-check.sh" --severity warning
check "sg-check --baseline write" "$S/sg-check.sh" --baseline write
check "sg-check --baseline check passes after write" "$S/sg-check.sh" --baseline check
printf 'export function g() {\n  try { run(); } catch (e) {}\n}\n' >> src/a.ts
expect_exit "a new violation fails --baseline check" 1 "$S/sg-check.sh" --baseline check
expect_exit "--changed sees the new violation" 1 "$S/sg-check.sh" --baseline check --changed HEAD
"$S/sg-check.sh" --format sarif --baseline check > "$T/out.sarif" 2>/dev/null || true
[[ "$(jq -r '.runs[0].results | length' "$T/out.sarif")" == 1 ]] && ok "sarif output has the one new result" || bad "sarif output"
"$S/sg-check.sh" --format github --baseline check > "$T/out.gh" 2>/dev/null || true
grep -q '^::error file=src/a.ts,line=6' "$T/out.gh" && ok "github annotation for the new finding" || { bad "github annotation"; cat "$T/out.gh"; }
"$S/sg-check.sh" --format json > "$T/out.json" 2>/dev/null || true
[[ "$(jq '.summary.total' "$T/out.json")" -ge 3 ]] && ok "json output" || bad "json output"
expect_exit "--files on a clean file passes" 0 "$S/sg-check.sh" --files src/infra/db.ts

cp .aastack/rules/hygiene/no-debugger-ts.yml .aastack/rules/copy.yml
expect_exit "sg-check rejects duplicate rule ids" 2 "$S/sg-check.sh"
grep -q 'duplicate rule id' "$T/log" && ok "duplicate id is named" || bad "duplicate id message"
printf 'id: broken-ts\nlanguage: TypeScript\nrule:\n  kind: no_such_kind\n' > .aastack/rules/copy.yml
expect_exit "sg-check rejects an invalid node kind" 2 "$S/sg-check.sh"
grep -q 'broken rule file: .aastack/rules/copy.yml' "$T/log" && ok "broken rule file is named" || bad "broken rule file not named"
rm .aastack/rules/copy.yml

hook_in() { printf '{"tool_name":"Edit","cwd":"%s","tool_input":{"file_path":"%s"}}' "$R" "$1"; }
hook_in "$R/src/a.ts" > "$T/h1"
expect_exit "sg-hook exits 2 on an error finding" 2 sh -c "'$S/sg-hook.sh' < '$T/h1'"
grep -q 'no-empty-catch-ts' "$T/log" && ok "sg-hook names the rule" || bad "sg-hook output"
printf 'export function h(a: number): number {\n  console.log(a);\n  return a;\n}\n' > src/warn.ts
hook_in "$R/src/warn.ts" > "$T/h2"
expect_exit "sg-hook exits 0 on warnings only" 0 sh -c "'$S/sg-hook.sh' < '$T/h2'"
hook_in "$R/README.md" > "$T/h3"
expect_exit "sg-hook ignores unsupported files" 0 sh -c "'$S/sg-hook.sh' < '$T/h3'"
expect_exit "sg-hook ignores bad input" 0 sh -c "echo not-json | '$S/sg-hook.sh'"
printf '{"cwd":"%s","tool_input":{"file_path":"%s/x.ts"}}' "$T" "$T" > "$T/h4"
expect_exit "sg-hook does nothing without sgconfig.yml" 0 sh -c "'$S/sg-hook.sh' < '$T/h4'"

check "sg-new-rule with snippets" "$S/sg-new-rule.sh" --id no-fetch-ts --lang TypeScript \
  --message 'Use the api client.' --standard 'HTTP calls go through src/api/client.' --pattern 'fetch($$$ARGS)' \
  --valid 'client.get("/x")' --invalid 'fetch("/x")'
[[ -f .aastack/rule-tests/no-fetch-ts-test.yml ]] && ok "sg-new-rule wrote the test file" || bad "no test file"
grep -q '^severity: warning' .aastack/rules/no-fetch-ts.yml && ok "new rules default to warning" || bad "default severity"
expect_exit "sg-new-rule refuses to overwrite" 1 "$S/sg-new-rule.sh" --id no-fetch-ts --lang TypeScript --message m --standard s

check "sg-standards writes docs/standards.md" "$S/sg-standards.sh"
check "sg-standards --check is clean" "$S/sg-standards.sh" --check
grep -q '`no-fetch-ts`' docs/standards.md && ok "standards list the new rule" || bad "standards miss the new rule"
"$S/sg-new-rule.sh" --id no-axios-ts --lang TypeScript --message m --standard s --pattern 'axios($$$)' >/dev/null 2>&1
expect_exit "sg-standards --check detects staleness" 1 "$S/sg-standards.sh" --check

"$S/sg-search.sh" -l TypeScript -p 'console.log($$$)' > "$T/s1" 2>&1
grep -q '^src/a.ts:2: console.log(xs);' "$T/s1" && ok "sg-search file:line: text" || { bad "sg-search output"; cat "$T/s1"; }
expect_exit "sg-search exits 0 with no matches" 0 "$S/sg-search.sh" -l TypeScript -p 'nothingMatches($$$)'
[[ "$("$S/sg-search.sh" -l TypeScript -p 'console.log($X)' --json 2>/dev/null | jq -r 'map(select(.file == "src/a.ts"))[0].vars.X')" == xs ]] && ok "sg-search --json captures" || bad "sg-search --json"
"$S/sg-search.sh" --kind catch_clause -l TypeScript -C 1 > "$T/s2" 2>&1
grep -q '^src/a.ts-5- ' "$T/s2" && ok "sg-search --kind with context" || { bad "sg-search --kind -C"; cat "$T/s2"; }
"$S/sg-explain.sh" -l TypeScript 'try { f() } catch (e) {}' > "$T/e1" 2>&1
grep -q 'catch_clause' "$T/e1" && ok "sg-explain prints node kinds" || { bad "sg-explain"; cat "$T/e1"; }
printf 'x = 1\ny = 2\n' | "$S/sg-explain.sh" -l Python > "$T/e2" 2>&1
grep -q 'assignment' "$T/e2" && ! grep -q Error "$T/e2" && ok "sg-explain reads stdin with several statements" || { bad "sg-explain stdin"; cat "$T/e2"; }

echo
if ((fails)); then echo "aa-structure: $fails failure(s)"; exit 1; fi
echo "aa-structure: all tests passed"
