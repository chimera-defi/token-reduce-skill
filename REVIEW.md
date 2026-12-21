# Review: 70fb049bd5..HEAD (token-reduce skill)

## Scope

10 commits on `lane/rv-rb-token-reduce-skill-hunt-token-reduce-skill-r2-cont-cont-swarm`.
The net diff touches only `scripts/symlink-find-hint.py` and `tests/test_e2e.sh`.
The other production fixes claimed by the commits (`deploy.sh` entry diagnostic,
`cd -P`, timeout durations, shell keywords, `bash -c` at command position) are
already present in the base commit, so those commits add tests only.

## Findings

1. Fixed: `dquoted()` (added in a17bdf8, extended in cc21116) was never called,
   and it referenced an undefined name `MASK` (ruff F821); its mask characters
   also collide with the existing `LIT_UNMASK` pipeline, so it could not be
   wired in as written. Removed it and its four unused constants
   (`LITD`, `LITB`, `ACTB`, `LITT`) in 1488aad. No behavior change.
2. Non-blocking, pre-existing: nested double quotes inside a command
   substitution inside double quotes give a false negative, e.g.
   `echo "$(find "$HOME/linkdir")"` is silent although `find` runs on the
   symlink. Not introduced by this range; fixing it needs a deeper lexer
   change, so it is left out of scope.
3. Style only (skipped): several added tests duplicate existing ones
   (`if`/`while`/`for`/`!`/`{ ... }` cases appear twice).

## Verification

- `bash tests/test_e2e.sh` -> 311 PASS, 0 FAIL, exit 0 (run before and after the fix)
- `ruff check scripts/symlink-find-hint.py --select F` -> clean after the fix (F821 before)
- `python3 -m py_compile scripts/symlink-find-hint.py` -> OK
- Manual probes of the hook for double-quoted substitutions, backslashes and
  literal `$`/`~` paths, plus `timeout inf/1./1e-3s/0x1p-3s true` on GNU
  coreutils to confirm the durations are real.

VERDICT: land - tests pass and the only source defect in the range (dead `dquoted` with an undefined name) is fixed with no behavior change.
