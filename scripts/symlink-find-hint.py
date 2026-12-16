#!/usr/bin/env python3
"""PreToolUse hook: hint when `find <symlinked dir>` (no trailing slash) returns nothing. Follows a literal `cd DIR` in the command."""
import bisect, json, os, re, shlex, sys


def expand(p):
    p = re.sub(r"^\$\{?HOME\}?(?=/|$)", lambda m: os.environ.get("HOME", ""), p)
    return os.path.expanduser(p)


def heredoc_word(line, j):  # parse a heredoc delimiter word with shell quote removal
    n, out, start = len(line), [], j
    while j < n:
        c = line[j]
        if c in " \t\n;&|()<>":
            break
        if c == "#" and j == start:  # a comment, not a delimiter word
            return None, start
        if c == "\\":
            if j + 1 >= n:
                return None, start
            out.append(line[j + 1])
            j += 2
            continue
        if c == "'":
            k = line.find("'", j + 1)
            if k < 0:
                return None, start
            out.append(line[j + 1:k])
            j = k + 1
            continue
        if c == '"':
            k, buf = j + 1, []
            while k < n:
                if line[k] == "\\" and k + 1 < n:
                    if line[k + 1] in '$`"\\\n':
                        buf.append(line[k + 1])
                    else:
                        buf.append(line[k:k + 2])
                    k += 2
                    continue
                if line[k] == '"':
                    break
                buf.append(line[k])
                k += 1
            if k >= n:
                return None, start
            out.append("".join(buf))
            j = k + 1
            continue
        out.append(c)
        j += 1
    if j == start or not out:
        return None, start
    return "".join(out), j


def heredoc_openers(line):  # real, unquoted `<<delim` spans; not `<<<`, quoted text, or arithmetic shifts
    spans, i, n, quote, frames = [], 0, len(line), None, []
    while i < n:
        c = line[i]
        if quote == "'":
            if c == "'":
                quote = None
            i += 1
            continue
        if quote == '"':
            if c == "\\" and i + 1 < n:
                i += 2
                continue
            if c == '"':
                quote = None
                i += 1
                continue
        else:
            if c == "\\" and i + 1 < n:
                i += 2
                continue
            if c in "'\"":
                quote = c
                i += 1
                continue
            if c == "#" and (i == 0 or line[i - 1] in " \t\n;&|()"):
                break
        if line.startswith("$((", i):
            d, j = 2, i + 3
            while j < n and d:
                d += line[j] == "("
                d -= line[j] == ")"
                j += 1
            i = j
            continue
        if quote is None and line.startswith("((", i) and (i == 0 or line[i - 1] in " \t\n;&|()"):
            d, j = 2, i + 2
            while j < n and d:
                d += line[j] == "("
                d -= line[j] == ")"
                j += 1
            i = j
            continue
        if line.startswith("$(", i):
            frames.append([quote, 1])
            quote = None
            i += 2
            continue
        if quote is None and frames and c in "()":
            if c == "(":
                frames[-1][1] += 1
            else:
                frames[-1][1] -= 1
                if frames[-1][1] == 0:
                    quote = frames.pop()[0]
            i += 1
            continue
        if quote is None and line.startswith("<<", i):
            if line.startswith("<<<", i):
                i += 3
                continue
            j, dash = i + 2, False
            if j < n and line[j] == "-":
                dash = True
                j += 1
            while j < n and line[j] in " \t":
                j += 1
            delim, stop = heredoc_word(line, j)
            if delim is not None:
                spans.append((i, stop, delim, dash))
                i = stop
                continue
        i += 1
    return spans


def strip_heredocs(cmd):  # heredoc bodies are data, not commands
    lines, exact, tabs, out, i = cmd.split("\n"), {}, {}, [], 0
    for n, line in enumerate(lines):
        exact.setdefault(line, []).append(n)
        tabs.setdefault(line.lstrip("\t"), []).append(n)
    while i < len(lines):
        line, end, spans = lines[i], i, []
        for start, stop, delim, dash in heredoc_openers(line):
            closes = (tabs if dash else exact).get(delim, [])
            k = bisect.bisect_right(closes, end)
            if k < len(closes):  # an opener that never closes is not a heredoc
                end = closes[k]
                spans.append((start, stop))
        if end > i and spans:
            parts, prev = [], 0
            for start, stop in spans:
                parts.append(line[prev:start])
                prev = stop
            parts.append(line[prev:])
            out.append("".join(parts))
        else:
            out.append(line)
        i = end + 1
    return out


TEXT = re.compile(r"""\\.|'[^']*'|"(?:\\.|[^"\\])*"|(?<![^\s;&|()])#[^\n]*|[<>]&|&>""", re.S)
MASK, UNMASK = str.maketrans("()`", "\x01\x02\x04"), str.maketrans("\x01\x02\x04", "()`")
SUB = "\x03"  # stands for what $( ) or ` ` prints: not known here
LITD = "\x05"  # a dollar made literal by single quotes or a backslash


