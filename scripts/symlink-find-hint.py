#!/usr/bin/env python3
"""PreToolUse hook: hint when `find <symlinked dir>` (no trailing slash) returns nothing. Follows a literal `cd DIR` in the command."""
import sys

try:
    raw = sys.stdin.buffer.read()
except BaseException:
    sys.exit(0)
if b"find" not in raw and b"\\u006" not in raw:
    sys.exit(0)

import bisect, json, os, re, shlex


def expand(p):
    return os.path.expanduser(re.sub(r"^\$\{?HOME\}?(?=/|$)", lambda m: os.environ.get("HOME", ""), p))


def ansi_c_word(line, j):  # j is just past the opening quote of $'...'
    n, out = len(line), []
    simple = {"a": "\a", "b": "\b", "e": "\x1b", "E": "\x1b", "f": "\f", "n": "\n",
              "r": "\r", "t": "\t", "v": "\v", "\\": "\\", "'": "'", '"': '"', "?": "?"}
    while j < n:
        c = line[j]
        if c == "'":
            return "".join(out), j + 1
        if c != "\\" or j + 1 >= n:
            out.append(c); j += 1; continue
        e, j = line[j + 1], j + 2
        if e in simple:
            out.append(simple[e]); continue
        if e in "01234567":
            val, k = int(e, 8), j
            while k < n and k - j < 2 and line[k] in "01234567":
                val = val * 8 + int(line[k]); k += 1
            out.append(chr(val & 0xff)); j = k; continue
        if e in "xuU":
            limit, k = (2 if e == "x" else 4 if e == "u" else 8), j
            while k < n and k - j < limit and line[k] in "0123456789abcdefABCDEF":
                k += 1
            if k > j:
                out.append(chr(int(line[j:k], 16))); j = k; continue
        if e == "c" and j < n:
            out.append(chr(ord(line[j]) & 0x1f)); j += 1; continue
        out.append("\\" + e)
    return None


def heredoc_word(line, j):  # delimiter word after shell quote removal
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
        if c == "$" and j + 1 < n and line[j + 1] in "'\"":  # $'...' / $"..." quoting
            if line[j + 1] == '"':
                j += 1
                continue
            got = ansi_c_word(line, j + 2)
            if got is None:
                return None, start
            out.append(got[0]); j = got[1]; continue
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


ANSI = "\x00"  # $'...' quote state: spans lines and a backslash escapes the next char


def heredoc_openers(line, state):  # real, unquoted `<<delim` spans; not `<<<`, quoted text, or arithmetic shifts
    spans, i, n = [], 0, len(line)
    quote, frames = state
    while i < n:
        c = line[i]
        if quote == ANSI:
            if c == "\\" and i + 1 < n:
                i += 2
                continue
            if c == "'":
                quote = None
            i += 1
            continue
        if quote == "'":
            if c == "'":
                quote = None
            i += 1
            continue
        if c == "\\" and i + 1 < n:
            i += 2
            continue
        if quote == '"':
            if c == '"':
                quote = None
                i += 1
                continue
        else:
            if line.startswith("$'", i):  # ANSI-C quoting: a backslash escapes the next char
                quote = ANSI
                i += 2
                continue
            if c in "'\"":
                quote = c
                i += 1
                continue
            if c == "#" and (i == 0 or line[i - 1] in " \t\n;&|()"):
                break
        astart = None
        if line.startswith("$((", i):
            astart = i + 3
        elif quote is None and line.startswith("((", i) and (i == 0 or line[i - 1] in " \t\n;&|()"):
            astart = i + 2
        if astart is not None:
            d, j = 2, astart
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
    state[0], state[1] = quote, frames
    return spans


def strip_heredocs(cmd):  # heredoc bodies are data, not commands
    lines, exact, tabs, out, i, state = cmd.split("\n"), {}, {}, [], 0, [None, []]
    for n, line in enumerate(lines):
        exact.setdefault(line, []).append(n)
        tabs.setdefault(line.lstrip("\t"), []).append(n)
    while i < len(lines):
        line, end, spans = lines[i], i, []
        for start, stop, delim, dash in heredoc_openers(line, state):
            closes = (tabs if dash else exact).get(delim, [])
            k = bisect.bisect_right(closes, end)
            if k < len(closes):  # an opener that never closes is not a heredoc
                end = closes[k]
                spans.append((start, stop))
        if spans:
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


