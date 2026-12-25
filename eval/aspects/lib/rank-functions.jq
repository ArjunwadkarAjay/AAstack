# rank-functions.jq — rank functions/methods for a query.
# Input: graph.json. --rawfile lex / comb: "file<TAB>score" lexical and graph-expanded file scores;
# --rawfile q: query terms. A function scores its file's normalised score + 1 if its name is a query
# term + 0.25 per 4+ letter snake_case part that is a query term (capped at 0.5). Output top 20 ids.
def tsv($s): $s | split("\n") | map(select(length > 0) | split("\t") | {key: .[0], value: (.[1] | tonumber)}) | from_entries;
tsv($lex) as $L | tsv($comb) as $C
| ($q | split("\n") | map(select(length > 0)) | map({key: ., value: true}) | from_entries) as $Q
| (([$L[]] | max) // 1) as $lmax
| [ .nodes[] | select((.kind == "function" or .kind == "method") and .path != null) ] as $fns
| ($fns | map(((.name // "") | ascii_downcase) as $n
              | . + {ns: ((if $Q[$n] then 1 else 0 end)
                          + ([$n | split("_")[] | select(length >= 4) | select($Q[.])] | length * 0.25 | if . > 0.5 then 0.5 else . end))})) as $F
| { lexical: ($F | map(select($L[.path] != null) | {id, s: (($L[.path] / $lmax) + .ns)}) | sort_by(-.s, .id) | .[:20] | map(.id)),
    graph:   ($F | map(select($C[.path] != null) | {id, s: ($C[.path] + .ns)}) | sort_by(-.s, .id) | .[:20] | map(.id)) }
