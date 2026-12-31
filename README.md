# token-reduce

Small helpers that keep agents from scanning whole repos to find one file.

Write-up: [Where our AI tokens went](https://chimericlabs.xyz/research/token-usage/)

| Piece | What it does |
|---|---|
| `scripts/token-reduce.sh` | `paths` / `snippet`: ranked candidate files for a few query words (rg only) |
| `scripts/token-reduce-{paths,snippet,adaptive}.sh` | symlinks; the name picks the verb (`adaptive` = `paths`) |
| `scripts/symlink-find-hint.py` | Claude Code PreToolUse hook: warns that `find` does not descend a symlinked start dir without a trailing slash; follows a literal `cd DIR` in the same command |
| `scripts/deploy.sh` | shows diffs (`--dry-run`, default) or installs (`--apply`) the Claude Code hook, the `~/.local/bin` wrappers and exit-2 stubs for removed commands |
| `SKILL.md` | the skill text agents see |

## Install / deploy

Clone the repo and run from its root with Bash, ripgrep (`rg`), GNU coreutils, diffutils, `awk`/`sed` and `grep` installed. The Claude Code hook and the e2e tests also need Python 3; the e2e tests also use Git.

```bash
git clone https://github.com/chimera-defi/token-reduce-skill.git
cd token-reduce-skill
skills="$HOME/.claude/skills"  # for Codex use "$HOME/.codex/skills"
mkdir -p "$skills"
ln -sT "$PWD" "$skills/token-reduce"  # once
SKILL_ROOT="$PWD" scripts/deploy.sh  # review the diffs
SKILL_ROOT="$PWD" scripts/deploy.sh --apply  # backs up replaced files under ~/backups/token-reduce-<timestamp>-<random>/
export PATH="$HOME/.local/bin:$PATH"  # the wrappers live here
```

The deploy script installs wrappers in `~/.local/bin` for `token-reduce-{paths,snippet,adaptive}`, exit-2 stubs for the removed commands (`manage`, `settings`, `setup`, `structural`, `telemetry-sync`, `updates`), and copies the Claude Code hook. Verify from the checkout: `cmp -s scripts/symlink-find-hint.py ~/.claude/hooks/token-reduce/symlink-find-hint.py && test -x ~/.local/bin/token-reduce-paths && echo installed` (prints `installed`). For Claude Code, add this entry to the `hooks.PreToolUse` array in `~/.claude/settings.json`:

```json
{"matcher": "Bash", "hooks": [{"type": "command",
  "command": "timeout 5 /usr/bin/python3 ~/.claude/hooks/token-reduce/symlink-find-hint.py 2>/dev/null; exit 0"}]}
```

If the skill link points at a detached worktree, update that worktree and run both deploy commands from it. Restart running Claude Code sessions to pick up hook configuration changes.

## Uninstall

Removes everything Install put on the host: the skill link, the nine `token-reduce-*` wrappers and stubs in `~/.local/bin`, the hook file under `~/.claude/hooks/token-reduce/`, and the `hooks.PreToolUse` entry in `~/.claude/settings.json` (other hooks are kept; editing that file needs `jq`). Backups under `~/backups/token-reduce-*` are left in place.

```bash
for l in "$HOME/.claude/skills/token-reduce" "$HOME/.codex/skills/token-reduce"; do
  if [[ -L $l ]]; then rm -f "$l"; fi
done
for n in paths snippet adaptive manage settings setup structural telemetry-sync updates; do
  rm -f "$HOME/.local/bin/token-reduce-$n"
done
hash -r
rm -f "$HOME/.claude/hooks/token-reduce/symlink-find-hint.py"
rmdir "$HOME/.claude/hooks/token-reduce" 2>/dev/null || true
s="$HOME/.claude/settings.json"
ours='(.command // "") | contains(".claude/hooks/token-reduce/symlink-find-hint.py")'
if [[ -f $s ]] && jq -e "any(.hooks.PreToolUse[]?.hooks[]?; $ours)" "$s" >/dev/null; then
  t="$(mktemp)" && jq ".hooks.PreToolUse |= map(if any(.hooks[]?; $ours) then (.hooks |= map(select($ours | not))) | select(.hooks | length > 0) else . end)" "$s" > "$t" && cat "$t" > "$s" && rm -f "$t"
fi
```

Verify: `test ! -e "$HOME/.claude/skills/token-reduce" && test ! -e "$HOME/.claude/hooks/token-reduce" && ! command -v token-reduce-paths >/dev/null && echo uninstalled` (prints `uninstalled`).

## Test

```bash
bash tests/test_e2e.sh
```

## What we measured (2026-12-01)

Three weeks of one fleet's agent transcripts (2026-11-09 to 11-30, about 125k tool calls, each counted once):

- The symlink hint fired 24 times since it shipped on 2026-11-08 (20 of them in these three weeks) and 23 were followed by a corrected command. It stays.
- The path helper was run 0 times: the 2 commands first counted as calls only checked that it was installed. The skill was invoked through the Skill tool 0 times. Replaying 58 real search chains through the helper put the file the agent ended up opening in its top 20 for 11 (19%). It stays small and is not enforced.
- Withdrawn on 2026-12-01 after an audit: an earlier line here said a returned path was opened next in 18 of 54 earlier calls (33%). That count included commands that only mentioned the helper, and it matched any returned path opened or searched within the next six tool calls.
- The `$HOME` / `~/workspace` aggregate mode had 0 calls, so it is gone; the helper refuses there (exit 2).
- Nothing here blocks a command. Blocking was removed earlier after false blocks, and broad scans were about 6% of tool-result text.

## One more pass (2026-12-02)

Each candidate had a bar written down before it was measured (one fixture brief was added later and is marked). One cleared it.

- **Kept: the hint follows `cd DIR` inside the command**, so `cd proj && find assets ...` is checked from `proj` (a `cd` inside `( )`, `$( )` or backticks ends with it; a `cd` in a pipe or before `&` is ignored; after `cd $(…)` the folder is unknown, so relative paths get no hint; `pushd` and a `cd` in a branch that is not taken are not modelled, and a `cd` that fails is still counted as taken). Both versions were replayed over the 5,738 `find` commands recorded from 2026-11-09 to 12-01: 27 hints before, 35 after, none lost or changed in the replay, every call under 10 ms inside the hook (interpreter start not counted). The replay reads today's folders, so each of the 8 new hints was checked against the day of its command: 6 were on a path that was a symlink then, and in 5 of those the search could miss files (bar: at least 5).
- **From-scratch check**, 48 headless runs on a small folder whose `assets` is a symlink holding 7 `.json` files (Haiku 5.5 high and Sonnet 5.5 medium, 4 runs per cell, old hook against old plus new). Told to run `cd proj && find assets -name '*.json' | wc -l` and then give the count: 5 of 8 answers right without the new hint (Haiku gave the printed 0 in 3 of 4 runs), 8 of 8 with it. This brief was added after the first results. With a brief that also says the first number may be wrong, both were 8 of 8; median tool calls went from 3 to 2 for Sonnet and from 3 to 4 for Haiku (pooled 3 to 2). Asked freely, no model wrote the trap form (8 of 8 both). One fixture, small n; the runs used the first version of the change, and the reviewed version prints the same hint for the fixture command.
- **Not built**: a hint for transcript scans that skip compressed files (read by hand, the skipped files mattered in 17 of 30 scans, below the 90% bar); better ranking in the path helper (of 57 replayed search chains at most 34 could reach the top 20, because 23 targets share no word with the query); a hint for failed tool calls (no single cause was large enough to decide with a hint).

## Other levers tried (2026-12-02)

Paired runs with hidden pass checks on tasks cut from this repo. Raw numbers, rules and limits are on [issue 132](https://github.com/chimera-defi/token-reduce-skill/issues/132). "Cost" is tokens at public list prices, not plan quota; terra is priced at its standard tier although it ran on the priority tier. One repo and model-written tasks; the bounded tasks ran twice per arm, the long chains one pair each (three for the budget warning), and the 12 chains share parts, so they are not independent. Candidates, not confirmed savings.

- **Cheaper model for bounded tasks** (43 tasks, run twice per arm): Claude Sonnet 5.5 medium, the control, passed 80 of 86. Claude Haiku 5.5 high passed 82 at 20% of the cost per pass and 2.5 times the seconds per pass. Codex gpt-6.1-terra low passed 83 at 26% of the cost per pass and about the same seconds per pass (34 against 36). Haiku's cost was first computed with an older model's prices, ten times too high, which had put it at CUT on cost; it was corrected after the runs (issue comment, change 6).
- **Routing** (the same runs recombined, not new runs): terra first, then that task's separate Sonnet run when terra's check failed, scored 86 of 86 at 30% of the all-Sonnet cost per pass (both plans' list prices added) and about 9% more seconds per pass. It needs a pass check at the dispatcher. Sending the chains or the hard tasks to Sonnet instead (by size or difficulty label) passed 81 of 86 by the checks and 85 of 86 once the failures of the two checks below are set aside, so these runs do not show whether routing by label helps.
- **Budget warning on long sessions** (headless Sonnet, 12 chains of 24 parts, one pair each, warned against silent): CANNOT TELL. Median cost change -9.6%, short of the -10% set beforehand; 274 against 278 of 288 parts passed, a drop of four where the rule allowed five. Repeated twice on 2026-12-02, both times behind a write wall the first pairs did not have. A second pair per chain, looked at after the first result and so post hoc, read -11.5% with 278 against 280 parts. A third, named the confirming test with its rule written before its first run, read CUT on both of the rule's tests: -4.8%, and 264 against 279 parts. Two warned sessions stopped with 7 and 8 parts undone and gave the spent budget as the reason; without those two pairs the median is about -3.5%, still a cut. Over the three repetitions 4 of 36 warned sessions ended unfinished against none of the 36 silent ones, and in each repetition the largest paired percentage reduction was one of those sessions. The lead is not confirmed. Not built into this repo.
- **Code Mode on long sessions** (interactive Sonnet, the same 12 chains, Code Mode against normal): CUT for these chains. Median cost change +4.9%, lower in 4 of 12; 273 against 276 of 288 parts passed. The 12-01 trial on bounded tasks was also a cut (26 pairs, -3.1%, issue 130).
- **Newer Codex models on the same long chains** (added 2026-12-02; descriptive, one counted run per chain per lane, no verdict rule): by the frozen checks gpt-6.2-astra at xhigh effort passed all 12 chains (288 of 288 parts), astra at high 9 chains (285 parts), gpt-6.2-sol at high 8 (284), sol at xhigh 7 (283), gpt-6.1-terra at low 4 (278) and the silent Sonnet control of the budget-warning runs 3 (278). All 12 parts the 6.2 models failed belong to the one check that is stricter than its brief (next paragraph), and each passes that paragraph's second test on real files. As a sensitivity view, with the failures that pass the second tests set aside (for Sonnet that includes one failure of the second check as well), all four 6.2 lanes pass 12 of 12, terra 8 (283 parts) and Sonnet 9 (285). Median seconds per chain: terra 152, Sonnet 359, astra high 499, sol 612 at both efforts, astra xhigh 660. No cost column: the 6.2 models are not priced here. Conditions are mixed: 43 of the 60 counted Codex runs ran behind a write wall (writes limited to the run's own folder and a few shared tool folders), the other 17 came from the earlier batch without one.
- **Claude models on six of the long chains** (added 2026-12-03 while the Codex account was at its usage limit; one pass, one run per chain per model, rule written first): Opus 5.5 medium and Haiku 5.5 high against a fresh Sonnet 5.5 medium control. All 18 sessions ran behind the write wall under the same one-hour cap and ended normally, so no failure is a cap or a timeout. Opus and Sonnet each passed 137 of 144 parts by the checks (1 chain of 6 each) and 141 and 140 with the second tests of the paragraph below (3 chains each), Opus at 3.0 times Sonnet's list-priced cost and 1.6 times the seconds: no difference shown. Haiku passed 126 parts by the checks and 128 with the second tests (2 chains), at 0.61 times Sonnet's cost and twice the seconds. Every Haiku session compacted its context once (no Opus or Sonnet session did), and three opened their own session record, which the frozen rule voids. Under the rule those three chains drop out for every model, so its own comparison is 3 chains (with the second tests Sonnet 70, Opus 70, Haiku 58 of 72 parts); the six-chain figures above are a post hoc view for all three models and read the same way. The rule tested chains, not parts, and reads "no difference shown" for Haiku too; Haiku's 16 failed parts against Sonnet's 4, with the second tests, are description, not a verdict. All three of Opus's remaining failures are one edge case of one part whose brief can be read two ways; that case was not hand-read. Six chains in one pass cannot show a small difference.
- **Terra at medium effort on the long chains** (added 2026-12-03; descriptive, against a terra-low control run beside it): one complete pass of 12 pairs. With the second tests terra low passed 282 and terra medium 283 of 288 parts, 8 chains each, at about the same seconds (medians 112 and 118): no difference shown, and medium does not close the gap to the 6.2 models above. Six medium runs of that pass read another project's memory file at start-up (why is not established) and are void under the frozen rule; without their pairs the 6 left read 140 and 140 of 144. The Codex harness's own instructions changed that day, so these runs are not like-for-like with the earlier Codex runs. A second pass stopped at the account's usage limit after 6 pairs (142 against 140 of 144, low ahead; two of those pairs void by the same rule) and was not resumed.
- **Not run** (label added 2026-12-03 after a fairness audit of these benches): a run that a usage, spend or rate limit stopped is "not run", never a model failure, and is left out of every count here. Not run: 29 Codex runs on 2026-12-02, when the account first hit its limit partway through the long chains (8 each for sol high, astra high and astra xhigh, 5 for terra low); all 29 ran later the same day, behind the write wall, and the table above counts them, so each lane has a counted run on all 12 chains. Not run: 11 runs of the terra-medium second pass (3 ended on the limit text, 8 never started); they stay not run, which is why that pass stops at 6 pairs.
- **A model that reads the installed skill**: in 10 of its 20 walled long runs gpt-6.2-sol opened the installed copy of this skill, or its agent's own memory file, while solving a task cut from this repo's history. Those runs are void under the rule frozen beforehand; each was rerun once with both hidden, and the counts above use the reruns. No such read was seen in 21 walled astra and terra runs. A bench on a repo whose finished code is installed on the same machine needs that copy hidden, not only write-protected.

**One check was stricter than its brief, a second arguably so** (found after the results were posted, by reading every failed part by hand; issue 132, correction note). One swaps in fake file objects and failed solutions that pass a second test on real files, written afterwards (35 of its 36 failures). One leaves six programs on `PATH` and failed solutions that call `sort` or `cut` (10 of its 15 failures); setting those aside is a judgement call, because the starting script hints that such programs may be missing. Of those 45 failed part-checks, 38 are in Claude runs and 7 in Codex runs. The counts above are by the checks as they were frozen. With the 45 set aside no verdict changes, but the bounded passes become Sonnet 84, Haiku 85 and terra 83 of 86, terra-then-Sonnet stays 86 of 86 (32% of the all-Sonnet cost per pass, 14% more seconds), and the long-chain parts become 282 against 285 (budget warning) and 282 against 282 (Code Mode). An earlier reading on the issue, that Sonnet passed fewer chains and hard tasks than the cheaper models, does not hold once these failures are set aside and is withdrawn.

None of this changed the code here: the levers are choices for whoever dispatches the work.

## History

Until 2026-11-08 this repo also held a qmd backend, an MCP server, telemetry, benchmarks and many hook rules (about 33k lines, 18k of it code). Read the removed plan and report with `git show 4c0b30d^:SHRINK-PLAN.md` and `git show 4c0b30d^:SHRINK-REPORT.md`. The last commit before the rewrite was `ef31569`.