TEXT = re.compile(r"""\\.|\$'(?:\\.|[^'\\])*'|'[^']*'|"(?:\\.|[^"\\])*"|(?<![^\s;&|()])#[^\n]*|[<>]&|&>""", re.S)
STRUCT = str.maketrans("()`$~", "\x01\x02\x04\x05\x06")  # masked structural chars and quoted $ / ~
DQUOTE = str.maketrans("()`~", "\x01\x02\x04\x06")
UNMASK = str.maketrans("\x01\x02\x04", "()`")
LIT_UNMASK = str.maketrans("\x05\x06", "$~")
SUB = "\x03"  # stands for what $( ) or ` ` prints: not known here


def plain(m):  # a quoted or escaped ( ) ` is text; a comment goes; the & of 2>&1 or &> separates nothing
    s = m.group(0)
    if s[0] == "#":
        return ""
    if s[0] in "<>&":
        return s.replace("&", "")
    if s.startswith("$'"):  # ANSI-C quoting: decode escapes, then keep the result literal
        got = ansi_c_word(s, 2)
        out = []
        for ch in got[0] if got else s[2:-1]:
            ch = ch.translate(STRUCT)
            out.append("\\" + ch if ch in '"\\' else ch)
        return '"' + "".join(out) + '"'
    if s[0] == "\\":
        c = s[1]
        if c == "$":
            return "\x05"  # escaped $ stays literal; keep it from expanding
        if c == "~":
            return "\x06"
        return s.translate(STRUCT)
    if s[0] == "'":  # single quotes: nothing expands, not even $HOME or ~
        return s.translate(STRUCT)
    out, buf, i, end = [], [], 1, len(s) - 1  # double quotes: ~ stays literal; $ expands unless escaped
    budget = 4 * (end + 1)  # cap lookahead over unbalanced $( so a long command cannot stall the hook
    def flush():
        if buf:
            out.append('"' + "".join(buf) + '"')
            buf.clear()
    while i < end:
        c = s[i]
        if c == "\\" and i + 1 < end:
            nxt = s[i + 1]
            buf.append({"$": "\x05", "~": "\\~"}.get(nxt, c + nxt.translate(STRUCT)))
            i += 2
            continue
        if c == "$" and i + 1 < end and s[i + 1] == "(":  # $( ) inside double quotes still runs
            k, depth = i + 2, 1
            while k < end and depth and budget > 0:
                budget -= 1
                ch = s[k]
                if ch == "\\" and k + 1 < end:
                    k += 2
                    continue
                if ch == "'":
                    q = s.find("'", k + 1, end)
                    if q >= 0:
                        k = q + 1
                        continue
                depth += ch == "("
                depth -= ch == ")"
                k += 1
            if depth == 0:
                flush()
                out.append("$(" + TEXT.sub(plain, s[i + 2:k - 1]) + ")")
                i = k
                continue
        if c == "`":  # backticks inside double quotes also run
            k = i + 1
            while k < end:
                if s[k] == "\\" and k + 1 < end:
                    k += 2
                    continue
                if s[k] == "`":
                    break
                k += 1
            if k < end:
                flush()
                out.append("`" + TEXT.sub(plain, s[i + 1:k]) + "`")
                i = k + 1
                continue
        buf.append(c.translate(DQUOTE))
        i += 1
    flush()
    return "".join(out) if out else '""'


def segments(cmd):  # yields (words, ending separator); $( ) and ` ` are scopes like ( )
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


def function_name(t):  # bash is permissive here; the following () is what marks a definition
    return t not in CONTROL and re.match(r"^[^\s;&|()<>{}]+$", t) is not None


CONTROL_NOBRACE = tuple(x for x in CONTROL if x != "{")


def lead_words(seg):  # leading grammar keywords; keep { and } visible
    i = 0
    while i < len(seg) and seg[i] in CONTROL_NOBRACE:
        i += 1
    return seg[i:]


def brace_shape(seg):  # { ... } group opens/closes in command position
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


