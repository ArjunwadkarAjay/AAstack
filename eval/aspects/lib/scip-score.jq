# scip-score.jq — precision/recall of aa-graph edges against a SCIP index (compiler-grade oracle).
# Input: graph.json (aastack.graph/v1). --slurpfile scip: `scip print --json index.scip` output
# (protojson; camelCase and snake_case field names both accepted). Ranges are 0-based, graph lines 1-based.
#   from of an oracle edge = the innermost graph symbol whose span holds the reference line (as
#     graph-build's own `enclosing` does), else the file; to = the graph node of the referenced
#     definition (same file, same simple name, within 2 lines of the SCIP definition).
#   Only aa edges whose both ends are in files the SCIP index covers are scored.
#   calls:   aa "calls" edges vs references to callable symbols (descriptor ending in ")." or mapped to a
#            graph function/method). Precision counts an aa edge as correct when SCIP has ANY reference
#            from..to (SCIP does not separate calls from other uses). Recall leaves out references from
#            file level (import statements) and with the Import role; it is still a lower bound.
#   imports: aa file->file "imports" edges vs files whose symbols a file references (only occurrences
#            with the Import role when the indexer emits that role).
$scip[0] as $S
| def rp: (.relativePath // .relative_path);
  def roles: (.symbolRoles // .symbol_roles // 0);
  def isdef: (roles % 2) == 1;
  def isimport: (((roles / 2) | floor) % 2) == 1;
  def line1: ((.range // [0])[0] + 1);
  def simple: sub("[.#/:!]+$"; "") | sub("\\([^)]*\\)$"; "") | split("/") | last | split("#") | last | split(".") | last | gsub("`"; "");
  def islocal: startswith("local ");
  def fileof: split("::")[0];
  def ratio($a; $b): if $b == 0 then null else ($a / $b) end;
  ([ $S.documents[]? | {key: rp, value: true} ] | from_entries) as $indexed
| ([ $S.documents[]? | rp as $f | (.occurrences // [])[] | select(isdef and (.symbol | islocal | not))
     | {key: .symbol, value: {f: $f, l: line1}} ] | from_entries) as $defs
| ([ .nodes[] | {key: .id, value: .kind} ] | from_entries) as $kind
| ([ .nodes[] | select(.path != null and .line != null and .kind != "file") ]
   | group_by(.path) | map({key: .[0].path, value: (sort_by(-.line))}) | from_entries) as $byFile
| def node_at($f; $l): (first(($byFile[$f] // [])[] | select(.line <= $l and ((.endLine // .line) >= $l)) | .id)) // $f;
  def node_of($sym): $defs[$sym] as $d
    | if $d == null then null
      else (first(($byFile[$d.f] // [])[] | select(.name == ($sym | simple) and (((.line - $d.l) | fabs) <= 2)) | .id)) // null end;
  ([ $defs | keys[] | {key: ., value: node_of(.)} ] | from_entries) as $map
| def callable($sym): ($sym | test("\\)\\.$")) or ((($kind[$map[$sym] // ""]) // "") | IN("function", "method", "constructor"));
  ([ $S.documents[]? | rp as $f | (.occurrences // [])[] | select((isdef | not) and (.symbol | islocal | not))
     | . as $o | $defs[$o.symbol] as $d | select($d != null)
     | {from: node_at($f; ($o | line1)), to: $map[$o.symbol], fromfile: $f, tofile: $d.f,
        callable: callable($o.symbol), import: ($o | isimport)} ]) as $refs
| ($refs | map(select(.to != null and .from != .to))) as $R
| ($R | map(.from + "|" + .to) | unique) as $oracleAny
| ($R | map(select(.callable and (.import | not) and (.from | contains("::")))) | map(.from + "|" + .to) | unique) as $oracleCalls
| (if any($refs[]; .import) then "import-role" else "all-references" end) as $basis
| ($refs | map(select(.fromfile != .tofile and ($basis == "all-references" or .import))) | map(.fromfile + "|" + .tofile) | unique) as $oracleFiles
| ($oracleAny | map({key: ., value: true}) | from_entries) as $OA
| ($oracleFiles | map({key: ., value: true}) | from_entries) as $OF
| def scored: (.to | (startswith("ext:") or startswith("std:")) | not) and $indexed[.from | fileof] and $indexed[.to | fileof];
  [ .edges[] | select(.relation == "calls" and scored) ] as $calls
| [ .edges[] | select(.relation == "instantiates" and scored) ] as $inst
| [ .edges[] | select(.relation == "imports" and scored and ((.confidence // "resolved") == "resolved")) ] as $imps
| ($calls | map(.from + "|" + .to) | unique | map({key: ., value: true}) | from_entries) as $AC
| ($imps | map(.from + "|" + .to) | unique | map({key: ., value: true}) | from_entries) as $AI
| {format: "aastack.eval-aspect/v1", aspect: "graph-precision", oracle: "scip",
   indexed_files: ($indexed | length), oracle_definitions: ($defs | length),
   unmapped_definitions: ([$map[] | select(. == null)] | length),
   skipped_edges_outside_index: ([.edges[] | select((.relation == "calls" or .relation == "instantiates" or .relation == "imports")
                                   and ((.to | (startswith("ext:") or startswith("std:"))) | not) and (scored | not))] | length),
   calls: ({aa_edges: ($calls | length), oracle_edges: ($oracleCalls | length),
            correct: ([$calls[] | select($OA[.from + "|" + .to])] | length),
            found: ([$oracleCalls[] | select($AC[.])] | length)}
           | . + {precision: ratio(.correct; .aa_edges), recall: ratio(.found; .oracle_edges)}),
   calls_by_confidence: ($calls | group_by(.confidence // "?") | map({key: (.[0].confidence // "?"),
           value: ({aa_edges: length, correct: ([.[] | select($OA[.from + "|" + .to])] | length)}
                   | . + {precision: ratio(.correct; .aa_edges)})}) | from_entries),
   instantiates: ({aa_edges: ($inst | length), correct: ([$inst[] | select($OA[.from + "|" + .to])] | length)}
           | . + {precision: ratio(.correct; .aa_edges)}),
   imports: ({aa_edges: ($imps | length), oracle_edges: ($oracleFiles | length), oracle_basis: $basis,
              correct: ([$imps[] | select($OF[.from + "|" + .to])] | length),
              found: ([$oracleFiles[] | select($AI[.])] | length)}
           | . + {precision: ratio(.correct; .aa_edges), recall: ratio(.found; .oracle_edges)}),
   wrong_calls: [$calls[] | select($OA[.from + "|" + .to] | not) | {from, to, confidence}],
   missed_calls: [$oracleCalls[] | select($AC[.] | not)]}
