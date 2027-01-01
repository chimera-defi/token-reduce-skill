# Review rv-trainpr-token-reduce-skill-daf1fa00

Branch: lane/rv-trainpr-token-reduce-skill-daf1fa00-swarm
Reviewed batch: 04e70c1ff1..daf1fa0 (5 commits, trainpr-token-reduce-skill-55).
Result commit: 62c9eb4 (fix on this branch).

## Asked thing done?
Yes. All 5 commits implement their claims:
- 2f38dd9 canonicalizes HOME/workspace before the in-home holdout exclusion; base `HOME="//tmp/..."` listed `./x-holdout/n.md`, head prints `No results found.`
- 2fbb5c1/6ec7fcc/3a94449 refuse hidden and nested symlink targets in private/holdout folders; base listed `./n.md` for both hidden-holdout and nested-holdout targets, head exits 2 `not searching`.
- 878d264 stops applying a `cd` whose redirection fails. Base hook was silent for `cd real > missing/out; find linkdir -name x` from HOME (applied cd, lost hint); head emits the find hint, and `cd real >/dev/null; find linkdir` stays silent.
No new check/validator was added. No duplicate definitions of names from main (checked script function/def names). No address/host/user/key file names added to code.

## Defect found and fixed (62c9eb4)
6ec7fcc's recursive `walk_symlinks`/`collect_private_symlinks` capped depth at 10, so a symlink nested 11 levels inside a holdout folder was missed. Reproduced on daf1fa0: holdout path `d1..d11/link -> ext/root` listed `./n.md` with rc=0. Fixed by iterative walks bounded by the existing 20000-visit cap; same case now exits 2 `not searching`. (Depth 9 also exits 2.)

## Tests run (merged tree before and after 62c9eb4)
- `bash tests/test_e2e.sh` -> ALL PASS (0 FAIL), run in full.
- `bash tests/test_hook_exit_pipeline.sh` -> ALL PASS.
- `bash tests/test_bench_defects.sh` -> ALL PASS.
- Did NOT run `tests/bench_perf.sh` (timing benchmark) or `boxrun`/public export check: `boxrun` is not installed on this host and no public-export command exists in the checkout/PATH.
Reports per branch were not present in the repo (note only).