ASSIGN = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
REDIR = re.compile(r"^[0-9]*(?:<<<|<<-|<<|>>|<>|>&|<&|>\||<|>)")
REDIR_WORD = re.compile(r"^[0-9]*(?:<<<|<<-|<<|>>|<>|>&|<&|>\||<|>)$")
DURATION = re.compile(
    r"(?:\+?(?:(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?"
    r"|0[xX](?:[0-9a-fA-F]+(?:\.[0-9a-fA-F]*)?|\.[0-9a-fA-F]+)(?:[pP][+-]?\d+)?)"
    r"|\+?(?i:inf(?:inity)?))[smhd]?")


def assignment(t):
    return ASSIGN.match(t) is not None


def strip_leading_redirs(seg):
    kept, i = [], 0
    while i < len(seg):
        t = seg[i]
        if assignment(t):
            kept.append(t); i += 1; continue
        if REDIR.match(t):
            i += 2 if REDIR_WORD.fullmatch(t) else 1
            continue
        break
    return kept + seg[i:]


def skip_command_wrapper(seg, i):  # command(1) -v/-V only look up the command; only -p is transparent
    i += 1
    while i < len(seg) and seg[i].startswith("-") and seg[i] != "-":
        if seg[i] == "--":
            return i + 1
        if seg[i] != "-p":
            return None
        i += 1
    return i


def skip_env(seg, i):
    i += 1
    long_one = ("--unset", "--chdir", "--split-string")
    signals = ("--block-signal", "--default-signal", "--ignore-signal")
    while i < len(seg):
        t = seg[i]
        if t == "--":
            return i + 1
        if t == "-" or assignment(t):
            i += 1
            continue
        if t in ("-i", "-0", "-v", "--ignore-environment", "--null", "--debug",
                 "--list-signal-handling") or t in signals:
            i += 1
            continue
        if t in ("-u", "-C", "-S") or t in long_one:
            i += 2
            continue
        if re.match(r"^-[uCS].", t) or any(t.startswith(x + "=") for x in long_one + signals):
            i += 1
            continue
        if t.startswith("-"):
            return None
        break
    return i


def skip_sudo(seg, i):
    i += 1
    one_short = "ughpCDRTrtU"
    modes = "vleVK"
    one_long = ("--user", "--group", "--host", "--prompt", "--close-from", "--chdir",
                "--chroot", "--command-timeout", "--role", "--type", "--other-user")
    mode_long = ("--version", "--help", "--list", "--validate", "--edit")
    while i < len(seg):
        t = seg[i]
        if t == "--":
            return i + 1
        if assignment(t):
            i += 1
            continue
        if t.startswith("--"):
            name = t.split("=", 1)[0]
            if name in mode_long:
                return None
            i += 2 if name in one_long and "=" not in t else 1
            continue
        if t.startswith("-") and t != "-":
            advance = 1
            for k, ch in enumerate(t[1:], 1):  # letters up to a value-taking option; its rest is the value
                if ch in modes:  # validate/list/edit/version modes do not run it
                    return None
                if ch in one_short:
                    advance = 2 if k == len(t) - 1 else 1
                    break
            i += advance
            continue
        break
    return i


def skip_timeout(seg, i):
    i += 1
    while i < len(seg):
        t = seg[i]
        if t == "--":
            i += 1
            break
        if t in ("-k", "-s", "--kill-after", "--signal"):
            i += 2
            continue
        if t in ("-v", "--verbose", "--foreground", "--preserve-status") or re.match(
                r"^-[ks].", t) or t.startswith(("--kill-after=", "--signal=")):
            i += 1
            continue
        if t.startswith("-"):
            return None
        break
    if i < len(seg) and DURATION.fullmatch(seg[i]):
        return i + 1
    return None


def skip_nice(seg, i):
    i += 1
    t = seg[i] if i < len(seg) else ""
    if t in ("-n", "--adjustment"):
        return i + 2
    if re.match(r"^-(?:\d+|n.+)$", t) or t.startswith("--adjustment="):
        return i + 1
    return i