def plain(m):  # a quoted or escaped ( ) ` is text; a comment goes; the & of 2>&1 or &> separates nothing
    s = m.group(0)
    if s[0] == "#":
        return ""
    if s[0] in "<>&":
        return s.replace("&", "")
    if s == r"\$":
        return LITD
    if s[0] == "'":
        return s.translate(MASK).replace("$", LITD)
    if s[0] == '"':
        return s.replace(r"\$", LITD).translate(MASK)
    return s.translate(MASK)


def substitutions(word):  # $( ) inside a double-quoted word arrives here as text, but still executes
    out, i = [], 0
    while True:
        start = word.find("$(", i)
        if start < 0:
            return out
        if word.startswith("((", start + 1):  # arithmetic expansion does not run commands
            i = start + 3
            continue
        depth, j, quote = 1, start + 2, None
        while j < len(word):
            c = word[j]
            if quote == "'":
                if c == "'":
                    quote = None
            elif quote == '"':
                if c == "\\":
                    j += 1
                elif c == '"':
                    quote = None
            elif c == "\\":
                j += 1
            elif c in "'\"":
                quote = c
            elif c == "(":
                depth += 1
            elif c == ")":
                depth -= 1
                if depth == 0:
                    out.append(word[start + 2:j])
                    break
            j += 1
        if depth:
            return out
        i = j + 1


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
CONTROL = ("if", "then", "elif", "else", "while", "until", "do", "{", "!", "coproc")
DURATION = re.compile(r"\+?(?:(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?|"
                       r"0[xX](?:[0-9a-fA-F]+(?:\.[0-9a-fA-F]*)?|\.[0-9a-fA-F]+)(?:[pP][+-]?\d+)?|"
                       r"[iI][nN][fF](?:[iI][nN][iI][tT][yY])?)[smhd]?")


def check(cmd, cwd=""):
    cmd = re.sub(r"^\s*rtk\s+(proxy\s+)?", "", cmd)
    stack, sep = [], ""
    for seg, nxt in segments(cmd):
        while seg and seg[0] in CONTROL:  # shell grammar keywords are not the command being run
            seg = seg[1:]
        for ch in sep:  # a `cd` inside ( ... ) or $( ... ) ends with it
            if ch == "(":
                stack.append(cwd)
            elif ch == ")" and stack:
                cwd = stack.pop()
        lone = "|" in sep.replace("||", "") or re.search("[|&]", nxt.replace("||", "").replace("&&", ""))
        sep = nxt
        inner_commands = []
        for t in seg:
            inner_commands.extend(substitutions(t))
        seg = [t.replace(LITD, "$") for t in seg]
        for inner in inner_commands:
            out = check(inner, cwd)
            if out:
                return out
        if seg[:1] == ["cd"]:  # later relative paths start from here; `cd -` is left alone
            args = seg[1:]
            d = [t for t in args if not t.startswith("-")]
            physical, endopts, bare = False, False, True
            for t in args:  # the last of -L/-P decides how `..` in the target is read
                if t == "--" and not endopts:
                    endopts = True
                elif not endopts and len(t) > 1 and t.startswith("-") and all(c in "LPe" for c in t[1:]):
                    for c in t[1:]:
                        if c == "P":
                            physical = True
                        elif c == "L":
                            physical = False
                else:
                    bare = False
            # in a pipe or before `&` it runs in a subshell; options alone go home like a bare cd
            if "-" not in args and (d or bare) and not lone:
                cwd = os.path.join(cwd, expand(d[0] if d else "~"))
                if "$" not in cwd and SUB not in cwd:  # an unknown folder stays unknown
                    cwd = os.path.realpath(cwd) if physical else os.path.normpath(cwd)
            continue
        wrapped_prefix, seen_wrapper = [], False
        for t in seg:
            wrapped_prefix.append(seen_wrapper)
            seen_wrapper = seen_wrapper or os.path.basename(t) in LEAD

        def command_position(n):  # wrapper parsing is approximate, but arguments are not commands
            if n == 0:
                return True
            assign = re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", seg[n - 1]) and all(
                re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", seg[k]) or os.path.basename(seg[k]) in LEAD
                for k in range(n - 1))
            duration = DURATION.fullmatch(seg[n - 1])
            return bool(seg[n - 1] in LEAD or assign or wrapped_prefix[n] and duration)

        for i, t in enumerate(seg[1:-1], 1):  # recurse into `bash -c '...'`
            if t == "-c" and os.path.basename(seg[i - 1]) in ("bash", "sh", "zsh") and command_position(i - 1):
                inner = check(seg[i + 1], cwd)
                if inner:
                    return inner
        i = None
        for n, t in enumerate(seg):  # find at command position; a number only counts after a wrapper: `timeout 5 find`
            if os.path.basename(t) == "find" and command_position(n):
                i = n
                break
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
