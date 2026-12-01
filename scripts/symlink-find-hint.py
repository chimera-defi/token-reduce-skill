#!/usr/bin/env python3
"""PreToolUse hook: hint when `find <symlinked dir>` (no trailing slash) returns nothing."""
import json, os, re, shlex, sys


def expand(p):
    p = re.sub(r"^\$\{?HOME\}?(?=/|$)", lambda m: os.environ.get("HOME", ""), p)
    return os.path.expanduser(p)


OPEN = re.compile(r"(?<!<)<<(?!<)-?\s*(['\"]?)([\w.-]+)\1")


def segments(cmd):
    lines, ends, body = [], [], []
    for line in cmd.split("\n"):  # heredoc bodies are data, not commands
        if ends:
            body.append(line)
            ends = ends[line.strip() == ends[0]:]
            body = body if ends else []
            continue
        ends = [m.group(2) for m in OPEN.finditer(line)]
        lines.append(OPEN.sub("", line))
    lines += body  # an opener that never closes was not a heredoc: `$((1<<3))`, a quoted `<<`
    lex = shlex.shlex(re.sub(r"\$\(|`", " ; ", "\n ; ".join(lines)), posix=True, punctuation_chars=";&|()")
    lex.whitespace_split = True
    seg = []
    for t in lex:
        if set(t) <= set(";&|()"):
            yield seg
            seg = []
        else:
            seg.append(t)
    yield seg


LEAD = ("rtk", "proxy", "sudo", "xargs", "env", "time", "nice", "command", "timeout")


def check(cmd):
    cmd = re.sub(r"^\s*rtk\s+(proxy\s+)?", "", cmd)
    for seg in segments(cmd):
        for i, t in enumerate(seg[1:-1], 1):  # recurse into `bash -c '...'`
            if t == "-c" and os.path.basename(seg[i - 1]) in ("bash", "sh", "zsh"):
                inner = check(seg[i + 1])
                if inner:
                    return inner
        i = next((i for i, t in enumerate(seg) if os.path.basename(t) == "find"), None)
        if i and not all(t in LEAD or t[:1] == "-" or t[:1].isdigit() or "=" in t for t in seg[:i]):
            i = None  # `grep -A 3 find dir`: find is an argument there, not the command
        if i is None or any(a in ("-L", "-H", "-follow") for a in seg):
            continue
        for a in seg[i + 1:]:
            if a.startswith(("-", "(", "!")):
                break
            p = expand(a)
            if not p.endswith("/") and os.path.islink(p) and os.path.isdir(p):
                msg = (f"find hint: '{a}' is a symlink to a directory; find does not descend "
                       f"a symlinked start folder without a trailing slash. Use '{a}/' or find -L.")
                return {"hookSpecificOutput": {"hookEventName": "PreToolUse", "additionalContext": msg}}


try:
    data = json.load(sys.stdin)
    if data.get("tool_name") == "Bash":
        cmd = str((data.get("tool_input") or {}).get("command", ""))
        # cheap exits first: this runs before every Bash call; very long commands are skipped
        out = check(cmd) if "find" in cmd and len(cmd) <= 20000 else None
        if out:
            print(json.dumps(out))
except BaseException:
    pass
sys.exit(0)
