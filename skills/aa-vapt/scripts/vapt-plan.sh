#!/usr/bin/env bash
# vapt-plan.sh — exact fix plan per finding: target version, manifest/lockfile lines, commands, tests.
#
# Usage: vapt-plan.sh [--root DIR] [--findings FILE] [--graph FILE] [--offline] [--no-notes] [--top N] [--id ID]
# Writes <out>/vapt/plan.md and plan.json: one section per finding, in triage order.
# Inputs it creates when missing: advisories.json (vapt-advisory), reach.json (vapt-reach), triage.json.
# Target version: the lowest fixed version on the installed version's line (same major; same minor
# for 0.x) that no known interval affects. Only when that line has no fix does it propose the next
# line, flagged "major upgrade, expect breaking changes", with the release-notes slice.
# Transitive npm dependencies: checks every parent range in package-lock.json; proposes
# `npm update`, a parent bump (lowest parent release whose range admits a fix) or an override.
# Each section ends with the project's test command(s) detected from the repository.
set -eo pipefail
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../../../lib/common.sh
. "$HERE/../../../lib/common.sh"
. "$HERE/../lib/vapt.sh"

root="."; findings=""; graph=""; notes=true; top=0; id=""
while (($#)); do
  case "$1" in
    --root) root="$2"; shift 2 ;;
    --findings) findings="$2"; shift 2 ;;
    --graph) graph="$2"; shift 2 ;;
    --offline) export AA_OFFLINE=1; shift ;;
    --no-notes) notes=false; shift ;;
    --top) top="$2"; shift 2 ;;
    --id) id="$2"; shift 2 ;;
    -h|--help) vapt_usage "$0"; exit 0 ;;
    *) aa_die "unknown option: $1" ;;
  esac
done
aa_need jq awk
root=$(aa_root "$root"); od=$(aa_out "$root" vapt)
[[ -n "$findings" ]] || findings="$od/findings.json"
[[ -f "$findings" ]] || aa_die "no findings: $findings (run: aastack vapt scan)"
[[ -n "$graph" ]] || graph="$(aa_out "$root")/graph.json"
aa_tmpdir tmp
pj() { jq -L "$VAPT_LIB" "$@"; }

[[ -f "$od/advisories.json" && "$od/advisories.json" -nt "$findings" ]] || bash "$HERE/vapt-advisory.sh" --root "$root" --findings "$findings" >/dev/null || aa_warn "advisory lookup failed; using Trivy data"
[[ -f "$od/advisories.json" ]] || echo '{}' > "$od/advisories.json"
[[ -f "$od/reach.json" && "$od/reach.json" -nt "$findings" ]] || bash "$HERE/vapt-reach.sh" --root "$root" --findings "$findings" --graph "$graph" >/dev/null 2>&1 || echo '[]' > "$od/reach.json"
bash "$HERE/vapt-triage.sh" --root "$root" --findings "$findings" --format json > /dev/null
cp "$od/triage.json" "$tmp/triage.json"

aa_list_files "$root" > "$tmp/files.txt" || true
grep -E '(^|/)(package\.json|package-lock\.json|npm-shrinkwrap\.json|yarn\.lock|pnpm-lock\.yaml|bun\.lock|requirements[^/]*\.(txt|in)|constraints\.txt|pyproject\.toml|setup\.cfg|setup\.py|Pipfile(\.lock)?|poetry\.lock|uv\.lock|pdm\.lock|go\.mod|Cargo\.(toml|lock)|pom\.xml|build\.gradle(\.kts)?|[^/]*\.versions\.toml|gradle\.lockfile|[^/]*\.(cs|fs|vb)proj|Directory\.(Packages|Build)\.props|packages\.config|packages\.lock\.json|Gemfile(\.lock)?|gems\.(rb|locked)|[^/]*\.gemspec|composer\.(json|lock)|mix\.(exs|lock)|pubspec\.(yaml|lock)|Package\.(swift|resolved)|Podfile(\.lock)?|[^/]*\.cabal|cabal\.project\.freeze)$' "$tmp/files.txt" \
  | grep -v -E '(^|/)(node_modules|vendor|\.git)/' > "$tmp/manifests.txt" || true
has() { grep -q -E "(^|/)$1\$" "$tmp/manifests.txt"; }
tests_json=$(vapt_test_commands "$root" | jq -R . | jq -s -c .)

# Graph: test files that import a given file (for "tests to run").
if [[ -f "$graph" ]]; then cp "$graph" "$tmp/graph.json"; else echo '{"edges":[]}' > "$tmp/graph.json"; fi