def skip_gnu_time(seg, i):  # unknown forms fail closed
    i += 1
    one = ("-f", "-o", "--format", "--output")
    noarg_long = ("--append", "--portability", "--quiet", "--verbose")
    while i < len(seg):
        t = seg[i]
        if t == "--":
            return i + 1
        if t == "-" or not t.startswith("-"):
            break
        if t in ("-h", "-V", "--help", "--version"):
            return None
        if t.startswith("--"):
            name = t.split("=", 1)[0]
            if name in one:
                i += 1 if "=" in t else 2
                continue
            if t in noarg_long:
                i += 1
                continue
            return None
        advance = 1
        for k, ch in enumerate(t[1:], 1):
            if ch in "hV":
                return None
            if ch in "fo":
                if k == len(t) - 1:
                    advance = 2
                break
            if ch not in "apqv":
                return None
        i += advance
    return i


def skip_time(seg, i, external=False):
    if external:
        return skip_gnu_time(seg, i)
    i += 1
    while i < len(seg) and seg[i] == "-p":
        i += 1
    return i


def skip_xargs(seg, i):  # unknown forms fail closed
    i += 1
    one = ("-a", "-d", "-E", "-I", "-L", "-n", "-P", "-s", "--arg-file", "--delimiter",
           "--max-lines", "--max-args", "--max-procs", "--max-chars", "--process-slot-var")
    noarg = ("-0", "-o", "-p", "-r", "-t", "-x", "-e", "-i", "--null", "--open-tty",
             "--interactive", "--no-run-if-empty", "--verbose", "--exit", "--show-limits")
    while i < len(seg):
        t = seg[i]
        if t == "--":
            return i + 1
        if t in one:
            i += 2
            continue
        if t in noarg or re.match(r"^-[adEILnPs].", t) or any(t.startswith(x + "=") for x in one):
            i += 1
            continue
        if t.startswith("-"):
            return None
        break
    return i


SKIP = {"command": skip_command_wrapper, "env": skip_env, "sudo": skip_sudo,
        "timeout": skip_timeout, "nice": skip_nice, "time": skip_time, "xargs": skip_xargs}


def command_start(seg):
    i = 0
    while i < len(seg) and assignment(seg[i]):
        i += 1
    external = False  # once an external runner executes, `time` is GNU time rather than the shell keyword
    while i < len(seg):
        name = os.path.basename(seg[i])
        time_external = external or "/" in seg[i]
        if name not in LEAD:
            return i
        if name in ("rtk", "proxy"):
            j = i + 1
        else:
            skip = SKIP.get(name)
            j = None if skip is None else (skip(seg, i, time_external) if name == "time" else skip(seg, i))
        if j is None or j <= i:
            return None
        external = external or name != "time" or time_external
        i = j
        while i < len(seg) and assignment(seg[i]):
            i += 1
    return None


SHELLS = ("bash", "sh", "zsh")


def shell_c_command(seg, i):
    has_c, j = False, i + 1
    while j < len(seg):
        t = seg[j]
        if t == "--":
            j += 1
            break
        if t in ("-", "+"):
            break
        if t.startswith("--"):
            if t in ("--help", "--version", "--dump-po-strings", "--dump-strings"):
                return None
            j += 2 if t.split("=", 1)[0] in ("--rcfile", "--init-file") and "=" not in t else 1
            continue
        if t.startswith(("-", "+")):
            flags = t[1:]
            if t[0] == "-" and "c" in flags:
                has_c = True
            if t[0] == "-" and ("o" in flags or "O" in flags):
                j += 2
            else:
                j += 1
            continue
        break
    if has_c and j < len(seg):
        return seg[j]
    return None


def find_hint(seg, i, cwd):  # the hint for a symlinked find starting point, if any
    j = i + 1
    while j < len(seg):  # find globals before the starting points: -P is the default, -D/-O take a value
        a = seg[j]
        if a == "-P":
            j += 1
        elif a == "-D":
            j += 2
        elif a.startswith(("-D", "-O")):
            j += 1
        else:
            break
    for a in seg[j:]:
        if a.startswith(("-", "(", "!")):
            break
        shown = a.translate(LIT_UNMASK)
        p = os.path.join(cwd, expand(a).translate(LIT_UNMASK))  # a relative path is relative to the call's cwd
        if not p.endswith("/") and os.path.islink(p) and os.path.isdir(p):
            msg = (f"find hint: '{shown}' is a symlink to a directory; find does not descend "
                   f"a symlinked start folder without a trailing slash. Use '{shown}/' or find -L.")
            return {"hookSpecificOutput": {"hookEventName": "PreToolUse", "additionalContext": msg}}
    return None


