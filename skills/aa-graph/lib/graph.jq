# Stage 2 of graph-build: facts (array, from facts.jq) -> aastack.graph/v1.
#
# Arguments (jq --argjson / --slurpfile):
#   $files      [{p, lang, loc}]                       every listed file
#   $manifests  [{dir, manifest, eco, name, deps:[{name, version, scope}]}]
#   $meta       {name, root, rev, branch, generatedAt, generator, version}
#   $opts       {std: bool}                             include standard-library modules
#
# Node ids follow Code Atlas: "." (repo), "<dir>", "<file>", "<file>::<Name>", "<file>::<Type>.<member>",
# plus "ext:<ecosystem>/<package>" for third-party modules and "std:<lang>/<module>" for standard ones.

# ---------------------------------------------------------------- path helpers
def dirname: if test("/") then sub("/[^/]*$"; "") else "." end;
def basename: sub("^.*/"; "");
def noext: sub("\\.[^./]+$"; "");
def joinp($a; $b): if $a == "." or $a == "" then $b elif $b == "" then $a else $a + "/" + $b end;
def normpath:
  split("/")
  | reduce .[] as $s ([];
      if $s == "" or $s == "." then .
      elif $s == ".." then (if length > 0 and .[-1] != ".." then .[:-1] else . + [".."] end)
      else . + [$s] end)
  | if length == 0 then "." else join("/") end;
def stripq: if type == "string" then gsub("^[\"'`<]+|[\"'`>]+$"; "") else . end;
def ancestors: [ (split("/") | range(1; length) as $i | .[0:$i] | join("/")) ];

def container_kinds: ["class","interface","struct","enum","trait","impl","module","namespace","object","record","protocol","function","method","contract","library","extension"];
def classlike_kinds: ["class","interface","struct","enum","trait","impl","object","record","protocol","contract","library","extension"];
def kind_rank:
  {class:1, struct:1, interface:1, trait:1, enum:1, record:1, object:1, protocol:1, contract:1, library:1,
   module:2, namespace:2, extension:3, type:3, function:4, method:4, constant:5, field:6, variable:6, impl:9}[.] // 7;

# ---------------------------------------------------------------- standard libraries (dropped unless $opts.std)
def node_std: ["assert","async_hooks","buffer","child_process","cluster","console","crypto","dgram","dns","events","fs","http","http2","https","inspector","module","net","os","path","perf_hooks","process","punycode","querystring","readline","repl","stream","string_decoder","timers","tls","tty","url","util","v8","vm","wasi","worker_threads","zlib","test"];
def py_std: ["__future__","abc","argparse","array","ast","asyncio","base64","bisect","builtins","calendar","cmath","codecs","collections","concurrent","configparser","contextlib","copy","csv","ctypes","dataclasses","datetime","decimal","difflib","dis","email","enum","errno","fnmatch","fractions","functools","gc","getpass","gettext","glob","graphlib","gzip","hashlib","heapq","hmac","html","http","importlib","inspect","io","ipaddress","itertools","json","keyword","locale","logging","lzma","math","mimetypes","multiprocessing","numbers","operator","os","pathlib","pickle","pkgutil","platform","pprint","queue","random","re","secrets","select","selectors","shlex","shutil","signal","socket","sqlite3","ssl","stat","statistics","string","struct","subprocess","sys","sysconfig","tarfile","tempfile","textwrap","threading","time","timeit","tomllib","traceback","types","typing","unicodedata","unittest","urllib","uuid","venv","warnings","weakref","xml","zipfile","zlib","zoneinfo"];
def rb_std: ["json","set","time","date","fileutils","securerandom","net/http","uri","open3","yaml","erb","logger","optparse","digest","base64","csv","socket","tempfile","pathname","benchmark","singleton","forwardable","ostruct","rbconfig","English","stringio","timeout","shellwords","pp","bigdecimal","open-uri","zlib","etc","io/console","monitor","observer"];
def lua_std: ["string","table","math","io","os","coroutine","debug","utf8","package"];
def swift_std: ["Foundation","UIKit","SwiftUI","Combine","XCTest","os","Darwin","Dispatch","AppKit","CoreData","CoreGraphics","Swift","Glibc","Observation","Testing"];

# ---------------------------------------------------------------- ecosystem of a language (PURL types)
def eco_of: {
  TypeScript:"npm", Tsx:"npm", JavaScript:"npm", Html:"npm", Css:"npm", Solidity:"npm",
  Python:"pypi", Go:"golang", Rust:"cargo", Java:"maven", Kotlin:"maven", Scala:"maven",
  CSharp:"nuget", Ruby:"gem", Php:"composer", Swift:"swift", Dart:"pub", Elixir:"hex",
  Haskell:"hackage", Lua:"luarocks", C:"generic", Cpp:"generic", Bash:"generic"}[.] // "generic";

