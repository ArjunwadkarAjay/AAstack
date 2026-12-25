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
# Plain string operations, not regex: these run for every reference, and sub/test are slow in jq.
def dirname: if index("/") then split("/") | .[:-1] | join("/") else "." end;
def basename: split("/")[-1] // "";
def noext: split("/") as $s | ($s[-1] | rindex(".")) as $i
    | if $i == null or $i == ($s[-1] | length) - 1 then . else $s[:-1] + [$s[-1][:$i]] | join("/") end;
def upper_initial: .[0:1] | . >= "A" and . <= "Z";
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
def py_std: ["__future__","abc","argparse","array","ast","asyncio","base64","bisect","builtins","calendar","cmath","codecs","collections","concurrent","configparser","contextlib","copy","csv","ctypes","dataclasses","datetime","decimal","difflib","dis","email","enum","errno","fnmatch","fractions","functools","gc","getpass","gettext","glob","graphlib","gzip","hashlib","heapq","hmac","html","http","importlib","inspect","io","ipaddress","itertools","json","keyword","locale","logging","lzma","math","mimetypes","multiprocessing","numbers","operator","os","pathlib","pickle","pkgutil","platform","pprint","queue","random","re","secrets","select","selectors","shlex","shutil","signal","socket","sqlite3","ssl","stat","statistics","string","struct","subprocess","sys","sysconfig","tarfile","tempfile","textwrap","threading","time","timeit","tomllib","traceback","types","typing","unicodedata","unittest","urllib","uuid","venv","warnings","weakref","xml","zipfile","zlib","zoneinfo",
  "_thread","atexit","binascii","cProfile","code","colorsys","compileall","contextvars","copyreg","curses","dbm","doctest","encodings","faulthandler","fcntl","filecmp","fileinput","ftplib","getopt","grp","imaplib","linecache","mailbox","marshal","mmap","netrc","ntpath","optparse","pdb","plistlib","poplib","posixpath","profile","pstats","pwd","py_compile","pyclbr","pydoc","quopri","reprlib","resource","runpy","sched","shelve","site","smtplib","socketserver","symtable","termios","tkinter","token","tokenize","trace","tracemalloc","tty","turtle","wave","webbrowser","wsgiref","xmlrpc","zipapp","zipimport"];
# Python import name -> distribution name, where they differ (PEP 503-normalised on lookup).
def py_dist_alias: {yaml:"pyyaml", PIL:"pillow", sklearn:"scikit-learn", bs4:"beautifulsoup4", dateutil:"python-dateutil",
  attr:"attrs", jwt:"pyjwt", cv2:"opencv-python", dotenv:"python-dotenv", magic:"python-magic", serial:"pyserial",
  OpenSSL:"pyopenssl", Crypto:"pycryptodome", git:"gitpython", docx:"python-docx", zmq:"pyzmq", usb:"pyusb",
  jose:"python-jose", slugify:"python-slugify", multipart:"python-multipart", fitz:"pymupdf", google:"protobuf",
  pkg_resources:"setuptools", MySQLdb:"mysqlclient", psycopg2:"psycopg2-binary", skimage:"scikit-image", telegram:"python-telegram-bot"};