def cd_cwd(seg, cwd, lone):
    args, skip_next = [], False
    for t in seg[1:]:  # redirections are not cd operands
        if skip_next:
            skip_next = False
            continue
        if re.match(r"^[0-9]*[<>]", t):
            if re.fullmatch(r"[0-9]*[<>]+", t):
                skip_next = True
            continue
        args.append(t)
    physical, endopts, operands, bad = False, False, [], False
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
    if not bad and len(operands) <= 1 and "-" not in operands and not lone:
        part = expand(operands[0] if operands else "~").translate(LIT_UNMASK)
        cwd = os.path.join(cwd, part)
        if "$" not in cwd and SUB not in cwd:  # an unknown folder stays unknown
            if physical and os.path.isabs(cwd):
                cwd = os.path.realpath(cwd)  # -P resolves symlinks before applying ..
            else:
                cwd = os.path.normpath(cwd)  # `..` as bash cd reads it
    return cwd


def check(cmd, cwd=""):
    cmd = re.sub(r"^\s*rtk\s+(proxy\s+)?", "", cmd)
    stack, sep = [], ""
    fn, fn_pending = None, False  # a function body runs later, if at all; its cwd changes are local
    for seg, nxt in segments(cmd):
        seg = strip_leading_redirs(seg)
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
            fn_pending = False
            if lead[0] == "{":
                fn = {"depth": 0, "cwd": cwd, "stack": list(stack)}
            # an if/while/case body is valid but rare; leave the old approximation for those

        if fn is None and lead:
            form = function_form(lead, nxt)
            if form == "header":
                fn_pending = True
                continue
            if form == "inline":
                fn = {"depth": 1, "cwd": cwd, "stack": list(stack)}
                opened_inline = True

        if fn is not None:
            if not opened_inline:
                opens, close = brace_shape(raw)
                fn["depth"] += opens
                if close:
                    fn["depth"] -= 1
            if fn["depth"] == 0:
                cwd, stack = fn["cwd"], fn["stack"]
                fn = None
            continue

        while seg and seg[0] in CONTROL:  # shell grammar keywords are not the command being run
            seg = seg[1:]
        k = 0
        while k < len(seg) and assignment(seg[k]):
            k += 1
        m = k  # builtin/command/time in front of cd still runs the cd itself
        external = False  # after command/builtin, `time` is the time program, not the shell keyword
        while m < len(seg) and seg[m] in ("builtin", "command", "time"):
            if seg[m] == "builtin":
                m += 1
                external = True
            elif seg[m] == "command":
                m = skip_command_wrapper(seg, m)
                external = True
            elif external:
                break
            else:
                m = skip_time(seg, m)
            if m is None:
                break
        if m is not None and seg[m:m + 1] == ["cd"]:  # later relative paths start from here; `cd -` is left alone
            cwd = cd_cwd(seg[m:], cwd, lone)
            continue
        i = command_start(seg)
        if i is not None and os.path.basename(seg[i]) in SHELLS:  # recurse into `bash -c '...'`
            script = shell_c_command(seg, i)
            if script is not None:
                inner = check(script.translate(LIT_UNMASK), cwd)
                if inner:
                    return inner
        # only find's own -L/-H/-follow count: `sudo -H` or `xargs -L 1` before find follow nothing
        if i is None or os.path.basename(seg[i]) != "find" or any(a in ("-L", "-H", "-follow") for a in seg[i + 1:]):
            continue
        hint = find_hint(seg, i, cwd)
        if hint:
            return hint


try:
    data = json.loads(raw)
    if data.get("tool_name") == "Bash":
        cmd = str((data.get("tool_input") or {}).get("command", ""))
        # cheap exits first: this runs before every Bash call; very long commands are skipped
        out = check(cmd, str(data.get("cwd") or "")) if "find" in cmd and len(cmd) <= 20000 else None
        if out:
            print(json.dumps(out))
            sys.stdout.flush()
except BaseException:
    try:  # a closed stdout must not make the hook fail or print at shutdown
        os.dup2(os.open(os.devnull, os.O_WRONLY), sys.stdout.fileno())
    except BaseException:
        pass
sys.exit(0)
