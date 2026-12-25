# vapt.jq — shared jq functions for the aa-vapt scripts.
# Load with: jq -L "<skill>/lib" 'include "vapt"; ...'
#
# Sections: percent-encoding, package URLs (ECMA-427), versions, npm-style ranges,
# OSV intervals, severity, CycloneDX -> findings.

# ------------------------------------------------------------------ percent-encoding
def _hexval: ascii_downcase | explode | reduce .[] as $c (0; . * 16 + (if $c >= 97 then $c - 87 else $c - 48 end));
# [bytes] -> string (UTF-8 decode; invalid bytes become U+FFFD).
def _utf8:
  . as $b
  | [ foreach range(0; length) as $i ({cp: 0, need: 0, out: null};
        $b[$i] as $x
        | if .need == 0 then
            if $x < 128 then {cp: 0, need: 0, out: $x}
            elif $x >= 240 then {cp: ($x - 240), need: 3, out: null}
            elif $x >= 224 then {cp: ($x - 224), need: 2, out: null}
            elif $x >= 192 then {cp: ($x - 192), need: 1, out: null}
            else {cp: 0, need: 0, out: 65533} end
          else {cp: (.cp * 64 + ($x - 128)), need: (.need - 1), out: null}
               | if .need == 0 then .out = .cp else . end
          end;
        .out // empty) ]
  | implode;
def pct_decode:
  if type != "string" or (test("%") | not) then .
  else [ scan("%[0-9A-Fa-f]{2}|[^%]+|%") ]
       | reduce .[] as $t ({s: "", b: []};
           if ($t | test("^%[0-9A-Fa-f]{2}$")) then .b += [($t[1:] | _hexval)]
           else .s += ((.b | _utf8) + $t) | .b = [] end)
       | .s + (.b | _utf8)
  end;
# purl-spec: encode everything but unreserved characters; ':' is never encoded.
def pct_encode: tostring | @uri | gsub("%3A"; ":");

# ------------------------------------------------------------------ package URLs (ECMA-427)
def _rsplit1($sep): (rindex($sep)) as $i | if $i == null then [., null] else [.[0:$i], .[($i + ($sep | length)):]] end;
def _lsplit1($sep): (index($sep)) as $i | if $i == null then [., null] else [.[0:$i], .[($i + ($sep | length)):]] end;
def _purl_norm:
  if .type == "pypi" then .name |= (ascii_downcase | gsub("_"; "-"))
  elif .type == "github" or .type == "bitbucket" or .type == "composer" then
    .name |= ascii_downcase | .namespace |= (if . == null then null else ascii_downcase end)
  elif .type == "hex" then .name |= ascii_downcase | .namespace |= (if . == null then null else ascii_downcase end)
  else . end;

# "pkg:type/namespace/name@version?qualifiers#subpath" -> {type, namespace, name, version, qualifiers, subpath}
def purl_parse:
  if type != "string" then error("purl must be a string") else . end
  | . as $s
  | _rsplit1("#") as [$r1, $sub]
  | ($r1 | _rsplit1("?")) as [$r2, $q]
  | ($r2 | _lsplit1(":")) as [$scheme, $r3]
  | if ($scheme | ascii_downcase) != "pkg" or $r3 == null then error("not a purl (scheme must be pkg:): \($s)") else . end
  | ($r3 | sub("^/+"; "") | sub("/+$"; "") | _lsplit1("/")) as [$type0, $r4]
  | if ($r4 // "") == "" then error("purl has no name: \($s)") else . end
  | ($r4 | rindex("@")) as $at | ($r4 | rindex("/")) as $sl
  | (if $at != null and ($sl == null or $at > $sl) then [$r4[0:$at], $r4[($at + 1):]] else [$r4, null] end) as [$r5, $ver]
  | ($r5 | _rsplit1("/")) as [$ns0, $name0]
  | (if $name0 == null then [null, $ns0] else [$ns0, $name0] end) as [$ns1, $nm1]
  | {type: ($type0 | ascii_downcase),
     namespace: (if $ns1 == null then null
                 else ($ns1 | split("/") | map(select(. != "") | pct_decode) | join("/") | if . == "" then null else . end) end),
     name: ($nm1 | sub("/+$"; "") | pct_decode),
     version: (if $ver == null or $ver == "" then null else ($ver | pct_decode) end),
     qualifiers: (if $q == null or $q == "" then null
                  else ($q | split("&") | map(select(. != "") | _lsplit1("=") | {key: (.[0] | ascii_downcase), value: ((.[1] // "") | pct_decode)})
                        | map(select(.value != "")) | from_entries | if length == 0 then null else . end) end),
     subpath: (if $sub == null then null
               else ($sub | split("/") | map(select(. != "" and . != "." and . != "..") | pct_decode) | join("/") | if . == "" then null else . end) end)}
  | if .name == "" then error("purl has an empty name: \($s)") else . end
  | _purl_norm;

def purl_build:
  _purl_norm
  | "pkg:" + (.type | ascii_downcase) + "/"
  + (if (.namespace // "") != "" then (.namespace | split("/") | map(select(. != "") | pct_encode) | join("/")) + "/" else "" end)
  + (.name | pct_encode)
  + (if (.version // "") != "" then "@" + (.version | pct_encode) else "" end)
  + (if ((.qualifiers // {}) | length) > 0
     then "?" + (.qualifiers | to_entries | map(select(.value != null and .value != "")) | sort_by(.key | ascii_downcase)
                 | map((.key | ascii_downcase) + "=" + (.value | pct_encode | gsub("%2F"; "/"))) | join("&"))
     else "" end)
  + (if (.subpath // "") != "" then "#" + (.subpath | split("/") | map(select(. != "" and . != "." and . != "..") | pct_encode) | join("/")) else "" end);

# Purl without version, qualifiers and subpath (the package identity).
def purl_base: purl_parse | {type, namespace, name} | purl_build;
# Name as the ecosystem writes it: @scope/name, group:artifact, vendor/name, module/path.
def purl_display:
  if .type == "maven" then ((.namespace // "") + (if .namespace then ":" else "" end) + .name)
  elif (.namespace // "") != "" then .namespace + "/" + .name
  else .name end;
# purl type -> OSV ecosystem name.
def osv_ecosystem:
  {npm: "npm", pypi: "PyPI", golang: "Go", cargo: "crates.io", maven: "Maven", nuget: "NuGet", gem: "RubyGems",
   composer: "Packagist", hex: "Hex", pub: "Pub", swift: "SwiftURL", hackage: "Hackage", cocoapods: "CocoaPods",
   conan: "ConanCenter", githubactions: "GitHub Actions", bitnami: "Bitnami", cran: "CRAN"}[.] // null;
# OSV package name for a parsed purl.
def osv_name:
  if .type == "maven" then (.namespace + ":" + .name)
  elif .type == "golang" or .type == "npm" or .type == "composer" or .type == "swift" then
    (if (.namespace // "") != "" then .namespace + "/" + .name else .name end)
  else .name end;

# ------------------------------------------------------------------ versions
# Sort key that works across ecosystems well enough to order releases:
# numeric release part (trailing zeros ignored), then qualifiers: pre-releases sort before
# the release, post-releases after it. Build metadata (+...) is ignored.
def _qtok:
  if test("^[0-9]+$") then [3, tonumber]
  elif IN("dev", "snapshot") then [0, 0]
  elif IN("a", "alpha") then [0, 1]
  elif IN("b", "beta") then [0, 2]
  elif IN("m", "milestone") then [0, 3]
  elif IN("c", "rc", "cr", "pre", "preview") then [0, 4]
  elif IN("final", "ga", "release") then [1, 0]
  elif IN("post", "rev", "r", "p", "patch", "sp", "pl") then [2, 0]
  else [0, 5, .] end;
def _trim0: if length > 0 and .[-1] == 0 then .[:-1] | _trim0 else . end;
def vkey:
  if type != "string" then [[], [[1, 0]]] else
  sub("^[vV](?=[0-9])"; "") | sub("\\+.*$"; "") | ascii_downcase
  | (capture("^(?<rel>[0-9]+(\\.[0-9]+)*)(?<rest>.*)$") // {rel: "", rest: .}) as $p
  | [ ($p.rel | if . == "" then [] else split(".") | map(tonumber) end | _trim0),
      ([$p.rest | scan("[0-9]+|[a-z]+") | _qtok] + [[1, 0]]) ]
  end;
def vcmp($a; $b): ($a | vkey) as $x | ($b | vkey) as $y | if $x < $y then -1 elif $x > $y then 1 else 0 end;
def vsort: sort_by(vkey);
def vmax: if length == 0 then null else max_by(vkey) end;
def vmin: if length == 0 then null else min_by(vkey) end;
def vmajor: sub("^[vV]"; "") | (capture("^(?<m>[0-9]+)") // {m: "0"}).m | tonumber;

# ------------------------------------------------------------------ npm / semver ranges (subset)
# Supports: "", *, x, exact, =, >, >=, <, <=, ^, ~, x-ranges (1.x, 1.2.*), hyphen ranges, ||, and
# whitespace-separated intersections. Returns null when the range is not a semver range
# (git urls, tags, file:, workspace:, npm: aliases).
def _num: if . == null or . == "" or test("^[xX*]$") then null else tonumber end;
def _partial:
  sub("^[=vV\\s]+"; "")
  | (capture("^(?<M>[0-9]+|[xX*])(\\.(?<m>[0-9]+|[xX*]))?(\\.(?<p>[0-9]+|[xX*]))?(?<pre>[-+][0-9A-Za-z.+-]*)?$")
     // {M: "x", m: null, p: null, pre: ""})
  | {M: (.M | _num), m: (.m | _num), p: (.p | _num), pre: (.pre // "")};
def _v3($M; $m; $p): "\($M).\($m).\($p)";
def _nextM($v): _v3($v.M + 1; 0; 0);
def _nextm($v): _v3($v.M; ($v.m // 0) + 1; 0);
def _conds:
  . as $t
  | if $t == "" or ($t | test("^[*xX]$")) then []
    elif ($t | startswith("^")) then ($t[1:] | _partial) as $v
      | if $v.M == null then []
        else [[">=", _v3($v.M; $v.m // 0; $v.p // 0) + (if ($v.pre | startswith("-")) then $v.pre else "" end)],
              ["<", (if $v.M > 0 or $v.m == null then _nextM($v)
                     elif $v.m > 0 or $v.p == null then _v3(0; $v.m + 1; 0)
                     else _v3(0; 0; $v.p + 1) end)]] end
    elif ($t | startswith("~")) then ($t | sub("^~>?"; "") | _partial) as $v
      | if $v.M == null then []
        else [[">=", _v3($v.M; $v.m // 0; $v.p // 0) + (if ($v.pre | startswith("-")) then $v.pre else "" end)],
              ["<", (if $v.m == null then _nextM($v) else _nextm($v) end)]] end
    elif ($t | test("^(>=|<=|>|<|=)")) then
      ($t | capture("^(?<op>>=|<=|>|<|=)(?<v>.*)$")) as $c | ($c.v | _partial) as $v
      | if $v.M == null then (if $c.op == "<" or $c.op == ">" then [["<", "0.0.0"]] else [] end)
        elif $v.m == null or $v.p == null then
          (if $c.op == ">=" then [[">=", _v3($v.M; $v.m // 0; 0)]]
           elif $c.op == ">" then [[">=", (if $v.m == null then _nextM($v) else _nextm($v) end)]]
           elif $c.op == "<" then [["<", _v3($v.M; $v.m // 0; 0)]]
           elif $c.op == "<=" then [["<", (if $v.m == null then _nextM($v) else _nextm($v) end)]]
           else [[">=", _v3($v.M; $v.m // 0; 0)], ["<", (if $v.m == null then _nextM($v) else _nextm($v) end)]] end)
        else [[$c.op, _v3($v.M; $v.m; $v.p) + $v.pre]] end
    else ($t | _partial) as $v
      | if $v.M == null then []
        elif $v.m == null then [[">=", _v3($v.M; 0; 0)], ["<", _nextM($v)]]
        elif $v.p == null then [[">=", _v3($v.M; $v.m; 0)], ["<", _nextm($v)]]
        else [["=", _v3($v.M; $v.m; $v.p) + $v.pre]] end
    end;
def _meets($v; $c): vcmp($v; $c[1]) as $x
  | if $c[0] == ">=" then $x >= 0 elif $c[0] == ">" then $x > 0 elif $c[0] == "<=" then $x <= 0
    elif $c[0] == "<" then $x < 0 else $x == 0 end;
# Input: range string. Output: true/false, or null when it is not a semver range.
def semver_satisfies($v):
  (. // "*" | tostring | gsub("^\\s+|\\s+$"; "")) as $r
  | if ($r | test("^(git|https?:|file:|link:|npm:|workspace:|github:|portal:|patch:)|/|^[A-Za-z][A-Za-z-]*$")) and ($r | test("^[xX*]$") | not) then null
    else any($r | split("||")[] | gsub("^\\s+|\\s+$"; "");
           (if test("\\s-\\s") then (split(" - ") | [">=" + (.[0] | gsub("\\s"; "")), "<=" + (.[1] | gsub("\\s"; ""))])
            else gsub("(?<op>(>=|<=|>|<|=|~>|~|\\^))\\s+"; "\(.op)") | split(" ") | map(select(. != "")) end)
           | map(_conds) | add // []
           | all(.[]; . as $c | _meets($v; $c)))
    end;

# ------------------------------------------------------------------ OSV intervals
# OSV record + parsed purl -> [{introduced, fixed, last_affected, limit, type}] for that package.
def osv_intervals($p):
  [ (.affected // [])[]
    | select((.package.purl // "" | if . == "" then false else (purl_base == ($p | {type, namespace, name} | purl_build)) end)
             or ((.package.ecosystem // "") == ($p.type | osv_ecosystem) and (.package.name // "") == ($p | osv_name)))
    | (.ranges // [])[] | select(.type != "GIT") as $rg
    | reduce ($rg.events // [])[] as $e ({cur: null, out: []};
        if $e.introduced != null then
          (if .cur != null then .out += [.cur] else . end) | .cur = {introduced: $e.introduced, type: $rg.type}
        elif $e.fixed != null then .out += [((.cur // {introduced: "0", type: $rg.type}) + {fixed: $e.fixed})] | .cur = null
        elif $e.last_affected != null then .out += [((.cur // {introduced: "0", type: $rg.type}) + {last_affected: $e.last_affected})] | .cur = null
        elif $e.limit != null then .out += [((.cur // {introduced: "0", type: $rg.type}) + {limit: $e.limit})] | .cur = null
        else . end)
    | .out + (if .cur != null then [.cur] else [] end)
    | .[] ];
# Explicit affected version lists for that package (OSV "versions").
def osv_versions($p):
  [ (.affected // [])[]
    | select((.package.purl // "" | if . == "" then false else (purl_base == ($p | {type, namespace, name} | purl_build)) end)
             or ((.package.ecosystem // "") == ($p.type | osv_ecosystem) and (.package.name // "") == ($p | osv_name)))
    | (.versions // [])[] ];
def in_interval($v):
  ((.introduced // "0") as $i | $i == "0" or vcmp($v; $i) >= 0)
  and (if .fixed then vcmp($v; .fixed) < 0
       elif .last_affected then vcmp($v; .last_affected) <= 0
       elif .limit then vcmp($v; .limit) < 0
       else true end);
# Intervals from a plain list of fixed versions (Trivy "Upgrade x to version a, b"):
# each fixed version closes the release line it belongs to; the lowest one starts at 0.
def fixed_list_intervals:
  (map(select(. != null and . != "")) | vsort) as $f
  | [ range(0; $f | length) as $i
      | $f[$i] as $x
      | ($x | sub("^[vV]"; "") | split(".")) as $s
      | ([ $f[] | select(. != $x) | sub("^[vV]"; "") | split(".")[0] ] | index($s[0])) as $sameMajor
      | {introduced: (if $i == 0 then "0" elif $sameMajor != null then ($s[0] + "." + ($s[1] // "0") + ".0") else ($s[0] + ".0.0") end),
         fixed: $x, type: "HEURISTIC"} ];
# Is version $v affected by any of the intervals (input: array)?
def affected_by($v): any(.[]; in_interval($v));

# ------------------------------------------------------------------ severity
def sev_rank: (. // "unknown" | ascii_downcase) as $s
  | {"critical": 4, "high": 3, "medium": 2, "moderate": 2, "low": 1, "negligible": 0, "none": 0, "info": 0}[$s] // 0;
def sev_norm: (. // "unknown" | ascii_downcase) | if . == "moderate" then "medium" elif IN("critical","high","medium","low","none","info") then . else "unknown" end;
def _mrank: (. // "" | ascii_downcase) as $m
  | if ($m | test("cvssv4")) then 4 elif ($m | test("cvssv31")) then 3 elif ($m | test("cvssv3")) then 2 elif ($m | test("cvssv2")) then 1 else 0 end;

# ------------------------------------------------------------------ CycloneDX -> findings
def cdx_ref: if type == "string" and startswith("urn:cdx:") then (sub("^[^#]*#"; "") | pct_decode) else . end;
def _bfs_up($parents; $start):
  {next: {($start): null}, frontier: [$start]}
  | until(.frontier | length == 0;
      . as $st
      | (reduce ($st.frontier[] as $c | ($parents[$c] // [])[] | {p: ., c: $c}) as $e ({next: $st.next, nf: []};
           if (.next | has($e.p)) then . else .next[$e.p] = $e.c | .nf += [$e.p] end)) as $r
      | {next: $r.next, frontier: $r.nf})
  | .next;
def _chain($next; $d): [$d | recurse($next[.] // empty)];
def _first_sentence: (. // "") | gsub("\\s+"; " ") | (capture("^(?<s>.{12,}?[.!?])(\\s|$)").s // .) | if length > 140 then .[0:137] + "..." else . end;

# Input: a CycloneDX BOM (optionally with .vulnerabilities). Output: array of findings.
def cdx_findings:
  . as $bom
  | ([$bom.components[]? | recurse(.components[]?)] + [$bom.metadata.component // empty]) as $comps
  | (reduce $comps[] as $c ({}; .[(($c["bom-ref"] // $c.purl // $c.name // "?") | tostring)] = $c)) as $byRef
  | ($bom.metadata.component["bom-ref"] // null) as $rootRef
  | (reduce ($bom.dependencies // [])[] as $d ({}; .[$d.ref | cdx_ref] = (($d.dependsOn // []) | map(cdx_ref)))) as $children
  | (reduce ($bom.dependencies // [])[] as $d ({}; reduce (($d.dependsOn // [])[] | cdx_ref) as $c (.; .[$c] += [($d.ref | cdx_ref)]))) as $parents
  | ($comps | map(select(.type == "application" and (.["bom-ref"] != $rootRef))) | map(.["bom-ref"] // empty)) as $apps
  | ($apps | map({key: ., value: true}) | from_entries) as $isApp
  | (([$rootRef] + $apps) | map(select(. != null))) as $tops
  | ([$tops[] | ($children[.] // [])[]] | map(select($isApp[.] | not)) | unique) as $directList
  | ($directList | map({key: ., value: true}) | from_entries) as $isDirect
  | (($bom.dependencies // []) | length > 0) as $haveGraph
  | def _lbl($r): ($byRef[$r] // {}) as $c
      | (if ($c.purl // "") != "" then ($c.purl | purl_parse | purl_display) else (($c.group // "") + (if ($c.group // "") != "" then "/" else "" end) + ($c.name // $r)) end)
        + (if ($c.version // "") != "" then "@" + $c.version else "" end);
  [ ($bom.vulnerabilities // [])[] as $v
    | ($v.affects // [])[] | (.ref | cdx_ref) as $ref
    | ($byRef[$ref] // {purl: (if ($ref | startswith("pkg:")) then $ref else null end)}) as $c
    | ($c.purl // (if ($ref | startswith("pkg:")) then $ref else null end)) as $purl
    | select($purl != null)
    | ($purl | purl_parse) as $p
    | (_bfs_up($parents; $ref)) as $up
    | ($up | keys) as $anc
    | ($isDirect[$ref] // false) as $direct
    | ([$anc[] | select($isDirect[.] and . != $ref)]) as $intro
    | ([$v.advisories[]?.url] + [$v.source.url // empty]) as $urls
    | ([$v.id] + ([$urls[] | scan("GHSA(?:-[23456789cfghjmpqrvwx]{4}){3}|CVE-[0-9]{4}-[0-9]{4,}|GO-[0-9]{4}-[0-9]{4,}|RUSTSEC-[0-9]{4}-[0-9]{4}|PYSEC-[0-9]{4}-[0-9]+")])
       + [($v.references // [])[]?.id // empty] | map(select(. != null)) | unique | map(select(. != $v.id))) as $aliases
    | ($v.ratings // []) as $rt
    | ([$rt[] | select(.score != null)] | sort_by([(.method | _mrank), (if (.source.name // "") == ($v.source.name // "") then 1 else 0 end), .score]) | last) as $best
    | {
        key: ($v.id + "|" + $purl),
        id: $v.id,
        aliases: $aliases,
        purl: $purl,
        name: ($p | purl_display),
        version: ($c.version // $p.version),
        ecosystem: $p.type,
        severity: ((([$rt[] | select((.source.name // "") == ($v.source.name // "") and .severity != null)] | .[0].severity)
                    // ([$rt[] | select((.source.name // "") == "nvd" and .severity != null)] | .[0].severity)
                    // ($rt | map(.severity // empty) | max_by(sev_rank))) | sev_norm),
        cvss: (if $best then {score: $best.score, vector: ($best.vector // null), method: ($best.method // null), source: ($best.source.name // null)} else null end),
        fixed_versions: (($v.recommendation // "") | (capture("(?i)upgrade .+ to versions? (?<v>.+?)\\.?$").v // "")
                         | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(. != ""))),
        direct: (if $haveGraph then $direct else null end),
        introduced_by: ($intro | map(_lbl(.))),
        paths: ($intro | map(_chain($up; .) | map(_lbl(.))) | .[0:5]),
        locations: (([$anc[] | select($isApp[.]) | ($byRef[.].name // empty)]
                     + [($c.properties // [])[] | select(.name == "aquasecurity:trivy:FilePath") | .value]) | unique),
        title: (($v.description // $v.detail // $v.recommendation // "") | _first_sentence),
        description: ($v.description // null),
        url: (([$urls[] | select(test("github.com/advisories/GHSA-"))] + [$urls[] | select(test("nvd.nist.gov"))] + $urls) | .[0] // null),
        references: ($urls | unique),
        cwes: ($v.cwes // []),
        published: ($v.published // null),
        updated: ($v.updated // null),
        bom_ref: $ref
      } ]
  | unique_by(.key);
