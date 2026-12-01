# token-reduce

Small helpers that keep agents from scanning whole repos to find one file.

| Piece | What it does |
|---|---|
| `scripts/token-reduce.sh` | `paths` / `snippet`: ranked candidate files for a few query words (rg only) |
| `scripts/token-reduce-{paths,snippet,adaptive}.sh` | symlinks; the name picks the verb (`adaptive` = `paths`) |
| `scripts/symlink-find-hint.py` | Claude Code PreToolUse hook: warns that `find` does not descend a symlinked start dir without a trailing slash |
| `scripts/deploy.sh` | shows diffs (default) or installs (`--apply`) the hook copy and the `~/.local/bin` wrappers |
| `SKILL.md` | the skill text agents see |

## Install / deploy

```bash
ln -s "$PWD" ~/.claude/skills/token-reduce      # once; Codex: ~/.codex/skills/token-reduce
scripts/deploy.sh            # review the diffs
scripts/deploy.sh --apply    # backs up what it replaces to ~/backups/token-reduce-<date>/
```

Then wire the hook once in `~/.claude/settings.json`:

```json
{"matcher": "Bash", "hooks": [{"type": "command",
  "command": "timeout 5 /usr/bin/python3 ~/.claude/hooks/token-reduce/symlink-find-hint.py 2>/dev/null; exit 0"}]}
```

On the live host `~/.claude/skills/token-reduce` points at `.worktrees/main`, a detached checkout. After a merge, run `git -C .worktrees/main checkout --detach origin/main`, then `scripts/deploy.sh --apply`. Running sessions keep their hook config until they restart.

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

## History

Until 2026-11-08 this repo also held a qmd backend, an MCP server, telemetry, benchmarks and many hook rules (about 33k lines, 18k of it code). Usage evidence and the reasons each part was dropped: `SHRINK-PLAN.md` and `SHRINK-REPORT.md`. The old code is at commit `b3f1f89`.