# ---------------------------------------------------------------- one record per component
pj -c --slurpfile adv "$od/advisories.json" '
  include "vapt"; include "plan";
  group_by(.purl) | map(sort_by(.rank)) | sort_by(.[0].rank) | .[]
  | . as $fs | $fs[0] as $f
  | ([$fs[] | $adv[0][.key] // empty]) as $a
  | {purl: $f.purl, base: ($f.purl | purl_base), eco: $f.ecosystem, name: $f.name, version: $f.version, direct: $f.direct,
     p: ($f.purl | purl_parse), ids: [$fs[].id], paths: $f.paths, introduced_by: $f.introduced_by,
     intervals: ([$a[].intervals[]] | unique), fixed_versions: ([$fs[].fixed_versions[]] | unique)}
  | . + (choose_target)' "$tmp/triage.json" > "$tmp/comps.jsonl"

: > "$tmp/comp-out.jsonl"
while IFS= read -r c; do
  eco=$(jq -r .eco <<<"$c"); name=$(jq -r .p.name <<<"$c"); group=$(jq -r '.p.namespace // ""' <<<"$c")
  ver=$(jq -r .version <<<"$c"); target=$(jq -r '.target // ""' <<<"$c"); direct=$(jq -r '.direct' <<<"$c"); disp=$(jq -r .name <<<"$c")
  lname="$name"; [[ "$eco" == npm && -n "$group" ]] && lname="$group/$name"
  [[ "$eco" == golang ]] && lname="$disp"
  # Edits: manifest and lockfile lines.
  : > "$tmp/loc.tsv"
  if [[ -s "$tmp/manifests.txt" ]]; then
    ltarget="$target"; [[ "$eco" == golang && -n "$target" ]] && ltarget="v${target#v}"
    (cd "$root" && awk -v eco="$eco" -v name="$lname" -v group="$group" -v ver="$ver" -v target="$ltarget" -f "$VAPT_LIB/locate.awk" $(cat "$tmp/manifests.txt") 2>/dev/null) > "$tmp/loc.tsv" || true
    # A version held in a property (${x.version}): the edit goes on the property definition.
    while IFS=$'\t' read -r lf _ _ cur _; do
      prop=$(printf '%s' "$cur" | sed -n 's/.*\${\([^}]*\)}.*/\1/p')
      [[ -n "$prop" ]] || continue
      grep -n -F "<$prop>" "$root/$lf" 2>/dev/null | head -n 1 | while IFS=: read -r ln rest; do
        printf '%s\t%s\tproperty\t%s\t%s\n' "$lf" "$ln" "$rest" "$(printf '%s' "$rest" | sed "s|>[^<]*<|>$target<|")"
      done
    done < "$tmp/loc.tsv" > "$tmp/loc2.tsv"
    cat "$tmp/loc2.tsv" >> "$tmp/loc.tsv"
  fi
  # Package manager.
  mgr=""
  case "$eco" in
    npm) mgr=npm; has pnpm-lock.yaml && mgr=pnpm; has yarn.lock && mgr=yarn; { has bun.lock || has bun.lockb; } && mgr=bun ;;
    pypi) mgr=pip; has 'requirements[^/]*\.in' && mgr=pip-tools; has Pipfile.lock && mgr=pipenv; has uv.lock && mgr=uv; has poetry.lock && mgr=poetry ;;
    maven) mgr=maven; { has build.gradle || has build.gradle.kts; } && ! has pom.xml && mgr=gradle ;;
    pub) mgr=dart; [[ -f "$root/pubspec.yaml" ]] && grep -q 'sdk: flutter' "$root/pubspec.yaml" && mgr=flutter ;;
    *) mgr="$eco" ;;
  esac
  # npm details: dev scope, exact pin, parents in package-lock.json, parent bump.
  dev=false; exact=false; echo '[]' > "$tmp/parents.json"; echo '[]' > "$tmp/bump.json"
  if [[ "$eco" == npm && -f "$root/package.json" ]]; then
    jq -e --arg n "$lname" '(.devDependencies // {})[$n] != null and ((.dependencies // {})[$n] == null)' "$root/package.json" >/dev/null && dev=true
    jq -e --arg n "$lname" '((.dependencies // {}) + (.devDependencies // {}))[$n] // "" | test("^[0-9]")' "$root/package.json" >/dev/null && exact=true
    if [[ "$direct" != true && -f "$root/package-lock.json" && -n "$target" ]]; then
      pj --arg n "$lname" --argjson c "$c" 'include "vapt"; include "plan"; npm_parents($n; $c.intervals; ($c.candidates + [$c.target] | unique))' "$root/package-lock.json" > "$tmp/parents.json"
      : > "$tmp/bumps.jsonl"
      for par in $(jq -r '.[] | select(.ok | not) | .parent' "$tmp/parents.json" | sort -u); do
        pe=$(vapt_urlenc "$par"); pe=${pe/\%40/@}
        isdirect=$(jq -r --arg p "$par" '(((.dependencies // {}) + (.devDependencies // {}) + (.optionalDependencies // {}))[$p] != null)' "$root/package.json")
        if vapt_get "$AA_NPM_REGISTRY/$pe" > "$tmp/pdoc.json" 2>/dev/null; then
          pv=$(jq -r --arg p "$par" '.[] | select(.parent == $p) | .parent_version' "$tmp/parents.json" | head -n 1)
          pj -c --arg n "$lname" --arg pv "$pv" --arg par "$par" --argjson d "$isdirect" --argjson c "$c" 'include "vapt"; include "plan"; npm_parent_bump($n; $pv; $c.intervals; ($c.candidates + [$c.target] | unique)) | if . then . + {parent: $par, from: $pv, direct: $d} else empty end' "$tmp/pdoc.json" >> "$tmp/bumps.jsonl"
        fi
      done
      jq -s '.' "$tmp/bumps.jsonl" > "$tmp/bump.json"
    fi
  fi
  # Release notes between the installed and the target version.
  echo 'null' > "$tmp/notes.json"
  if $notes && [[ -n "$target" && "${AA_OFFLINE:-0}" != 1 ]]; then
    bash "$HERE/vapt-notes.sh" --purl "$(jq -r .purl <<<"$c")" --from "$ver" --to "$target" --json > "$tmp/notes.json" 2>/dev/null || echo 'null' > "$tmp/notes.json"
    jq -e '.source != "none"' "$tmp/notes.json" >/dev/null 2>&1 || echo 'null' > "$tmp/notes.json"
  fi
  latest=""
  if [[ "${AA_OFFLINE:-0}" != 1 ]]; then latest=$(bash "$HERE/purl-repo.sh" "$(jq -r .base <<<"$c")" 2>/dev/null | jq -r '.latest // ""' || true); fi
  manis=$(jq -c -n --rawfile m "$tmp/manifests.txt" '$m | split("\n") | map(select(. != ""))')
  pj -c -n --argjson c "$c" --rawfile loc "$tmp/loc.tsv" --slurpfile parents "$tmp/parents.json" --slurpfile bump "$tmp/bump.json" \
    --slurpfile notes "$tmp/notes.json" --arg mgr "$mgr" --argjson dev "$dev" --argjson exact "$exact" --arg latest "$latest" \
    --argjson manis "$manis" --argjson tests "$tests_json" --arg lname "$lname" '
    include "vapt"; include "plan";
    ($loc | split("\n") | map(select(. != "") | split("\t") | {file: .[0], line: (.[1] | tonumber), kind: .[2], current: .[3], proposed: (.[4] // "")})) as $edits
    | ($bump[0]) as $b
    | ($c + {manager: $mgr, edits: $edits, parents: $parents[0], bumps: $b, notes: $notes[0], latest: (if $latest == "" then null else $latest end), tests: $tests})
    | . + {fix: (if .target == null then null else
             ({eco: .eco, manager: $mgr, name: (if .eco == "maven" then .p.name else $lname end), group: (.p.namespace // ""), artifact: .p.name,
               target: .target, direct: (.direct == true), dev: $dev, exact: $exact, installed: .version, ids: .ids,
               manifests: ([$edits[] | select(.kind == "manifest") | .file] + [$manis[] | select(test("\\.(cs|fs|vb)proj$"))] | unique),
               parents: $parents[0], bumps: $b} | commands) end)}' >> "$tmp/comp-out.jsonl"
done < "$tmp/comps.jsonl"

# ---------------------------------------------------------------- items in triage order
pj -n --slurpfile t "$tmp/triage.json" --slurpfile comps "$tmp/comp-out.jsonl" --slurpfile adv "$od/advisories.json" \
  --slurpfile g "$tmp/graph.json" --arg root "$root" --arg findings "$findings" --arg now "$(aa_now)" --arg id "$id" --argjson top "$top" '
  include "vapt"; include "plan";
  ($comps | map({key: .purl, value: .}) | from_entries) as $C
  | ($g[0].edges // []) as $E
  | def testfiles($files): [ $E[] | select(.relation == "imports") | select((.to | split("::")[0]) as $t | $files | index($t) != null)
                              | .from | split("::")[0] | select(test("(^|/)(tests?|spec|__tests__)/|[._-](test|spec)\\.")) ] | unique;
  [ $t[0][] | select($id == "" or .id == $id or (.aliases | index($id) != null)) ] as $sel
  | (if $top > 0 then $sel[0:$top] else $sel end) as $items
  | {format: "aastack.vapt.plan/v1", generatedAt: $now, root: $root, findings: $findings,
     items: [ $items | to_entries[] | .key as $i | .value as $f | $C[$f.purl] as $c
       | ([$items[0:$i][] | select(.purl == $f.purl)] | .[0].rank // null) as $shared
       | (($adv[0][$f.key]) // {source: "none", intervals: [], fix_refs: []}) as $a
       | ($f.reach) as $rs
       | {rank: $f.rank, score: $f.score, id: $f.id, aliases: $f.aliases, key: $f.key, purl: $f.purl, name: $f.name, version: $f.version,
          ecosystem: $f.ecosystem, severity: $f.severity, cvss: ($f.cvss.score // null), epss: ($f.epss.epss // null), kev: ($f.kev != null),
          direct: $f.direct, title: $f.title, url: $f.url, paths: $f.paths,
          advisory: {source: $a.source, osv_id: ($a.osv_id // null), intervals: ($a.intervals // []), fixed: ($a.fixed // []), fix_refs: ($a.fix_refs // []), symbols: ($a.symbols // [])},
          target: $c.target, target_version: $c.target, same_line: $c.same_line, major_upgrade: $c.major_upgrade, latest: $c.latest,
          also_fixes: ([$c.ids[] | select(. != $f.id)]), shared_with: $shared,
          manager: $c.manager, edits: $c.edits, parents: $c.parents, bumps: $c.bumps, fix: $c.fix, notes: $c.notes,
          reach: ($f.reach_detail // {status: $rs, sites: [], via: []}),
          tests: $c.tests} ] }
  | .items |= map(. as $it
      | ($it.notes.flagged // []) as $fl
      | . + {breaking_hits: [ ($it.reach.members // [])[] as $m | select(any($fl[]; test("\\b" + $m + "\\b"))) | $m ] | unique,
             test_files: testfiles($it.reach.files // [])})' > "$tmp/plan0.json"

# Attach reach details (sites, via) and VEX hints.
[[ -f "$od/reach.json" ]] && cp "$od/reach.json" "$tmp/reach.json" || echo '[]' > "$tmp/reach.json"
pj --slurpfile r "$tmp/reach.json" '
  include "vapt"; include "plan";
  ($r[0] | map({key: .base, value: .}) | from_entries) as $R
  | .items |= map(($R[.purl | purl_base] // {status: .reach.status, sites: [], via: [], files: [], members: []}) as $rd
      | . + {reach: $rd}
      | . + {test_files: (.test_files + [])}
      | . + {vex_hint: (if $rd.status == "not_found" and all(($rd.via // [])[]; .status == "not_found" or .status == "declared")
                        then "No first-party import of \(.name)" + (if (($rd.via // []) | length) > 0 then " or of the packages that pull it in" else "" end) + ". A person may record `not_affected` after checking dynamic loading and build tooling:\n\n```bash\naastack vapt vex --id \(.id) --purl \(.purl) --state not_affected --justification code_not_reachable --detail \"<what you checked>\"\n```"
                        else null end)})' "$tmp/plan0.json" > "$tmp/plan1.json"
# Test files need the reach file list, recompute now that reach is attached.
pj --slurpfile g "$tmp/graph.json" '
  ($g[0].edges // []) as $E
  | .items |= map((.reach.files // []) as $files
      | . + {test_files: [ $E[] | select(.relation == "imports") | select((.to | split("::")[0]) as $t | $files | index($t) != null)
                           | .from | split("::")[0] | select(test("(^|/)(tests?|spec|__tests__)/|[._-](test|spec)\\.")) ] | unique,
             breaking_hits: [ (.reach.members // [])[] as $m | select(any((.notes.flagged // [])[]; test("\\b" + $m + "\\b"))) | $m ] | unique})' "$tmp/plan1.json" > "$od/plan.json"
pj -r 'include "vapt"; include "plan"; md' "$od/plan.json" > "$od/plan.md"
aa_ok "plan: $od/plan.md ($(jq '.items | length' "$od/plan.json") findings)"
printf '%s\n' "$od/plan.md"
