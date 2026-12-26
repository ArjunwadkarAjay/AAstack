<!-- aastack: all skills + edit hook. Keep this short: long context files cost tokens and can lower success (Gloaguen et al. 2026). -->
AAstack is installed (run `aastack help` for commands; the skills explain each workflow).
- A code graph of this checkout is at `.aastack/out/graph.json`. Use `aastack graph query find|overview|callers|callees|impact ...` to localize the code the issue is about, and `aastack graph query outline FILE` to see a large file's symbols and line numbers before reading only the lines you need.
- Before you finish, `aastack graph query changes` lists what your edit reaches and the test files to run.
- Structural rules are installed (`sgconfig.yml`). The edit hook reports rule violations after each edit; fix the ones it reports. Run `aastack sg check --changed` before you finish.
- `.aastack/` and `sgconfig.yml` are tooling files: do not include them in your change.