# ---------------------------------------------------------------- inputs
# --slurpfile wraps a file's value in an array; accept both forms.
def unwrap: if type == "array" and length == 1 and (.[0] | type) == "array" then .[0] else . end;
($files | unwrap) as $files
| ($manifests | unwrap) as $manifests
| ($files | map({key: .p, value: true}) | from_entries) as $fileset
| ($files | map({key: .p, value: .}) | from_entries) as $fileinfo
| ($files | map(.p | ancestors[]) | unique) as $dirs
| ($dirs | map({key: ., value: true}) | from_entries) as $dirset
| ($manifests | map({key: .dir, value: .}) | from_entries) as $mbydir
| (.) as $facts

# Suffix index: "a/b/c" (path without extension, every suffix) -> [files]; same for directories.
| (reduce $files[] as $f ({};
     ($f.p | noext | split("/")) as $seg
     | reduce range(0; $seg | length) as $i (.; .[$seg[$i:] | join("/")] += [$f.p]))) as $sfx
| (reduce $dirs[] as $d ({};
     ($d | split("/")) as $seg
     | reduce range(0; $seg | length) as $i (.; .[$seg[$i:] | join("/")] += [$d]))) as $dsfx
# Full-name suffix index (with extension) for C/C++ includes.
| (reduce $files[] as $f ({};
     ($f.p | split("/")) as $seg
     | reduce range(0; $seg | length) as $i (.; .[$seg[$i:] | join("/")] += [$f.p]))) as $fsfx

# Choose the candidate sharing the longest directory prefix with $from.
| def closest($from; $cands):
    if ($cands | length) == 0 then null
    elif ($cands | length) == 1 then $cands[0]
    else ($from | split("/")) as $a
      | $cands | max_by(. as $c | ($c | split("/")) as $b
          | [range(0; ([$a, $b] | map(length) | min)) | select($a[.] == $b[.])] | length)
    end;