def py_norm: ascii_downcase | gsub("[-_.]+"; "-");
# How well a JVM package (a.b.c) matches a Maven coordinate (group/artifact): leading group segments in
# common, plus artifact tokens (and the last group segment) that appear among the package segments.
def jvm_dep_score($pkg; $coord):
  ($pkg | split(".")) as $ps | ($coord | split("/")) as $ga | ($ga[0] | split(".")) as $gs
  | (reduce range(0; ([$ps, $gs] | map(length) | min)) as $i ({n: 0, go: true};
       if .go and $ps[$i] == $gs[$i] then .n += 1 else .go = false end) | .n) as $lead
  | ([($ga[1] // "") | sub("_[0-9][0-9.]*$"; "") | split("-")[] | select(length > 2 and (IN("core","api","common","jvm","java","kotlin","lib","sdk","scala") | not))
      | select(. as $t | any($ps[]; . == $t))] | length) as $tok
  | $lead + $tok + (if $lead < ($gs | length) and $gs[-1] == $ps[0] then 2          # com.squareup.okhttp3 -> okhttp3.*
                    elif ($gs[-1] as $g | any($ps[]; . == $g)) and $lead < ($gs | length) then 1 else 0 end);
def rb_std: ["json","set","time","date","fileutils","securerandom","net/http","uri","open3","yaml","erb","logger","optparse","digest","base64","csv","socket","tempfile","pathname","benchmark","singleton","forwardable","ostruct","rbconfig","English","stringio","timeout","shellwords","pp","bigdecimal","open-uri","zlib","etc","io/console","monitor","observer"];
def lua_std: ["string","table","math","io","os","coroutine","debug","utf8","package"];
def swift_std: ["Foundation","UIKit","SwiftUI","Combine","XCTest","os","Darwin","Dispatch","AppKit","CoreData","CoreGraphics","Swift","Glibc","Observation","Testing","PackageDescription"];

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
# Built with one group_by: `.[k] += [x]` in a reduce copies the array each time, which is quadratic
# for a suffix that thousands of files share (`__init__`, `index`, `mod`).
| def suffix_index(items; key):
    [items as $x | ($x | key | split("/")) as $seg | range(0; $seg | length) as $i | [($seg[$i:] | join("/")), $x]]
    | group_by(.[0]) | map({key: .[0][0], value: map(.[1])}) | from_entries;
suffix_index($files[].p; noext) as $sfx
| suffix_index($dirs[]; .) as $dsfx
# Full-name suffix index (with extension) for C/C++ includes.
| suffix_index($files[].p; .) as $fsfx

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
# Access sections (C++ `private:`, Ruby `private` on its own line): file -> [{l, n}] by line.
| ($facts | map(select(.t == "access" and (.n // "") != "")) | group_by(.f)
   | map({key: .[0].f, value: (map({l, n}) | sort_by(.l))}) | from_entries) as $accessByFile
| ($facts | map(select(.t == "ns")) | group_by(.f) | map({key: .[0].f, value: (map(.n) | unique)}) | from_entries) as $nsByFile

| def has_doc($ds; $starts):
    # A doc comment documents the first symbol that starts after it (attributes/decorators may sit between).
    . as $d
    | any($ds[];
        ((.style // "doc") == "doc" and .e < $d.l and .e >= ($d.l - 3)
           and (. as $c | first($starts[] | select(. > $c.e)) // -1) == $d.l)
        or (.style == "line" and .e == ($d.l - 1))
        # A docstring belongs to the last symbol that starts before it (not to an enclosing class).
        or (.style == "docstring" and .l > $d.l and .l <= ($d.l + 3) and .l <= $d.e
           and (. as $c | last($starts[] | select(. < $c.l)) // -1) == $d.l));

# The access section a member falls in: the last section line between its parent's start and itself.
def section_access:
    . as $d | [($accessByFile[$d.f] // [])[] | select(.l > ($d.parentLine // 0) and .l < $d.l) | .n] | last;
def is_exported:
    (.sig // "") as $s
    | (if .parentQ != null and (.lang | IN("Cpp","Ruby")) then section_access else null end) as $sec
    | if (.lang | IN("TypeScript","Tsx","JavaScript")) then
        (if .parentQ == null then ($exportset[.f + "|" + .n] // false) or ($s | test("^export\\b"))
         else ($s | test("^(private|protected)\\b|^#") | not) end)
      elif .lang == "Python" then ((.n | startswith("_") | not) or (.n | test("^__.+__$")))
      elif .lang == "Go" then (.n | upper_initial)
      elif .lang == "Rust" then (($s | test("^pub\\b")) or ((.parentKind // "") == "trait"))
      elif .lang == "CSharp" then (($s | test("\\bpublic\\b")) or ((.parentKind // "") == "interface"))
      elif .lang == "Ruby" then ($s | test("^(private|protected|private_class_method)\\b") | not) and ($sec // "public") == "public"
      # C++: members follow the last access section; without one, class members are private, struct members public.
      elif .lang == "Cpp" and .parentLine != null and ((.parentKind // "") | IN("class","struct")) then
        ($sec // (if .parentKind == "class" then "private" else "public" end)) == "public"
      elif .lang == "Dart" then (.n | startswith("_") | not)
      # Java: only public API leaves the package; interface members and enum constants are implicitly public.
      elif .lang == "Java" then (($s | test("\\bpublic\\b")) or ((.parentKind // "") | IN("interface"))
                                 or (.k == "constant" and (.parentKind // "") == "enum")
                                 or (.k == "field" and (.parentKind // "") == "record"))
      # Kotlin/Scala: look only at the declaration head, not at primary-constructor parameters or bodies.
      elif (.lang | IN("Kotlin","Scala")) then ($s | sub("[(:={\\[].*$"; "") | test("\\b(private|protected|internal)\\b") | not)
      elif (.lang | IN("Java","CSharp","Kotlin","Scala","Swift","Php","Dart","Cpp","Solidity")) then
        ($s | test("\\b(private|protected|internal|fileprivate)\\b") | not)
      elif .lang == "Elixir" then ($s | test("^defp\\b") | not)
      elif .lang == "C" then ($s | test("^static\\b") | not)
      elif .lang == "Lua" then ($s | test("^local\\b") | not)
      elif .lang == "Hcl" then ($s | test("^(variable|output)\\b"))
      else true end;

($rawdefs | group_by(.f)
   | map(sort_by([.l, -.e, (.k | kind_rank)])
     | reduce .[] as $d ({stack: [], out: []};
         .stack |= map(select(.l <= $d.l and .e >= $d.e and (.l != $d.l or .c != $d.c)))
         # `self.x = ...` (form self): the field belongs to the innermost class, not to the method
         | (if ($d.form // "") == "self" then ([.stack[] | select(.k | IN(classlike_kinds[]))] | .[-1] // null)
            else (.stack[-1] // null) end) as $p
         | (if $p == null and ($d.rv // null) != null and ($d.k | IN("function","method")) then
              {parentQ: $d.rv, parentKind: "classlike", q: ($d.rv + "." + $d.n), k: "method", recvParent: true}
            # a field declared outside its type (Swift extension property) attaches through its receiver
            elif $p == null and ($d.rv // null) != null and $d.k == "field" then
              {parentQ: $d.rv, parentKind: "classlike", q: ($d.rv + "." + $d.n), k: "field", recvParent: true}
            elif $p == null then {parentQ: null, parentKind: null, q: $d.n, k: $d.k}
            else {parentQ: $p.q, parentKind: $p.k, parentLine: $p.l, q: ($p.q + "." + $d.n),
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
# file -> member name -> ids of members one level inside any top-level type or module of that file
| ($symNodes | map(select((.parent | split("::") | length) == 2)) | group_by(.path)
   | map({key: .[0].path, value: (group_by(.name) | map({key: .[0].name, value: map(.id)}) | from_entries)}) | from_entries) as $membersByFile
| ($symNodes | map(select(.parent | contains("::") | not)) | group_by(.path | dirname) | map({key: (.[0].path | dirname), value: (group_by(.name) | map({key: .[0].name, value: map(.id)}) | from_entries)}) | from_entries) as $topByDir
# By-name indexes the resolver would otherwise filter per reference (a common name such as
# `forward` or `__init__` has thousands of definitions in a large repo). $ord keeps symbol order.
| ($symNodes | to_entries | map({key: .value.id, value: .key}) | from_entries) as $ord
| ($symNodes | map(select(.parent | contains("::") | not)) | group_by(.name) | map({key: .[0].name, value: map(.id)}) | from_entries) as $topByName
| ($symNodes | map(select((.kind == "method" or .kind == "function") and (.parent | contains("::"))))) as $nestedFns
| ($nestedFns | group_by(.name) | map({key: .[0].name, value: map(.id)}) | from_entries) as $nestedFnByName
| ($nestedFns | group_by(.path) | map({key: .[0].path, value: (group_by(.name) | map({key: .[0].name, value: map(.id)}) | from_entries)}) | from_entries) as $nestedFnByPath
| ($nestedFns | group_by(.path | dirname) | map({key: (.[0].path | dirname), value: (group_by(.name) | map({key: .[0].name, value: map(.id)}) | from_entries)}) | from_entries) as $nestedFnByDir

# Innermost symbol of a file containing a line.
# Sorted by start (line, column) descending, so the first span containing a position is the innermost.
# Spans come from every definition before ids were merged: a Scala class and its companion object,
# Haskell equations of one function and overloads share an id but each keeps its own span.
| ($defs0 | map({id: (.f + "::" + .q), kind: .k, path: .f, line: .l, endLine: .e, col: (.c // 0)})
   | map(select($byId[.id] != null))
   | group_by(.path) | map({key: .[0].path, value: sort_by([-.line, -.col])}) | from_entries) as $spans
| def contains_pos($l; $c): .line <= $l and .endLine >= $l and (.line < $l or .col <= $c);
def enclosing($f; $l; $c):
    first(($spans[$f] // [])[] | select(contains_pos($l; $c)) | .id) // $f;
def enclosing($f; $l): enclosing($f; $l; 1000000);
# The type a method attached from outside belongs to (see enclosing_class), given its innermost symbol $e.
def class_fallback($e): ( ($byId[$e].parent // "") as $p
        | if (($byId[$p].kind // "") | IN(classlike_kinds[]) or . == "type") then $p
          # implicit types (Lua tables, Go receivers) are not in $byId yet: a method's symbol parent is its type
          elif ($byId[$e].kind // "") == "method" and ($p | contains("::")) then $p
          else null end);
def enclosing_class($f; $l; $c):
    first(($spans[$f] // [])[] | select(contains_pos($l; $c) and (.kind | IN(classlike_kinds[]))) | .id)
    # Methods attached to their type from outside it (Rust impl, Swift extension, Lua `function T:m`,
    # Go receivers, C++ `T::m`): no class span encloses them, but the method's parent is the type.
    // class_fallback(enclosing($f; $l; $c));
def enclosing_class($f; $l): enclosing_class($f; $l; 1000000);
# Elixir: the innermost defmodule holds the functions a bare call can reach.
def enclosing_module($f; $l):
    first(($spans[$f] // [])[] | select(contains_pos($l; 1000000) and .kind == "module") | .id) // null;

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
      elif $lang == "Hcl" then
        # Terraform module source: a local directory (-> its main.tf or first .tf file) or a registry/VCS address.
        if ($src | test("^\\.\\.?/")) then
          (joinp($dir; $src) | normpath) as $d
          | (first(($d + "/main.tf"), ($files[] | .p | select(startswith($d + "/") and endswith(".tf") and ((ltrimstr($d + "/")) | contains("/") | not))) | select($fileset[.])) // null) as $hit
          | if $hit then {to: $hit} else {unresolved: true} end
        else {ext: ext_id("terraform"; ($src | sub("^(git::|registry\\.terraform\\.io/)"; "") | sub("\\?.*$"; "") | split("//")[0]))} end
      elif ($lang | IN("Html","Css","Nix")) then
        # src/href/@import/import ./x.nix: relative to the file unless absolute; URLs become ext:url/<host>.
        ($src | sub("^url\\(\\s*"; "") | sub("\\s*\\)$"; "") | gsub("^[\"']|[\"']$"; "") | sub("[?#].*$"; "")) as $s
        | if ($s | test("^(https?:)?//")) then {ext: ext_id("url"; ($s | sub("^(https?:)?//"; "") | split("/")[0]))}
          elif ($s | test("^(mailto|tel|data|javascript):")) or $s == "" then {unresolved: true}
          else ((if ($s | startswith("/")) then ($s | ltrimstr("/")) else joinp($dir; $s) end) | normpath) as $p
            | (first(($p, $p + "/index.html", $p + "/default.nix") | select($fileset[.])) // null) as $hit
            | if $hit then {to: $hit} else {unresolved: true} end
          end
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
           # `from pkg import mod`: a submodule file wins over the package's __init__.py.
           | (first(((if ($imp.n // null) then [joinp($p; $imp.n) + ".py", joinp($p; $imp.n) + "/__init__.py"] else [] end)
                     + [$p + ".py", $p + "/__init__.py"])[]
                    | select($fileset[.])) // null)
         else
           ($src | gsub("\\."; "/")) as $p
           | (($sfx[$p] // []) + ($sfx[$p + "/__init__"] // []) | map(select(endswith(".py")))) as $c
           | (if ($imp.n // null) then (($sfx[$p + "/" + $imp.n] // []) + ($sfx[$p + "/" + $imp.n + "/__init__"] // []) | map(select(endswith(".py")))) else [] end) as $sub
           | closest($f; (if ($sub | length) > 0 then $sub else $c end))
         end) as $hit
        | if $hit then {to: $hit, sub: (if ($imp.n // null) and (($hit | noext) as $h | ($h | endswith("/" + $imp.n)) or $h == $imp.n or ($h | endswith($imp.n + "/__init__"))) then true else false end)}
          elif ($src | startswith(".")) then {unresolved: true}
          elif (($src | split(".")[0]) | IN(py_std[])) then {std: std_id("python"; ($src | split(".")[0]))}
          else
            # Name the distribution as the manifest does, so imports and depends_on meet on one node.
            ($src | split(".")[0]) as $top
            | (py_dist_alias[$top] // $top | py_norm) as $want
            | (first((manifest_for($f; "pypi").deps // [])[] | select((.name | py_norm) == $want) | .name) // $want) as $dist
            | {ext: ext_id("pypi"; $dist)} end
      elif $lang == "Go" then
        (manifest_for($f; "golang")) as $m
        | if $m and ($m.name // "") != "" and ($src == $m.name or ($src | startswith($m.name + "/"))) then
            (joinp($m.dir; ($src | ltrimstr($m.name) | ltrimstr("/"))) | normpath) as $d
            | if $dirset[$d] or $d == "." then {to: $d, pkg: ($src | split("/")[-1])} else {unresolved: true} end
          elif ($src | split("/")[0] | test("\\.")) then
            # The module is the longest go.mod requirement that prefixes the import path, else host/owner/repo.
            ([($m.deps // [])[] | .name | select(. as $r | $src == $r or ($src | startswith($r + "/")))] | max_by(length)) as $mod
            | {ext: ext_id("golang"; ($mod // ($src | split("/") | .[0:3] | join("/")))), pkg: ($src | split("/")[-1])}
          else {std: std_id("go"; $src), pkg: ($src | split("/")[-1])} end
      elif ($lang | IN("Java","Kotlin","Scala")) then
        # $SRC is a qualified name, $NAME the imported simple name; form wildcard is a.b.* / a.b._ .
        # Scala selectors (a.b.{C, D => E}) carry the prefix in $SRC and the selector in $NAME.
        # (the Scala grammar has no node for the dotted path, so its $SRC is the whole `import ...` text)
        ($src | sub("^import\\s+"; "") | sub("^static\\s+"; "") | sub("\\s*;\\s*$"; "")) as $s1
        | ($s1 | sub("\\.(\\*|_)$"; "") | sub("\\.\\{[\\s\\S]*$"; "")) as $s0
        | ((($imp.form // "") == "wildcard") or ($s1 | test("\\.(\\*|_)$"))) as $wild
        | (if ($imp.n // null) != null and ($s0 | split(".")[-1]) != $imp.n and ($wild | not) then $s0 + "." + $imp.n else $s0 end) as $s
        | ($s | gsub("\\."; "/")) as $p
        | ($p | sub("/[^/]*$"; "")) as $pp
        | ($p | split("/")[-1]) as $last
        | (($sfx[$p] // []) | map(select(test("\\.(java|kt|kts|scala)$")))) as $c
        # a class or top-level function declared in another file of the package directory
        | ([($dsfx[$pp] // [])[] as $d | (($topByDir[$d] // {})[$last] // [])[] | split("::")[0]] | unique) as $cd
        | (($sfx[$pp] // []) | map(select(test("\\.(java|kt|kts|scala)$")))) as $c2
        | ((manifest_for($f; "maven").deps // []) | map(.name | select(contains("/")))
           | map({c: ., s: jvm_dep_score($s; .)}) | map(select(.s >= 2)) | sort_by(-.s)) as $deps
        | (if $wild then
             (if (($dsfx[$p] // []) | length) > 0 then {to: closest($f; $dsfx[$p])}
              elif ($c | length) > 0 then {to: closest($f; $c)} else null end)
           elif ($c | length) > 0 then {to: closest($f; $c)}
           elif ($cd | length) > 0 then {to: closest($f; $cd)}
           elif ($c2 | length) > 0 then {to: closest($f; $c2)}
           else null end) as $hit
        | if $hit != null then $hit
          elif ($s | test("^(java|javax|jdk|sun|kotlin|scala)\\.")) then {std: std_id("jvm"; ($s | split(".")[0:2] | join(".")))}
          # an external package matched to a declared Maven/Gradle dependency gets a pkg:maven purl
          elif ($deps | length) > 0 and (($deps | length) == 1 or $deps[0].s > $deps[1].s) then {ext: ext_id("maven"; $deps[0].c)}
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
        # Group uses carry the group prefix in src and the item in n.
        (if ($imp.form // "") == "group" then $src + "\\" + ($imp.n // "") else $src end) as $src
        | ($src | ltrimstr("\\") | gsub("\\\\"; "/")) as $p
        | ($p | split("/")) as $segs
        | ($segs | map(ascii_downcase)) as $low
        # composer.json packages of the namespace's vendor (Monolog\ -> monolog/monolog, Symfony\Component\Console -> symfony/console)
        | ([(manifest_for($f; "composer") // {}).deps // [] | .[].name | select(startswith($low[0] + "/"))]) as $vd
        | ([$vd[] | select((split("/")[1] | gsub("[-_.]"; "")) as $pk | $low[1:] | index($pk))][0]
           // (if ($vd | length) == 1 then $vd[0] else null end)) as $dep
        | if ($src | test("\\.php$")) then
            ({to: (file_or_null(joinp($dir; $src) | normpath) // closest($f; ($fsfx[$src | ltrimstr("./")] // [])))} | if .to then . else {unresolved: true} end)
          elif ($vd | length) > 0 then {ext: ext_id("composer"; ($dep // $low[0]))}
          elif ($imp.form // "") == "function" then
            # `use function A\B\f;`: f is in some file of namespace A\B, i.e. that directory
            ($segs[:-1]) as $nsp
            | (first(range(0; $nsp | length) as $i | ($dsfx[$nsp[$i:] | join("/")] // []) | select(length > 0)) // []) as $c
            | if ($c | length) > 0 then {to: closest($f; $c)} else {ext: ext_id("composer"; $low[0])} end
          else ([range(0; ($segs | length)) as $i | ($segs[$i:] | join("/"))]) as $tries
            | (first($tries[] as $t | ($sfx[$t] // []) | map(select(endswith(".php"))) | select(length > 0)) // []) as $c
            | if ($c | length) > 0 then {to: closest($f; $c)}
              elif ($segs | length) == 1 then {std: std_id("php"; $src | ltrimstr("\\"))}
              else {ext: ext_id("composer"; $low[0])} end
          end
      elif $lang == "Ruby" then
        if ($imp.form // "") == "relative" then
          (joinp($dir; $src) | normpath) as $p
          | (first(($p, $p + ".rb") | select($fileset[.])) // null) as $hit
          | if $hit then {to: $hit} else {unresolved: true} end
        else ((($sfx[$src | sub("\\.rb$"; "")] // []) | map(select(endswith(".rb")))) as $c
          # A gem of the Gemfile wins over a same-named file; its Gemfile spelling is kept
          # (require 'active_support/x' -> activesupport).
          | ($src | split("/")[0]) as $g
          | ([(manifest_for($f; "gem") // {}).deps // [] | .[].name | select(gsub("[-_]"; "") == ($g | gsub("[-_]"; "")))][0]) as $dep
          | if $dep then {ext: ext_id("gem"; $dep)}
            elif ($c | length) > 0 then {to: closest($f; $c)}
            elif ($src | IN(rb_std[])) then {std: std_id("ruby"; $src)}
            else {ext: ext_id("gem"; $g)} end)
        end
      elif ($lang | IN("C","Cpp")) then
        if ($imp.form // "") == "system" then {std: std_id("c"; $src)}
        else (file_or_null(joinp($dir; $src) | normpath) // closest($f; ($fsfx[$src] // []))) as $hit
          | if $hit then {to: $hit} else {std: std_id("c"; $src)} end
        end
      elif $lang == "Swift" then
        if (($dsfx["Sources/" + $src] // []) | length) > 0 then {to: closest($f; $dsfx["Sources/" + $src])}
        elif ($src | IN(swift_std[])) then {std: std_id("swift"; $src)}
        # The Package.swift dependency whose repository is named after the module
        # (import ArgumentParser -> github.com/apple/swift-argument-parser).
        else ($src | ascii_downcase | gsub("[-_]"; "")) as $k
          | ([(manifest_for($f; "swift") // {}).deps // [] | .[].name
              | select(split("/")[-1] | ascii_downcase | sub("^swift-"; "") | gsub("[-_]"; "") | . == $k)][0]) as $dep
          | {ext: ext_id("swift"; ($dep // $src))} end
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
      elif $lang == "Elixir" then
        (if ($src | split(".")[0]) | IN("Kernel","Enum","Map","MapSet","List","Keyword","String","Integer","Float","Atom","Tuple",
              "Stream","Range","Regex","Date","DateTime","NaiveDateTime","Time","Calendar","System","Code","Module","Macro",
              "Protocol","Access","Base","Bitwise","Exception","IO","File","Path","Process","Port","Node","Agent","Task",
              "GenServer","Supervisor","DynamicSupervisor","Registry","Application","Logger","ExUnit","Mix","URI",
              "Version","Inspect","Record","StringIO","OptionParser","Function","EEx","IEx")
         then {std: std_id("elixir"; $src)} else {module: $src} end)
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
# Files whose top-level names an import makes visible unqualified. A directory target (C# `using Ns;`,
# Swift `import Module`, Java `import a.b.*`) exposes every file directly in that directory.
| ($files | map(.p) | group_by(dirname) | map({key: (.[0] | dirname), value: .}) | from_entries) as $filesByDir
| ($imports | map(select(.res.to)) | group_by(.f) | map({key: .[0].f, value: (
     map(.res.to as $t | if $fileset[$t] then $t elif ($t | contains("::")) then empty else ($filesByDir[$t] // [])[] end)
     | unique)}) | from_entries) as $importedFiles
# Per file: every local target its imports reach (files and directories alike).
| ($imports | map(select(.res.to)) | group_by(.f) | map({key: .[0].f, value: (map(.res.to | split("::")[0]) | unique)}) | from_entries) as $importedTargets
# Every name that is a type, module or member container somewhere in the repo (for receiver checks).
| ([$symNodes[] | .parent | select(contains("::")) | split("::")[1] | split(".")[]]
   + [$symNodes[] | select(.kind | IN(classlike_kinds[]) or . == "module" or . == "type") | .name | split(".")[]]
   | map({key: ., value: true}) | from_entries) as $typeNames

# ---------------------------------------------------------------- reference resolution
| def lookup_in_target($t; $name):
    if $t == null then []
    elif $fileset[$t] then
      [($topByFile[$t] // {})[$name] // empty] as $top
      # Not a top-level name: a member of the file's single module table or class
      # (Lua `local M = {}`, Elixir defmodule, Java `import static a.b.C.m`).
      | if ($top | length) > 0 then $top
        else (($membersByFile[$t] // {})[$name] // []) | if length == 1 then . else [] end end
    else [($topByDir[$t] // {})[$name] // [] | .[]] end;

# class id -> the classes it names as bases (extends, with, implements, an extension's `on`), by name.
($facts | map(select(.t == "base" and (.n // "") != "")
   | (enclosing_class(.f; .l) // (if (.rv // null) then ($classByName[.rv] // [] | .[0]) else null end)) as $from
   | select($from != null)
   | {from: $from, to: ($classByName[.n | split(".")[-1] | split("::")[-1] | split("<")[0]] // [])})
   | group_by(.from) | map({key: .[0].from, value: (map(.to[]) | unique)}) | from_entries) as $basesOf
# A member inherited from a base, one or two levels up (mixins, superclasses, an extension's type).
| def inherited($cls; $name):
    [($basesOf[$cls] // [])[] as $b
     | (($membersOf[$b] // {})[$name] // (($basesOf[$b] // [])[] as $bb | ($membersOf[$bb] // {})[$name]) // empty)]
    | unique;
# What a file can see when guessing a method by name: itself, the files and package directories it
# imports, and their directories.
($facts | map(select(.t == "ref" and .rv != null) | .f) | unique
   | map(. as $f | ([$f] + ($importedTargets[$f] // [])) as $vis | {key: $f, value: ($vis + ($vis | map(dirname)) | unique)})
   | from_entries) as $visibleOf
| def resolve_ref($r):
    $r.f as $f | ($r.n // "") as $name | ($r.rv // null) as $rv
    | ($importTable[$f] // {}) as $it
    | ((if $r._encL then ($r._cls // class_fallback($r._encL)) else enclosing_class($f; $r.l) end)
       // (if $r.lang == "Elixir" then enclosing_module($f; $r.l) else null end)) as $cls
    | if $name == "" then {}
      elif $rv != null and ($rv | IN("this","self","cls","super","@","$this","Self","static","parent")) then
        (if $cls then [($membersOf[$cls] // {})[$name] // empty] else [] end) as $c
        | if ($c | length) > 0 then {to: $c, conf: "local"}
          elif $cls and (inherited($cls; $name) | length) == 1 then {to: inherited($cls; $name), conf: "scoped"}
          else {} end
      elif $rv != null then
        ($rv | split(".")[0] | ltrimstr("$")) as $root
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
              # An unknown capitalised receiver (Math.max, String::new) is a library type: no guess.
              elif ($root | upper_initial) and ($typeNames[$root] | not) then {}
              else
                # Guess by method name only among what the caller can see: its file, the files and
                # package directories it imports, and their directories. So `.trim()` on a string
                # never binds to an unrelated trim() elsewhere in the repo.
                ($visibleOf[$f] // [$f, ($f | dirname)]) as $vlist
                | ($nestedFnByName[$name] // []) as $cands
                | (if ($cands | length) <= ($vlist | length) then
                     ($vlist | map({key: ., value: true}) | from_entries) as $visible
                     | $cands | map(select(($byId[.].path) as $p | $visible[$p] or $visible[$p | dirname]))
                   else
                     [$vlist[] as $x | (($nestedFnByPath[$x] // {})[$name] // [])[], (($nestedFnByDir[$x] // {})[$name] // [])[]]
                     | unique | sort_by($ord[.])
                   end) as $m
                | if ($m | length) == 1 then {to: $m, conf: "unique"}
                  elif ($m | length) > 1 and ($m | length) <= 3 then {to: $m, conf: "ambiguous"}
                  else {} end
              end
          end
      else
        # a function nested in the caller (Python inner def, JS closure) shadows file-level names
        ([($membersOf[$r._enc // enclosing($f; $r.l; $r.c // 0)] // {})[$name] // empty]
         | map(select($byId[.].kind | IN("function","method")))) as $nested
        | ([($topByFile[$f] // {})[$name] // empty]) as $local
        | (if $cls then [($membersOf[$cls] // {})[$name] // empty] else [] end
           # `new Money(..)` inside Money means the class, not its own constructor member
           | if $r.r == "instantiates" then map(select($byId[.].kind | IN(classlike_kinds[]))) else . end) as $own
        | ($it[$name] // null) as $imp
        | if ($own | length) > 0 and ($r.lang | IN("Java","CSharp","Kotlin","Scala","Swift","Cpp","Ruby","Dart","Elixir","Solidity")) then {to: $own, conf: "local"}
          elif ($nested | length) > 0 then {to: $nested, conf: "local"}
          # a bare call to an inherited member (Dart mixin, Java/Kotlin/C# superclass, extension's type)
          elif ($own | length) == 0 and $cls and ($r.lang | IN("Java","CSharp","Kotlin","Scala","Swift","Cpp","Ruby","Dart","Solidity","Php"))
               and (inherited($cls; $name) | length) == 1 and ([($topByFile[$f] // {})[$name] // empty] | length) == 0 then
            {to: inherited($cls; $name), conf: "scoped"}
          elif ($local | length) > 0 then {to: $local, conf: "local"}
          elif $imp and $imp.ext then {ext: $imp.ext, conf: "external"}
          elif $imp and $imp.to then
            (lookup_in_target($imp.to; ($imp.name // $name))) as $c
            | if ($c | length) > 0 then {to: $c, conf: "import"} else {} end
          else
            ([($importedFiles[$f] // [])[] as $g | ($topByFile[$g] // {})[$name] // empty]
             # Elixir `import M`: the functions of the imported module are callable unqualified
             | if length == 0 and $r.lang == "Elixir"
               then [($importedFiles[$f] // [])[] as $g | ($membersByFile[$g] // {})[$name] // [] | .[]] | if length == 1 then . else [] end
               else . end) as $inc
            | ([($topByDir[$f | dirname] // {})[$name] // [] | .[]]) as $pkg
            | ($topByName[$name] // []) as $glob
            | if ($inc | length) > 0 then {to: $inc, conf: "import"}
              elif ($pkg | length) > 0 and ($r.lang | IN("Go","Java","Kotlin","Scala","CSharp","Swift","Dart","C","Cpp","Rust","Elixir","Php")) then {to: $pkg, conf: "scoped"}
              elif ($glob | length) == 1 then {to: $glob, conf: "unique"}
              elif ($glob | length) > 1 and ($glob | length) <= 3 then {to: $glob, conf: "ambiguous"}
              else {} end
          end
      end;

($facts | map(select(.t == "ref"))) as $refs0
# Innermost symbol (_enc at the reference, _encL anywhere on its line) and innermost class (_cls) of
# every reference, in one sweep per file over its spans and references sorted by position: a stack
# of the open spans gives the same answer as enclosing() and enclosing_class(), whose linear scan
# per reference is quadratic in a large file.
| def pop_ended($l): until(length == 0 or .[-1].endLine >= $l; .[:-1]);
($refs0 | to_entries | group_by(.value.f) | map(
    .[0].value.f as $f
    | ((($spans[$f] // []) | to_entries | map({k: [.value.line, .value.col, 0, -.key], s: .value}))
       + map(.key as $i | .value as $r
             | {k: [$r.l, ($r.c // 0), 1, 0], i: $i, m: "c"}, {k: [$r.l, 1000000, 1, 0], i: $i, m: "L"})
      | sort_by(.k))
    | foreach .[] as $ev ([];
        if $ev.s then pop_ended($ev.s.line) + [$ev.s] else pop_ended($ev.k[0]) end;
        if $ev.s then empty
        else $ev.k[0] as $l
          | {i: $ev.i, m: $ev.m, e: (.[-1].id // $f),
             cls: (if $ev.m == "L" then first(.[range(length - 1; -1; -1)] | select(.endLine >= $l and (.kind | IN(classlike_kinds[]))) | .id) // null
                   else null end)}
        end))
   | sort_by([.i, .m])) as $encRes
| ($refs0 | to_entries | map(.value + {_encL: $encRes[2 * .key].e, _cls: $encRes[2 * .key].cls, _enc: $encRes[2 * .key + 1].e})) as $refs
# A bare identifier (form bare: Scala `size` without parentheses) is a call only when it names a
# method of the enclosing class; anything else (a local, a parameter, a field) is dropped quietly.
| ($refs | map(. as $r | {r: $r, res: (resolve_ref($r)
     | if ($r.form // "") != "bare" then .
       elif .to and (.conf | IN("local","scoped")) and all(.to[]; $byId[.].kind | IN("method","function")) then .
       else {bare: true} end), from: $r._enc})) as $resolved
| ($resolved | map(. as $x | $x.r as $r | $x.res as $res | $x.from as $from
    | if $res.to then $res.to[] as $to
        | select($to != $from)
        | {from: $from, to: $to, relation: (if $r.r == "calls" and ($byId[$to].kind | IN(classlike_kinds[])) then "instantiates" else $r.r end),
           confidence: $res.conf, line: $r.l}
      elif $res.ext and ((($res.ext | startswith("std:")) | not) or ($opts.std // false)) then
        {from: $from, to: $res.ext, relation: $r.r, confidence: "external", line: $r.l, member: $r.n}
      else empty end)) as $refEdges
| ($resolved | map(select((.res.to // .res.ext // null) == null and (.res.bare | not))) | length) as $unresolvedRefCount

# ---------------------------------------------------------------- bases (extends / implements)
| ($facts | map(select(.t == "base" and (.n // "") != ""))) as $bases
| ($bases | map(. as $b
    | (enclosing_class($b.f; $b.l) // (if ($b.rv // null) then ($classByName[$b.rv] // [] | .[0]) else null end)) as $from
    | select($from != null)
    | ($b.n | split(".")[-1] | split("::")[-1] | split("<")[0]) as $name
    | ($importTable[$b.f] // {})[$name] as $imp
    | ([($topByFile[$b.f] // {})[$name] // empty] | map(select($byId[.].kind | IN(classlike_kinds[]) or . == "module"))) as $local
    | (if $imp and $imp.to then lookup_in_target($imp.to; ($imp.name // $name)) else [] end) as $viaImp
    | (($classByName[$name] // []) + (if $b.lang == "Ruby" then [($byName[$name] // [])[] | select($byId[.].kind == "module")] else [] end) | unique) as $glob
    | (if ($local | length) > 0 then {to: $local[0], conf: "local"}
       elif ($viaImp | length) > 0 then {to: $viaImp[0], conf: "import"}
       # a base declared in a file this one includes/requires (Ruby require_relative, C #include, PHP require)
       elif ([($importedFiles[$b.f] // [])[] as $g | ($topByFile[$g] // {})[$name] // empty] | length) > 0 then
         {to: [($importedFiles[$b.f] // [])[] as $g | ($topByFile[$g] // {})[$name] // empty][0], conf: "import"}
       elif ($glob | length) == 1 then {to: $glob[0], conf: "unique"}
       else null end) as $res
    | if $res and $res.to != $from then
        {from: $from, to: $res.to,
         relation: (if $b.r == "extends" and ($byId[$res.to].kind | IN("interface","trait","protocol")) and ($byId[$from].kind | IN("class","struct","record","object","impl","contract"))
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
