# gold.jq — gold files and gold functions of a patch, given the base-commit graph.
# Input: graph.json (aastack.graph/v1). --arg lines: output of patch-lines.awk. Added files (A rows)
# do not exist at the base, so they are reported apart and are not part of the gold files.
# A changed old line maps to the innermost function/method whose span (line..endLine) contains it;
# covered_lines counts changed lines inside any symbol node (graph coverage of the gold edit).
($lines | split("\n") | map(select(length > 0) | split("\t"))) as $rows
| ([$rows[] | select(.[0] == "F") | .[1]] | unique) as $files
| [$rows[] | select(.[0] == "L") | {f: .[1], l: (.[2] | tonumber)}] as $L
| ([.nodes[] | select((.kind == "function" or .kind == "method") and .path != null and .line != null and .endLine != null)]
   | group_by(.path) | map({key: .[0].path, value: .}) | from_entries) as $byFile
| ([.nodes[] | select(.kind != "file" and .path != null and .line != null)]
   | group_by(.path) | map({key: .[0].path, value: .}) | from_entries) as $symByFile
| ([$L[] | . as $p | select(any(($symByFile[$p.f] // [])[]; .line <= $p.l and ((.endLine // .line) >= $p.l)))] | length) as $covered
| [ $L[] | . as $p
    | (($byFile[$p.f] // []) | map(select(.line <= $p.l and .endLine >= $p.l)) | sort_by(.endLine - .line) | first | .id?) // empty ]
| unique as $fns
| {files: $files, functions: $fns, changed_lines: ($L | length), covered_lines: $covered, added_files: ([$rows[] | select(.[0] == "A") | .[1]] | unique)}
