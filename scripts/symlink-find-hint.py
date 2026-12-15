#!/usr/bin/env python3
"""PreToolUse hook: hint when `find <symlinked dir>` (no trailing slash) returns nothing. Follows a literal `cd DIR` in the command."""
import bisect, json, os, re, shlex, sys


def expand(p):
    p = re.sub(r"^\$\{?HOME\}?(?=/|$)", lambda m: os.environ.get("HOME", ""), p)
    return os.path.expanduser(p)


OPEN = re.compile(r"(?<!<)<<(?!<)-?\s*(['\"]?)((?:\\?[\w.-])+)\1")


def strip_heredocs(cmd):  # heredoc bodies are data, not commands
    lines, where, out, i = cmd.split("\n"), {}, [], 0
    for n, line in enumerate(lines):
        where.setdefault(line.strip(), []).append(n)
    while i < len(lines):
        line, end = lines[i], i
        for m in OPEN.finditer(line):
            closes = where.get(m.group(2).replace("\\", ""), [])
            k = bisect.bisect_right(closes, end)
            if k < len(closes):  # an opener that never closes is not a heredoc: `$((1<<3))`
                end = closes[k]
        out.append(OPEN.sub("", line) if end > i else line)
        i = end + 1
    return out


TEXT = re.compile(r"""\\.|'[^']*'|"(?:\\.|[^"\\])*"|(?<![^\s;&|()])#[^\n]*|[<>]&|&>""", re.S)
MASK, UNMASK = str.maketrans("()`", "\x01\x02\x04"), str.maketrans("\x01\x02\x04", "()`")
SUB = "\x03"  # stands for what $( ) or ` ` prints: not known here


def plain(m):  # a quoted or escaped ( ) ` is text; a comment goes; the & of 2>&1 or &> separates nothing
    s = m.group(0)
    return "" if s[0] == "#" else s.replace("&", "") if s[0] in "<>&" else s.translate(MASK)


def segments(cmd):  # yields (words, the separator that ended them); $( ) and ` ` are scopes like ( )
    text = "\n ; ".join(strip_heredocs(cmd))
    ticks = TEXT.sub(plain, text).replace("$(", f" {SUB} ( ").split("`")
    text = ticks[0] + "".join((f" {SUB} ( " if n % 2 else " ) ") + p for n, p in enumerate(ticks[1:], 1))
    lex = shlex.shlex(text, posix=True, punctuation_chars=";&|()")
    lex.whitespace_split, lex.commenters = True, ""
    seg = []
    for t in lex:
        if set(t) <= set(";&|()"):
            yield seg, t
            seg = []
        else:
            seg.append(t.translate(UNMASK))
    yield seg, ""


LEAD = ("rtk", "proxy", "sudo", "xargs", "env", "time", "nice", "command", "timeout")


def check(cmd, cwd=""):
    cmd = re.sub(r"^\s*rtk\s+(proxy\s+)?", "", cmd)
    stack, sep = [], ""
    for seg, nxt in segments(cmd):
        for ch in sep:  # a `cd` inside ( ... ) or $( ... ) ends with it
            if ch == "(":
                stack.append(cwd)
            elif ch == ")" and stack:
                cwd = stack.pop()
        lone = "|" in sep.replace("||", "") or re.search("[|&]", nxt.replace("||", "").replace("&&", ""))
        sep = nxt
        if seg[:1] == ["cd"]:  # later relative paths start from here; `cd -` is left alone
            args = seg[1:]
            d = [t for t in args if not t.startswith("-")]
            # in a pipe or before `&` it runs in a subshell; options alone go home like a bare cd
            bare = all(t in ("-L", "-P", "-e", "--") for t in args)
            if "-" not in args and (d or bare) and not lone:
                cwd = os.path.join(cwd, expand(d[0] if d else "~"))
                if "$" not in cwd and SUB not in cwd:  # an unknown folder stays unknown
                    cwd = os.path.normpath(cwd)  # `..` as bash cd reads it
            continue
        for i, t in enumerate(seg[1:-1], 1):  # recurse into `bash -c '...'`
            if t == "-c" and os.path.basename(seg[i - 1]) in ("bash", "sh", "zsh"):
                inner = check(seg[i + 1], cwd)
                if inner:
                    return inner
        i, wrapped = None, False
        for n, t in enumerate(seg):  # find at command position; a number only counts after a wrapper: `timeout 5 find`
            if os.path.basename(t) == "find" and (
                    n == 0 or seg[n - 1] in LEAD or "=" in seg[n - 1] or wrapped and seg[n - 1].isdigit()):
                i = n
                break
            wrapped = wrapped or os.path.basename(t) in LEAD
        if i is None or any(a in ("-L", "-H", "-follow") for a in seg):
            continue
        for a in seg[i + 1:]:
            if a == "-P":  # the default: never follow symlinks
                continue
            if a.startswith(("-", "(", "!")):
                break
            p = os.path.join(cwd, expand(a))  # a relative path is relative to the call's cwd
            if not p.endswith("/") and os.path.islink(p) and os.path.isdir(p):
                msg = (f"find hint: '{a}' is a symlink to a directory; find does not descend "
                       f"a symlinked start folder without a trailing slash. Use '{a}/' or find -L.")
                return {"hookSpecificOutput": {"hookEventName": "PreToolUse", "additionalContext": msg}}


try:
    data = json.load(sys.stdin)
    if data.get("tool_name") == "Bash":
        cmd = str((data.get("tool_input") or {}).get("command", ""))
        # cheap exits first: this runs before every Bash call; very long commands are skipped
        out = check(cmd, str(data.get("cwd") or "")) if "find" in cmd and len(cmd) <= 20000 else None
        if out:
            print(json.dumps(out))
except BaseException:
    pass
sys.exit(0)