# Nearest manifest of an ecosystem at or above a file.
def manifest_for($f; $eco):
    ([$f | dirname] + (($f | dirname) | ancestors | reverse) + ["."]) as $chain
    | first($chain[] | $mbydir[.] // empty | select(.eco == $eco)) // null;

# ---------------------------------------------------------------- definitions, nested per file
($facts | map(select(.t == "def" and (.n // "") != ""))
   | group_by([.f, .l, .c, .n]) | map(sort_by(.k | kind_rank) | .[0])) as $rawdefs
| ($facts | map(select(.t == "doc")) | group_by(.f) | map({key: .[0].f, value: .}) | from_entries) as $docsByFile
| ($facts | map(select(.t == "export")) | map({key: (.f + "|" + .n), value: true}) | from_entries) as $exportset
| ($facts | map(select(.t == "ns")) | group_by(.f) | map({key: .[0].f, value: (map(.n) | unique)}) | from_entries) as $nsByFile

| def has_doc($ds; $starts):
    # A doc comment documents the first symbol that starts after it (attributes/decorators may sit between).
    . as $d
    | any($ds[];
        ((.style // "doc") == "doc" and .e < $d.l and .e >= ($d.l - 3)
           and (. as $c | first($starts[] | select(. > $c.e)) // -1) == $d.l)
        or (.style == "line" and .e == ($d.l - 1))
        or (.style == "docstring" and .l > $d.l and .l <= ($d.l + 3) and .l <= $d.e));

def is_exported:
    (.sig // "") as $s
    | if (.lang | IN("TypeScript","Tsx","JavaScript")) then
        (if .parentQ == null then ($exportset[.f + "|" + .n] // false) or ($s | test("^export\\b"))
         else ($s | test("^(private|protected)\\b|^#") | not) end)
      elif .lang == "Python" then ((.n | startswith("_") | not) or (.n | test("^__.+__$")))
      elif .lang == "Go" then (.n | test("^[A-Z]"))
      elif .lang == "Rust" then (($s | test("^pub\\b")) or ((.parentKind // "") == "trait"))
      elif .lang == "CSharp" then (($s | test("\\bpublic\\b")) or ((.parentKind // "") == "interface"))
      elif (.lang | IN("Java","CSharp","Kotlin","Scala","Swift","Php","Dart","Cpp","Solidity")) then
        ($s | test("\\b(private|protected|internal|fileprivate)\\b") | not)
      elif .lang == "Elixir" then ($s | test("^defp\\b") | not)
      elif .lang == "C" then ($s | test("^static\\b") | not)
      else true end;

($rawdefs | group_by(.f)
   | map(sort_by([.l, -.e, (.k | kind_rank)])
     | reduce .[] as $d ({stack: [], out: []};
         .stack |= map(select(.l <= $d.l and .e >= $d.e and (.l != $d.l or .c != $d.c)))
         | (.stack[-1] // null) as $p
         | (if $p == null and ($d.rv // null) != null and ($d.k | IN("function","method")) then
              {parentQ: $d.rv, parentKind: "classlike", q: ($d.rv + "." + $d.n), k: "method", recvParent: true}
            elif $p == null then {parentQ: null, parentKind: null, q: $d.n, k: $d.k}
            else {parentQ: $p.q, parentKind: $p.k, q: ($p.q + "." + $d.n),
                  k: (if $d.k == "function" and ($p.k | IN(classlike_kinds[])) then "method"
                      elif ($d.k | IN("variable","constant")) and ($p.k | IN("function","method")) then "local"
                      else $d.k end)}
            end) as $x
         | ($d + $x) as $dd
         | .out += [$dd]
         | if ($dd.k | IN(container_kinds[])) then .stack += [$dd] else . end)
     | .out[])
   | map(select(.k != "local"))
  ) as $defs0
| ($defs0 | map(. + {id: (.f + "::" + .q)}) | group_by(.id) | map(sort_by(.k | kind_rank) | .[0] + {overloads: length})) as $defs1

# Parent ids: enclosing def, else the receiver type (Go methods, Rust impl in another file), else the file.
| ($defs1 | map(select(.k | IN(classlike_kinds[]) or . == "type")) | group_by(.n) | map({key: .[0].n, value: map(.id)}) | from_entries) as $classByName
| ($defs1 | map(
    . as $d
    | (if $d.parentQ == null then $d.f
       elif ($d.recvParent // false) then
         ( ($classByName[$d.parentQ] // []) as $c
           | ([$c[] | select(startswith($d.f + "::"))] + [$c[] | select((split("::")[0] | dirname) == ($d.f | dirname))] + $c) as $order
           | ($order[0] // ($d.f + "::" + $d.parentQ)) )
       else $d.f + "::" + $d.parentQ end) as $parent
    | . + {parent: $parent})) as $defs2

# Receiver types with no definition in the repo become implicit containers (kind: type).
| ($defs2 | map(select(.parent | contains("::"))) | map(.parent) | unique) as $neededParents
| ($defs2 | map({key: .id, value: true}) | from_entries) as $defset
| ($neededParents | map(select($defset[.] | not)) | map({
      id: ., kind: "type", name: (split("::")[1] | split(".")[-1]), parent: (split("::")[0]), path: (split("::")[0]),
      language: ($fileinfo[split("::")[0]].lang // null), implicit: true})) as $implicitNodes

| ($defs2 | group_by(.f) | map({key: .[0].f, value: (map(.l) | unique)}) | from_entries) as $defStarts
| ($defs2 | map(
    . as $d
    | {id, kind: .k, name: .n, parent, path: .f, line: .l, endLine: .e, language: .lang,
       signature: (.sig // null),
       exported: (. | is_exported),
       doc: (has_doc($docsByFile[$d.f] // []; $defStarts[$d.f] // [])),
       lines: (.e - .l + 1)}
    + (if .overloads > 1 then {overloads: .overloads} else {} end))) as $symNodes

# ---------------------------------------------------------------- lookups for resolution
| ($symNodes | map({key: .id, value: .}) | from_entries) as $byId
| ($symNodes | group_by(.name) | map({key: .[0].name, value: map(.id)}) | from_entries) as $byName
| ($symNodes | map(select(.parent | contains("::") | not)) | group_by(.path) | map({key: .[0].path, value: (map({key: .name, value: .id}) | from_entries)}) | from_entries) as $topByFile
| ($symNodes | group_by(.parent) | map({key: .[0].parent, value: (map({key: .name, value: .id}) | from_entries)}) | from_entries) as $membersOf
| ($symNodes | map(select(.parent | contains("::") | not)) | group_by(.path | dirname) | map({key: (.[0].path | dirname), value: (group_by(.name) | map({key: .[0].name, value: map(.id)}) | from_entries)}) | from_entries) as $topByDir

# Innermost symbol of a file containing a line.
# Sorted by start (line, column) descending, so the first span containing a position is the innermost.
| ($defs2 | map({id, kind: .k, path: .f, line: .l, endLine: .e, col: (.c // 0)})
   | group_by(.path) | map({key: .[0].path, value: sort_by([-.line, -.col])}) | from_entries) as $spans
| def contains_pos($l; $c): .line <= $l and .endLine >= $l and (.line < $l or .col <= $c);
def enclosing($f; $l; $c):
    first(($spans[$f] // [])[] | select(contains_pos($l; $c)) | .id) // $f;
def enclosing($f; $l): enclosing($f; $l; 1000000);
def enclosing_class($f; $l; $c):
    first(($spans[$f] // [])[] | select(contains_pos($l; $c) and (.kind | IN(classlike_kinds[]))) | .id) // null;
def enclosing_class($f; $l): enclosing_class($f; $l; 1000000);

# ---------------------------------------------------------------- import resolution
def ext_id($eco; $pkg): "ext:" + $eco + "/" + $pkg;
def std_id($lang; $mod): "std:" + ($lang | ascii_downcase) + "/" + $mod;
def js_pkg: if startswith("@") then (split("/")[0:2] | join("/")) else split("/")[0] end;
def file_or_null($p): if $fileset[$p] then $p else null end;

def resolve_import($imp):
    ($imp.src | stripq) as $src
    | $imp.f as $f
    | ($f | dirname) as $dir
    | $imp.lang as $lang
    | if ($src // "") == "" then {unresolved: true}
      elif ($lang | IN("TypeScript","Tsx","JavaScript","Solidity","Html","Css")) then
        if ($src | test("^(\\.|/)")) then
          (if ($src | startswith("/")) then ($src | ltrimstr("/")) else joinp($dir; $src) | normpath end) as $p
          | ($p | sub("\\.(js|jsx|mjs|cjs)$"; "")) as $q
          | (first(([$p, $p+".ts", $p+".tsx", $p+".d.ts", $p+".js", $p+".jsx", $p+".mjs", $p+".cjs",
                     $q+".ts", $q+".tsx", $p+"/index.ts", $p+"/index.tsx", $p+"/index.js", $p+"/index.jsx"])[] | select($fileset[.])) // null) as $hit
          | if $hit then {to: $hit} else {unresolved: true} end
        elif ($src | test("^https?://")) then {ext: ext_id("url"; ($src | sub("^https?://"; "") | split("/")[0]))}
        elif ($src | startswith("node:")) or (($src | split("/")[0]) | IN(node_std[])) then {std: std_id("node"; ($src | ltrimstr("node:") | split("/")[0]))}
        else {ext: ext_id("npm"; ($src | js_pkg))} end
      elif $lang == "Python" then
        (if ($src | startswith(".")) then
           ($src | capture("^(?<dots>\\.+)(?<rest>.*)$")) as $m
           | (reduce range(1; $m.dots | length) as $i ($dir; dirname)) as $base
           | ($m.rest | gsub("\\."; "/")) as $rest
           | (if $rest == "" then $base else joinp($base; $rest) end) as $p
           | (first(([$p + ".py", $p + "/__init__.py"]
                     + (if ($imp.n // null) then [joinp($p; $imp.n) + ".py", joinp($p; $imp.n) + "/__init__.py"] else [] end))[]
                    | select($fileset[.])) // null)
         else
           ($src | gsub("\\."; "/")) as $p
           | (($sfx[$p] // []) + ($sfx[$p + "/__init__"] // []) | map(select(endswith(".py")))) as $c
           | (if ($imp.n // null) then (($sfx[$p + "/" + $imp.n] // []) + ($sfx[$p + "/" + $imp.n + "/__init__"] // []) | map(select(endswith(".py")))) else [] end) as $sub
           | closest($f; (if ($sub | length) > 0 and ($c | length) == 0 then $sub else $c end))
         end) as $hit
        | if $hit then {to: $hit, sub: (if ($imp.n // null) and ($hit | noext | endswith("/" + $imp.n) or endswith($imp.n + "/__init__")) then true else false end)}
          elif ($src | startswith(".")) then {unresolved: true}
          elif (($src | split(".")[0]) | IN(py_std[])) then {std: std_id("python"; ($src | split(".")[0]))}
          else {ext: ext_id("pypi"; ($src | split(".")[0] | ascii_downcase | gsub("_"; "-")))} end
      elif $lang == "Go" then
        (manifest_for($f; "golang")) as $m
        | if $m and ($m.name // "") != "" and ($src == $m.name or ($src | startswith($m.name + "/"))) then
            (joinp($m.dir; ($src | ltrimstr($m.name) | ltrimstr("/"))) | normpath) as $d
            | if $dirset[$d] or $d == "." then {to: $d, pkg: ($src | split("/")[-1])} else {unresolved: true} end
          elif ($src | split("/")[0] | test("\\.")) then
            {ext: ext_id("golang"; ($src | split("/") | if (.[0] | IN("github.com","gitlab.com","bitbucket.org","golang.org","gopkg.in")) then .[0:3] else .[0:3] end | join("/"))), pkg: ($src | split("/")[-1])}
          else {std: std_id("go"; $src), pkg: ($src | split("/")[-1])} end
      elif ($lang | IN("Java","Kotlin","Scala")) then
        ($src | sub("^static\\s+"; "") | sub("\\.\\*$"; "") | sub("\\._$"; "") | sub("\\.\\{.*$"; "")) as $s
        | ($s | gsub("\\."; "/")) as $p
        | (($sfx[$p] // []) | map(select(test("\\.(java|kt|kts|scala)$")))) as $c
        | (($sfx[$p | sub("/[^/]*$"; "")] // []) | map(select(test("\\.(java|kt|kts|scala)$")))) as $c2
        | if ($c | length) > 0 then {to: closest($f; $c)}
          elif ($src | test("\\.\\*$|\\._$")) and (($dsfx[$p] // []) | length) > 0 then {to: closest($f; $dsfx[$p])}
          elif ($c2 | length) > 0 then {to: closest($f; $c2)}
          elif ($s | test("^(java|javax|jdk|sun|kotlin|scala)\\.")) then {std: std_id("jvm"; ($s | split(".")[0:2] | join(".")))}
          else {ext: ext_id("jvm"; ($s | split(".") | .[0:(if length > 2 then 3 else length end)] | join(".")))} end
      elif $lang == "CSharp" then
        ($src | sub("^(static|global)\\s+"; "") | sub("^.*=\\s*"; "")) as $s
        | ([$nsByFile | to_entries[] | select(.value | index($s)) | .key]) as $nsfiles
        # `using static N.T;` / `using A = N.T;` name a type: the file of namespace N that declares T.
        | ([$nsByFile | to_entries[] | select(.value | index($s | sub("\\.[^.]+$"; ""))) | .key
            | select(($topByFile[.] // {})[$s | split(".")[-1]])]) as $typefiles
        # The longest PackageReference that prefixes the namespace (Newtonsoft.Json, Serilog.Sinks.Console).
        | ([(manifest_for($f; "nuget") // {}).deps // [] | .[].name | select(. as $d | $s == $d or ($s | startswith($d + ".")))] | max_by(length)) as $dep
        | if ($nsfiles | length) > 0 then {to: ($nsfiles | map(dirname) | group_by(.) | max_by(length) | .[0]), sub: true}
          elif ($typefiles | length) > 0 then {to: closest($f; $typefiles)}
          elif $dep then {ext: ext_id("nuget"; $dep)}
          elif ($s | test("^(System|Microsoft)\\b")) then {std: std_id("dotnet"; ($s | split(".")[0:2] | join(".")))}
          else {ext: ext_id("nuget"; ($s | split(".")[0]))} end
      elif $lang == "Rust" then
        # Named imports carry the path in src and the item in n (`use a::b::{C, D}`).
        ((if ($imp.form // "") == "named" and ($imp.n // null) != null and $imp.n != $src then $src + "::" + $imp.n else $src end)
         | sub("\\s*as\\s+\\w+$"; "") | sub("::\\{.*$"; "") | sub("::\\*$"; "")) as $s
        | ($s | split("::")) as $seg
        | (manifest_for($f; "cargo")) as $m
        | (if $m then joinp($m.dir; "src") else ($f | sub("/src/.*$"; "/src")) end) as $srcroot
        | if ($imp.form // "") == "mod" then
            # `mod x;` -> x.rs or x/mod.rs beside main.rs, lib.rs or mod.rs, else under the file's own directory
            (if ($f | basename | IN("main.rs","lib.rs","mod.rs")) then $dir else ($f | noext) end) as $base
            | (first((joinp($base; $s) + ".rs", joinp($base; $s) + "/mod.rs") | select($fileset[.])) // null) as $hit
            | if $hit then {to: $hit, sub: true} else {unresolved: true} end
          elif ($seg[0] | IN("crate","self","super")) or ($m != null and (($m.name // "") | gsub("-"; "_")) == $seg[0]) then
            ($f | ltrimstr($srcroot + "/") | noext | sub("/mod$"; "") | sub("^(main|lib)$"; "") | split("/") | map(select(. != ""))) as $here
            | (if $seg[0] == "self" then $here elif $seg[0] == "super" then $here[:-1] else [] end) as $base
            | ($base + $seg[1:]) as $path
            | (first(range($path | length; 0; -1) as $n | ($path[0:$n] | join("/")) as $p
                 | (joinp($srcroot; $p) + ".rs", joinp($srcroot; $p) + "/mod.rs") | select($fileset[.]) | {p: ., n: $n}) // null) as $hit
            # When the whole path is a module file, names are reached through it (`money::format`).
            | if $hit then {to: $hit.p, sub: ($hit.n == ($path | length))} else {unresolved: true} end
          elif ($seg[0] | IN("std","core","alloc")) then {std: std_id("rust"; $seg[0:2] | join("::"))}
          else ([($m // {}).deps // [] | .[].name | select(gsub("-"; "_") == $seg[0])][0]) as $dep
            | {ext: ext_id("cargo"; ($dep // ($seg[0] | gsub("_"; "-"))))} end
      elif $lang == "Php" then
        ($src | ltrimstr("\\") | gsub("\\\\"; "/")) as $p
        | if ($src | test("\\.php$")) then
            ({to: (file_or_null(joinp($dir; $src) | normpath) // closest($f; ($fsfx[$src | ltrimstr("./")] // [])))} | if .to then . else {unresolved: true} end)
          else ([range(0; ($p | split("/") | length)) as $i | ($p | split("/") | .[$i:] | join("/"))]) as $tries
            | (first($tries[] as $t | ($sfx[$t] // []) | map(select(endswith(".php"))) | select(length > 0)) // []) as $c
            | if ($c | length) > 0 then {to: closest($f; $c)} else {ext: ext_id("composer"; ($p | split("/")[0] | ascii_downcase))} end
          end
      elif $lang == "Ruby" then
        if ($imp.form // "") == "relative" then
          (joinp($dir; $src) | normpath) as $p
          | (first(($p, $p + ".rb") | select($fileset[.])) // null) as $hit
          | if $hit then {to: $hit} else {unresolved: true} end
        else ((($sfx[$src | sub("\\.rb$"; "")] // []) | map(select(endswith(".rb")))) as $c
          | if ($c | length) > 0 then {to: closest($f; $c)}
            elif ($src | IN(rb_std[])) then {std: std_id("ruby"; $src)}
            else {ext: ext_id("gem"; ($src | split("/")[0]))} end)
        end
      elif ($lang | IN("C","Cpp")) then
        if ($imp.form // "") == "system" then {std: std_id("c"; $src)}
        else (file_or_null(joinp($dir; $src) | normpath) // closest($f; ($fsfx[$src] // []))) as $hit
          | if $hit then {to: $hit} else {std: std_id("c"; $src)} end
        end
      elif $lang == "Swift" then
        if (($dsfx["Sources/" + $src] // []) | length) > 0 then {to: closest($f; $dsfx["Sources/" + $src])}
        elif ($src | IN(swift_std[])) then {std: std_id("swift"; $src)}
        else {ext: ext_id("swift"; $src)} end
      elif $lang == "Dart" then
        if ($src | startswith("dart:")) then {std: std_id("dart"; ($src | ltrimstr("dart:")))}
        elif ($src | startswith("package:")) then
          ($src | ltrimstr("package:") | split("/")) as $s
          | (manifest_for($f; "pub")) as $m
          | if $m and $m.name == $s[0] then ({to: file_or_null(joinp(joinp($m.dir; "lib"); ($s[1:] | join("/"))))} | if .to then . else {unresolved: true} end)
            else {ext: ext_id("pub"; $s[0])} end
        else ({to: file_or_null(joinp($dir; $src) | normpath)} | if .to then . else {unresolved: true} end) end
      elif $lang == "Lua" then
        ($src | gsub("\\."; "/")) as $p
        | ((($sfx[$p] // []) + ($sfx[$p + "/init"] // [])) | map(select(endswith(".lua")))) as $c
        | if ($c | length) > 0 then {to: closest($f; $c)}
          elif ($src | IN(lua_std[])) then {std: std_id("lua"; $src)}
          else {ext: ext_id("luarocks"; ($src | split(".")[0]))} end
      elif $lang == "Haskell" then
        ($src | gsub("\\."; "/")) as $p
        | ((($sfx[$p] // [])) | map(select(endswith(".hs")))) as $c
        | if ($c | length) > 0 then {to: closest($f; $c)}
          elif ($src | test("^(Prelude|Data|Control|System|Text|GHC|Foreign|Numeric|Debug|Unsafe)\\b")) then {std: std_id("haskell"; $src)}
          else {ext: ext_id("hackage"; ($src | split(".")[0]))} end
      elif $lang == "Bash" then
        ($src | sub("^\\$\\{?(BASH_SOURCE|0|DIR|SCRIPT_DIR|HERE)[^/]*\\}?/"; "")) as $s
        | ({to: (file_or_null(joinp($dir; $s) | normpath) // file_or_null($s | normpath))} | if .to then . else {unresolved: true} end)
      elif $lang == "Elixir" then {module: $src}
      else
        ($src | gsub("[.:\\\\]+"; "/")) as $p
        | (($sfx[$p] // [])) as $c
        | if ($c | length) > 0 then {to: closest($f; $c)} else {ext: ext_id(($lang | eco_of); $src)} end
      end;

($facts | map(select(.t == "import" and ((.src // "") != "" or (.n // "") != "")))) as $imports0
# Elixir: modules are found by name (defmodule facts carry the module name in n).
| ($facts | map(select(.t == "def" and .k == "module" and .lang == "Elixir")) | map({key: .n, value: .f}) | from_entries) as $exModules
| ($imports0 | map(. as $i | . + {res: (resolve_import($i)
     | if .module then (if $exModules[.module] then {to: $exModules[.module]} else {ext: ext_id("hex"; (.module | split(".")[0]))} end) else . end)})) as $imports

# Per-file import table: local name -> what it refers to.
| ($imports | group_by(.f) | map({key: .[0].f, value: (
     map(. as $i
       | ($i.al // (if ($i.form // "") == "namespace" or ($i.form // "") == "module" then null else $i.n end)
          // (if $i.lang == "Go" then ($i.res.pkg // null) else null end)
          // (if $i.lang == "Python" and ($i.n // null) == null then ($i.src | stripq) else null end)) as $local
       | select($local != null)
       | {key: $local, value: {to: ($i.res.to // null), ext: ($i.res.ext // $i.res.std // null), name: ($i.n // null),
                               ns: ((($i.form // "") | IN("namespace","module")) or ($i.res.sub // false) or ($i.lang == "Go") or (($i.n // null) == null))}})
     | from_entries)}) | from_entries) as $importTable

# Files whose top-level names are visible without qualification (C/C++ includes, Ruby requires, wildcard imports).
| ($imports | map(select(.res.to and ($fileset[.res.to] // false))) | group_by(.f) | map({key: .[0].f, value: (map(.res.to) | unique)}) | from_entries) as $importedFiles

# ---------------------------------------------------------------- reference resolution
| def lookup_in_target($t; $name):
    if $t == null then []
    elif $fileset[$t] then [($topByFile[$t] // {})[$name] // empty]
    else [($topByDir[$t] // {})[$name] // [] | .[]] end;

def resolve_ref($r):
    $r.f as $f | ($r.n // "") as $name | ($r.rv // null) as $rv
    | ($importTable[$f] // {}) as $it
    | enclosing_class($f; $r.l) as $cls
    | if $name == "" then {}
      elif $rv != null and ($rv | test("^(this|self|cls|super|@|\\$this|Self|static|parent)$")) then
        (if $cls then [($membersOf[$cls] // {})[$name] // empty] else [] end) as $c
        | if ($c | length) > 0 then {to: $c, conf: "local"} else {} end
      elif $rv != null then
        ($rv | split(".")[0] | sub("^\\$"; "")) as $root
        | ($it[$rv] // $it[$root] // null) as $imp
        | if $imp and $imp.ext then {ext: $imp.ext, conf: "external"}
          elif $imp and $imp.to and ($imp.ns // false) then
            (lookup_in_target($imp.to; $name)) as $c
            | if ($c | length) > 0 then {to: $c, conf: "import"} else {} end
          elif $imp and $imp.to then
            (lookup_in_target($imp.to; ($imp.name // $root))) as $cl
            | ([$cl[] | (($membersOf[.] // {})[$name] // empty)]) as $c
            | if ($c | length) > 0 then {to: $c, conf: "import"} else {} end
          else
            (($classByName[$rv] // []) | map(($membersOf[.] // {})[$name] // empty)) as $static
            | if ($static | length) == 1 then {to: $static, conf: "unique"}
              else
                (($byName[$name] // []) | map(select($byId[.].kind == "method" or $byId[.].kind == "function"))
                 | map(select($byId[.].parent | contains("::")))) as $m
                | if ($m | length) == 1 then {to: $m, conf: "unique"}
                  elif ($m | length) > 1 and ($m | length) <= 3 then {to: $m, conf: "ambiguous"}
                  else {} end
              end
          end
      else
        ([($topByFile[$f] // {})[$name] // empty]) as $local
        | (if $cls then [($membersOf[$cls] // {})[$name] // empty] else [] end) as $own
        | ($it[$name] // null) as $imp
        | if ($own | length) > 0 and ($r.lang | IN("Java","CSharp","Kotlin","Scala","Swift","Cpp","Ruby","Dart","Php")) then {to: $own, conf: "local"}
          elif ($local | length) > 0 then {to: $local, conf: "local"}
          elif $imp and $imp.ext then {ext: $imp.ext, conf: "external"}
          elif $imp and $imp.to then
            (lookup_in_target($imp.to; ($imp.name // $name))) as $c
            | if ($c | length) > 0 then {to: $c, conf: "import"} else {} end
          else
            ([($importedFiles[$f] // [])[] as $g | ($topByFile[$g] // {})[$name] // empty]) as $inc
            | ([($topByDir[$f | dirname] // {})[$name] // [] | .[]]) as $pkg
            | (($byName[$name] // []) | map(select($byId[.].parent | contains("::") | not))) as $glob
            | if ($inc | length) > 0 then {to: $inc, conf: "import"}
              elif ($pkg | length) > 0 and ($r.lang | IN("Go","Java","Kotlin","Scala","CSharp","Swift","Dart","C","Cpp","Rust","Elixir")) then {to: $pkg, conf: "scoped"}
              elif ($glob | length) == 1 then {to: $glob, conf: "unique"}
              elif ($glob | length) > 1 and ($glob | length) <= 3 then {to: $glob, conf: "ambiguous"}
              else {} end
          end
      end;

($facts | map(select(.t == "ref"))) as $refs
| ($refs | map(. as $r | {r: $r, res: resolve_ref($r), from: enclosing($r.f; $r.l; $r.c // 0)})) as $resolved
| ($resolved | map(. as $x | $x.r as $r | $x.res as $res | $x.from as $from
    | if $res.to then $res.to[] as $to
        | select($to != $from)
        | {from: $from, to: $to, relation: (if $r.r == "calls" and ($byId[$to].kind | IN(classlike_kinds[])) then "instantiates" else $r.r end),
           confidence: $res.conf, line: $r.l}
      elif $res.ext and ((($res.ext | startswith("std:")) | not) or ($opts.std // false)) then
        {from: $from, to: $res.ext, relation: $r.r, confidence: "external", line: $r.l, member: $r.n}
      else empty end)) as $refEdges
| ($resolved | map(select((.res.to // .res.ext // null) == null)) | length) as $unresolvedRefCount

# ---------------------------------------------------------------- bases (extends / implements)
| ($facts | map(select(.t == "base" and (.n // "") != ""))) as $bases
| ($bases | map(. as $b
    | (enclosing_class($b.f; $b.l) // (if ($b.rv // null) then ($classByName[$b.rv] // [] | .[0]) else null end)) as $from
    | select($from != null)
    | ($b.n | split(".")[-1] | split("::")[-1] | sub("<.*$"; "")) as $name
    | ($importTable[$b.f] // {})[$name] as $imp
    | ([($topByFile[$b.f] // {})[$name] // empty] | map(select($byId[.].kind | IN(classlike_kinds[])))) as $local
    | (if $imp and $imp.to then lookup_in_target($imp.to; ($imp.name // $name)) else [] end) as $viaImp
    | (($classByName[$name] // [])) as $glob
    | (if ($local | length) > 0 then {to: $local[0], conf: "local"}
       elif ($viaImp | length) > 0 then {to: $viaImp[0], conf: "import"}
       elif ($glob | length) == 1 then {to: $glob[0], conf: "unique"}
       else null end) as $res
    | if $res and $res.to != $from then
        {from: $from, to: $res.to,
         relation: (if $b.r == "extends" and ($byId[$res.to].kind | IN("interface","trait","protocol")) and ($byId[$from].kind | IN("class","struct","record","object","impl"))
                    then "implements" else $b.r end),
         confidence: $res.conf, line: $b.l}
      else {from: $from, external_base: $b.n, relation: $b.r} end)) as $baseFacts
| ($baseFacts | map(select(.to))) as $baseEdges
| ($baseFacts | map(select(.external_base)) | group_by(.from) | map({key: .[0].from, value: (map(.external_base) | unique)}) | from_entries) as $extBases

# ---------------------------------------------------------------- import edges, packages, external modules
| ($imports | map(
    if .res.to then {from: .f, to: .res.to, relation: "imports", confidence: "resolved", line: .l}
    elif .res.ext then {from: .f, to: .res.ext, relation: "imports", confidence: "external", line: .l}
    elif .res.std and ($opts.std // false) then {from: .f, to: .res.std, relation: "imports", confidence: "external", line: .l}
    else empty end)) as $importEdges
| ($imports | map(select(.res.unresolved)) | group_by(.f) | map({key: .[0].f, value: (map(.src | stripq) | unique)}) | from_entries) as $unresolvedImports

| ($manifests | map(. as $m | ($m.deps // [])[] | {from: $m.dir, to: ext_id($m.eco; .name), relation: "depends_on", confidence: "manifest", version: (.version // null), scope: (.scope // null)})) as $depEdges

| ($refEdges + $baseEdges + $importEdges + $depEdges) as $allEdges0
| ($allEdges0 | map(select(.to != null and .from != null and .from != .to))
   | group_by([.from, .to, .relation])
   | map(.[0] + {count: length, line: (map(.line // empty) | min // null)}
         + (if any(.[]; .member) then {members: (map(.member // empty) | unique | .[0:20])} else {} end)
         | del(.member) | with_entries(select(.value != null)))) as $edges

# External module nodes (only those referenced by an edge).
| ($edges | map(.to) + ($edges | map(.from)) | unique | map(select(startswith("ext:") or startswith("std:")))) as $extIds
| ($extIds | map({id: ., kind: "module", name: (sub("^(ext|std):[^/]+/"; "")), parent: (if startswith("std:") then "@std" else "@external" end),
                  ecosystem: (sub("^(ext|std):"; "") | split("/")[0]),
                  purl: (if startswith("ext:") and (sub("^ext:"; "") | split("/")[0] | IN("npm","pypi","golang","cargo","gem","composer","nuget","hex","pub","hackage","swift","maven","luarocks")) then ("pkg:" + (sub("^ext:"; "") | gsub("@"; "%40"))) else null end)}
                 | with_entries(select(.value != null)))) as $extNodes
| ([ if ($extNodes | any(.parent == "@external")) then {id: "@external", kind: "external", name: "external packages", parent: "."} else empty end,
     if ($extNodes | any(.parent == "@std")) then {id: "@std", kind: "external", name: "standard library", parent: "."} else empty end ]) as $extContainers

# ---------------------------------------------------------------- structure nodes
| ([{id: ".", kind: "repo", name: ($meta.name // "repo"), parent: null}
    + (if $mbydir["."] then {packageName: $mbydir["."].name, ecosystem: $mbydir["."].eco, manifest: $mbydir["."].manifest} else {} end)]
   + ($dirs | map({id: ., kind: (if $mbydir[.] then "package" else "dir" end), name: basename, parent: dirname}
                  + (if $mbydir[.] then {packageName: $mbydir[.].name, ecosystem: $mbydir[.].eco, manifest: $mbydir[.].manifest} else {} end)))
   + ($files | map({id: .p, kind: "file", name: (.p | basename), parent: (.p | dirname), path: .p, language: .lang, loc: .loc}
                   + (if $unresolvedImports[.p] then {unresolvedImports: $unresolvedImports[.p]} else {} end)
                   | with_entries(select(.value != null))))
  ) as $structNodes

| ($symNodes | map(if $extBases[.id] then . + {externalBases: $extBases[.id]} else . end | with_entries(select(.value != null)))) as $symNodes2

| ($structNodes + $symNodes2 + $implicitNodes + $extContainers + $extNodes) as $nodes
| {
    format: "aastack.graph/v1",
    meta: ($meta + {
      counts: {
        nodes: ($nodes | length),
        edges: ($edges | length),
        files: ($files | length),
        symbols: ($symNodes2 | length),
        byKind: ($nodes | group_by(.kind) | map({key: .[0].kind, value: length}) | from_entries),
        byRelation: ($edges | group_by(.relation) | map({key: .[0].relation, value: length}) | from_entries),
        byConfidence: ($edges | group_by(.confidence) | map({key: .[0].confidence, value: length}) | from_entries),
        languages: ($files | map(select(.lang != null and .lang != "")) | group_by(.lang) | map({key: .[0].lang, value: length}) | from_entries),
        refs: ($refs | length),
        unresolvedRefs: $unresolvedRefCount
      }
    }),
    nodes: $nodes,
    edges: $edges
  }
