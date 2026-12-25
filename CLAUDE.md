# AAstack — notes for agents working on this repo

- Scripts are bash 3.2 compatible (macOS): `set -eo pipefail`, no `set -u`, no associative arrays,
  `mapfile`, `${v,,}`, `sed -i`, `readlink -f`, `xargs -r`, `grep -P`. Runtime deps: git, jq, awk, ast-grep.
- Each script sources `lib/common.sh` and lives at `skills/aa-<skill>/scripts/<prefix>-<verb>.sh`
  (`aastack <prefix> <verb>`); prefixes: sg, docs, graph, propose, vapt.
- Run `tests/run.sh` before committing (`--lint-only` for the quick checks).
- Graph language rules: `skills/aa-graph/packs/<lang>.yml`, checked by `skills/aa-graph/tests/run-fixtures.sh <lang>`.
