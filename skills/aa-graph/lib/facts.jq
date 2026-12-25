# Stage 1 of graph-build: one ast-grep match (scan --json=stream --include-metadata) -> one small fact.
# Fields: t (def|ref|import|base|export|doc|ns), f (file), l/e (1-based start/end line), c (column),
# lang, k (kind), r (relation), n (name), rv (receiver), src, al (alias), form, sig, style, rule.

def mv($k): (.metaVariables.transformed[$k] // .metaVariables.single[$k].text // null);
def signature:
  (.text // "")
  | .[0:400]
  | sub("\\s*\\{[\\s\\S]*$"; "")      # cut at the body
  | sub(":\\s*\\n[\\s\\S]*$"; "")      # python-style bodies
  # cut at an arrow body (JS, C#, PHP), except Solidity's `mapping(a => b) private x`
  | (if test("^\\s*mapping\\s*\\(") then . else sub("\\s*=>[\\s\\S]*$"; " =>") end)
  | gsub("\\s+"; " ")
  | .[0:200];

(.metadata // {}) as $m
| select($m.aa != null)
| {
    t: $m.aa,
    f: .file,
    l: (.range.start.line + 1),
    e: (.range.end.line + 1),
    c: .range.start.column,
    lang: .language,
    rule: .ruleId
  }
  + (if $m.kind then {k: $m.kind} else {} end)
  + (if $m.rel then {r: $m.rel} else {} end)
  + (if $m.form then {form: $m.form} else {} end)
  + (if $m.style then {style: $m.style} else {} end)
  + (if mv("NAME") then {n: mv("NAME")} else {} end)
  + (if mv("RECV") then {rv: (mv("RECV") | .[0:120])} else {} end)
  + (if mv("SRC") then {src: mv("SRC")} else {} end)
  + (if mv("ALIAS") then {al: mv("ALIAS")} else {} end)
  + (if $m.aa == "def" then {sig: signature} else {} end)
