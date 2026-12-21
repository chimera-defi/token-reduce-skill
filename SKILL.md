---
name: token-reduce
license: MIT
description: "Find where code lives in an unfamiliar repo with one ranked path list before reading files."
triggers:
  - token-reduce
  - find where code lives
---

# token-reduce

When you don't know which file holds something, ask for a short ranked list first, then read only those files.

```bash
token-reduce-paths session send timers     # up to 20 paths, best first
token-reduce-snippet send_message          # top 10 paths + up to 40 file:line hits
```

- Run it from inside the repo. A file whose path matches more of your words ranks first; files whose content matches fill the remaining slots.
- It refuses a search root that is, or contains, `$HOME` or `~/workspace`, and a root inside a private folder in them such as `~/secrets`, `~/workspace/secrets`, `~/workspace/agent-memory`, a `*holdout*` folder or a credential store such as `~/.ssh` (exit 2); `cd` into a repo or set `TOKEN_REDUCE_REPO_ROOT`.
- `No results found.` means nothing matched. Try different words or a symbol name.
- Exit 1 with a `token-reduce:` line on stderr means the search timed out (20 s), `rg` failed, or a temp file could not be created. That is not "nothing matched". With exit 0, a `token-reduce:` warning on stderr means the list may be incomplete: the 20 s cap was hit or `rg` reported an error, and a partial list was printed.
- Exit 3 means `rg` (ripgrep) is not installed; exit 2 means bad usage, an invalid `TOKEN_REDUCE_REPO_ROOT`, an unenterable search root, or a refused folder.
- In Claude Code the built-in Grep and Glob tools are fine for a known name. This helper is for vague, multi-word lookups.
- Repo-relative form: `./scripts/token-reduce-paths.sh <words>`.
