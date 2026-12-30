# Independent review fda847aadf..a70a0f7 (token-reduce landhost)

Branch lane/rv-landhost-token-reduce-skill-202612300023-swarm; fix commit 2dd9c94ea92702660e940ac88badd030f816338b on top.

Was the asked thing done? The range lands dash support in shell_c_command (SHELLS += dash, long-option/-- handling), a multi-line heredoc closer fallback, and joining backslash-continued command lines before heredoc parsing (a8ecb91), plus one e2e chk (tests/test_e2e.sh:411). Whole tests/test_e2e.sh on HEAD: ALL PASS (bash tests/test_e2e.sh, no -k/filter). PASS claims come from that file; it does NOT cover dash-shell hook paths (no dash chk exists) or bench timing.

New test on base code: the :411 case `cat <<EO\<newline>F<newline>find $H/linkdir<newline>EOF` run through base scripts/symlink-find-hint.py (fda847aadf) prints the false find hint; HEAD is silent; real bash runs cat with find as heredoc body, so the fix is real, bug shown by the failing new test on base (command: python3 <base script> < json; result HINT vs empty).

Changed-behaviour on broken case: same command, HEAD script silent, base false-hint; command and result above.

Grid old vs new (check/limit changed: shell_c_command option walk; 96 generated cases bash/sh/zsh/dash x -c/+c/--/long/short/env/sudo/abs-prefix, run through old.py vs new.py hook stdin): only dash answers changed, silent->HINT where dash runs the command string (-c, +c, -x -c, -c extra, -c CMD --help, env/sudo//usr/bin dash -c): correct per real dash probes (dash -c -- 'find linkdir' runs find, rc0). Wrong changed cases: `dash -o x -c` and `dash +o x -c` now hint although real dash exits 2 "Illegal option" before running the command string - pre-existing bash false positive (`bash -o x -c` hints at base too) extended to dash; left as-is for consistency, noted not fixed. `dash -- -c CMD`, `--norc`, `--unknown-long -c`, `--help -c` stay silent and real dash errors before running: correct.

Real defects found and fixed here (commit 2dd9c94):
1. dash missed hint: `dash -c -- 'find linkdir'` runs find (verified rc0) but shell_c_command returned None at "--" for dash; same binary as sh hints. Removed the dash-only `--` early return; `dash -- -c CMD` still silent because has_c stays false (real: cannot open -c). Grid re-run: dash -c -- now HINT, all other dash cases unchanged.
2. Heredoc regression from the join rewrite: `cat <<EOF \<newline>EOF<newline>find linkdir` (opener line ends space-backslash, next original line equals the delimiter word) false-hinted at HEAD (old silent, real bash: warning here-document unclosed, find consumed as body, rc from cat). Fixed: when a pending join consumed an original line equal to an opener's delimiter and that opener found no closer, swallow the remaining lines to the next standalone delimiter line or EOF. Regression family re-run old vs fixed: 0 diffs; intended split-delimiter cases still silent; tests/test_e2e.sh ALL PASS after fix, including :498 long-backslash-delimiter chk which still hints as before.

Ran: bash tests/test_e2e.sh (ALL PASS, whole file). Could not run: tests/bench_perf.sh - /usr/bin/time absent on this host (script dies at line 78); boxrun whole-suite command not on this host, so the AGENTS.md pre-merge gate bash tests/test_e2e.sh was run locally instead. tests/test_bench_defects.sh does not touch symlink-find-hint.py (grep) and was not run.

No address, host, user or key file names added to code by the diff.

VERDICT: land - asked fixes are real (base fails the new chk, HEAD passes whole e2e) and the two defects I found (dash -c -- missed hint, join-away-delimiter false hint) are fixed in 2dd9c94 on lane/rv-landhost-token-reduce-skill-202612300023-swarm; commands: bash tests/test_e2e.sh; python3 old.py/new.py stdin grids over dash option walk and heredoc/continuation families; real dash/bash probes quoted above.
