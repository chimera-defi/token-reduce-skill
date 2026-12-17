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
CONTROL = ("if", "then", "elif", "else", "while", "until", "do", "{", "!")


def function_name(t):  # bash is permissive here; the following () is what marks a definition
    return t not in CONTROL and re.match(r"^[^\s;&|()<>{}]+$", t) is not None


CONTROL_NOBRACE = tuple(x for x in CONTROL if x != "{")


def lead_words(seg):  # shell grammar keywords before the first real word; keep { and } visible
    i = 0
    while i < len(seg) and seg[i] in CONTROL_NOBRACE:
        i += 1
    return seg[i:]


def brace_shape(seg):  # opens/closes of { ... } groups in command position in this segment
    i, opens = 0, 0
    while i < len(seg):
        if seg[i] == "{":
            opens += 1
        elif seg[i] not in CONTROL_NOBRACE:
            break
        i += 1
    if opens:
        return opens, False
    return 0, i < len(seg) and seg[i] == "}"


def function_form(seg, nxt):  # "header" starts f() or function f; "inline" is function f {
    if len(seg) == 1 and function_name(seg[0]) and nxt.startswith("()"):
        return "header"
    if len(seg) >= 2 and seg[0] == "function" and function_name(seg[1]):
        if len(seg) >= 3 and seg[2] == "{":
            return "inline"
        return "header"
    return ""


def check(cmd, cwd=""):
    cmd = re.sub(r"^\s*rtk\s+(proxy\s+)?", "", cmd)
    stack, sep = [], ""
    fn, fn_pending = None, False  # a function body runs later, if at all; its cwd changes are local
    for seg, nxt in segments(cmd):
        raw = seg
        for ch in sep:  # a `cd` inside ( ... ) or $( ... ) ends with it
            if ch == "(":
                stack.append(cwd)
            elif ch == ")" and stack:
                cwd = stack.pop()
        lone = "|" in sep.replace("||", "") or re.search("[|&]", nxt.replace("||", "").replace("&&", ""))
        sep = nxt

        lead = lead_words(raw)
        opened_inline = False
        if fn_pending:
            if not lead:
                continue
            if lead[0] == "{":
                fn_pending = False
                fn = {"depth": 0, "cwd": cwd, "stack": list(stack)}
            else:  # an if/while/case body is valid but rare; leave the old approximation for those
                fn_pending = False

        if fn is None and lead:
            form = function_form(lead, nxt)
            if form == "header":
                fn_pending = True
                continue
            if form == "inline":
                fn = {"depth": 1, "cwd": cwd, "stack": list(stack)}
                opened_inline = True
                seg = lead[3:]

        if fn is not None and not opened_inline:
            opens, close = brace_shape(raw)
            fn["depth"] += opens
            if close:
                fn["depth"] -= 1
            if fn["depth"] == 0:
                cwd, stack = fn["cwd"], fn["stack"]
                fn = None
                continue

        if not opened_inline:
            seg = raw
        while seg and seg[0] in CONTROL:  # shell grammar keywords are not the command being run
            seg = seg[1:]
        if seg[:1] == ["cd"]:  # later relative paths start from here; `cd -` is left alone
            args, physical, endopts, operands, bad = seg[1:], False, False, [], False
            for t in args:  # bash cd accepts bundled -L/-P/-e only before the folder; the last of -L/-P wins
                if not endopts:
                    if t == "--":
                        endopts = True
                        continue
                    if t != "-" and t.startswith("-") and len(t) > 1:
                        for flag in t[1:]:
                            if flag == "P":
                                physical = True
                            elif flag == "L":
                                physical = False
                            elif flag != "e":
                                bad = True
                        continue
                endopts = True
                operands.append(t)
            # in a pipe or before `&` it runs in a subshell; options alone go home like a bare cd
            if not bad and "-" not in operands and not lone:
                cwd = os.path.join(cwd, expand(operands[0] if operands else "~"))
                if "$" not in cwd and SUB not in cwd:  # an unknown folder stays unknown
                    if physical and os.path.isabs(cwd):
                        cwd = os.path.realpath(cwd)  # -P resolves symlinks before applying ..
                    else:
                        cwd = os.path.normpath(cwd)  # `..` as bash cd reads it
            continue
        for i, t in enumerate(seg[1:-1], 1):  # recurse into `bash -c '...'`
            if t == "-c" and os.path.basename(seg[i - 1]) in ("bash", "sh", "zsh"):
                inner = check(seg[i + 1], cwd)
                if inner:
                    return inner
        i, wrapped = None, False
        for n, t in enumerate(seg):  # find at command position; a number only counts after a wrapper: `timeout 5 find`
            assign = n and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", seg[n - 1]) and all(
                re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", seg[k]) or os.path.basename(seg[k]) in LEAD
                for k in range(n - 1))
            duration = re.fullmatch(r"(?:\d+(?:\.\d*)?|\.\d+)[smhd]?", seg[n - 1])
            if os.path.basename(t) == "find" and (
                    n == 0 or seg[n - 1] in LEAD or assign or wrapped and duration):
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
