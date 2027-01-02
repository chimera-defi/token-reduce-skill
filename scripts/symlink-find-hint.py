#!/usr/bin/env python3
"""PreToolUse hook: hint when `find <symlinked dir>` (no trailing slash) returns nothing. Follows a literal `cd DIR` in the command."""
import sys
try:
    raw = sys.stdin.buffer.read()
except BaseException:
    sys.exit(0)
if b"find" not in raw and b"\\u006" not in raw: sys.exit(0)
import bisect, json, os, re, shlex
def expand(p):
    home = os.environ.get("HOME", "")
    p = re.sub(r"^\$\{HOME\}|^\$HOME(?=$|[^A-Za-z0-9_])", lambda m: home, p)
    return os.path.expanduser(p)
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
                v = int(line[j:k], 16)
                out.append(chr(v) if v <= 0x10FFFF else "\ufffd"); j = k; continue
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
        if c == "#" and j == start:
            return None, start
        if c == "\\":
            if j + 1 >= n:
                return None, start
            out.append(line[j + 1]); j += 2; continue
        if c == "$" and j + 1 < n and line[j + 1] in "'\"":
            if line[j + 1] == '"':
                j += 1; continue
            got = ansi_c_word(line, j + 2)
            if got is None:
                return None, start
            out.append(got[0]); j = got[1]; continue
        if c == "'":
            k = line.find("'", j + 1)
            if k < 0:
                return None, start
            out.append(line[j + 1:k]); j = k + 1; continue
        if c == '"':
            k, buf = j + 1, []
            while k < n:
                if line[k] == "\\" and k + 1 < n:
                    if line[k + 1] in '$`"\\\n':
                        buf.append(line[k + 1])
                    else:
                        buf.append(line[k:k + 2])
                    k += 2; continue
                if line[k] == '"':
                    break
                buf.append(line[k]); k += 1
            if k >= n:
                return None, start
            out.append("".join(buf)); j = k + 1; continue
        out.append(c); j += 1
    if j == start or not out:
        return None, start
    return "".join(out), j
ANSI = "\x00"
def heredoc_openers(line, state):
    spans, i, n = [], 0, len(line)
    quote, frames, _ = state
    comment = False
    while i < n:
        c = line[i]
        if quote == ANSI:
            if c == "\\" and i + 1 < n:
                i += 2; continue
            if c == "'":
                quote = None
            i += 1; continue
        if quote == "'":
            if c == "'":
                quote = None
            i += 1; continue
        if c == "\\" and i + 1 < n:
            i += 2; continue
        if quote == '"':
            if c == '"':
                quote = None; i += 1; continue
        else:
            if line.startswith("$'", i):
                quote = ANSI; i += 2; continue
            if c in "'\"":
                quote = c; i += 1; continue
            if c == "#" and (i == 0 or line[i - 1] in " \t\n;&|()"):
                comment = True
                break
        astart = None
        if line.startswith("$((", i):
            astart = i + 3
        elif quote is None and line.startswith("((", i) and (i == 0 or line[i - 1] in " \t\n;&|()"):
            astart = i + 2
        if astart is not None:
            d, j = 2, astart
            while j < n and d:
                d += line[j] == "("; d -= line[j] == ")"; j += 1
            i = j; continue
        if line.startswith("$(", i):
            frames.append([quote, 1]); quote = None; i += 2; continue
        if quote is None and frames and c in "()":
            if c == "(":
                frames[-1][1] += 1
            else:
                frames[-1][1] -= 1
                if frames[-1][1] == 0:
                    quote = frames.pop()[0]
            i += 1; continue
        if quote is None and line.startswith("<<", i):
            if line.startswith("<<<", i):
                i += 3; continue
            j, dash = i + 2, False
            if j < n and line[j] == "-":
                dash = True; j += 1
            while j < n and line[j] in " \t":
                j += 1
            delim, stop = heredoc_word(line, j)
            if delim is not None:
                spans.append((i, stop, delim, dash)); i = stop; continue
        i += 1
    state[0], state[1], state[2] = quote, frames, comment
    return spans
def strip_heredocs(cmd):
    lines, exact, tabs, out, i, state = cmd.split("\n"), {}, {}, [], 0, [None, [], False]
    pending = snapshot = None
    budget = 2000000  # bound heredoc closer scans
    for n, line in enumerate(lines):
        exact.setdefault(line, []).append(n); tabs.setdefault(line.lstrip("\t"), []).append(n)
    consumed = []
    while i < len(lines):
        consumed = []
        snapshot = (state[0], [f[:] for f in state[1]], state[2])
        line = lines[i]
        openers = heredoc_openers(line, state)
        joined = False
        while True:
            trailing = len(line) - len(line.rstrip("\\"))
            if trailing % 2 and state[0] not in ("'", ANSI) and not state[2]:
                pending = line[:-1]
                i += 1
                if i >= len(lines):
                    break
                consumed.append(lines[i])
                line = pending + lines[i]
                heredoc_openers(lines[i], state)
                joined = True
                continue
            break
        if pending is not None and i >= len(lines):
            out.append(pending); pending = None
            break
        pending = None
        if joined:
            if "<<" in line:
                state[0], state[1], state[2] = snapshot[0], [f[:] for f in snapshot[1]], snapshot[2]
                openers = heredoc_openers(line, state)
            else:
                openers = []
        end, spans = i, []
        closed = [False] * len(openers)
        for n_, (start, stop, delim, dash) in enumerate(openers):
            closes = (tabs if dash else exact).get(delim, []); k = bisect.bisect_right(closes, end)
            if k < len(closes):
                end = closes[k]; spans.append((start, stop)); closed[n_] = True; continue
            m, txt = end + 1, None
            while m < len(lines):
                budget -= 1
                if budget < 0:
                    break
                txt = lines[m]
                while txt.endswith("\\") and (len(txt) - len(txt.rstrip("\\"))) % 2 == 1 and m + 1 < len(lines):
                    budget -= 1; txt = txt[:-1] + lines[m + 1]; m += 1
                if (txt.lstrip("\t") if dash else txt) == delim and m > i:
                    end = m; spans.append((start, stop)); closed[n_] = True; break
                m += 1
        if not spans and any(op[2] in consumed for op, cl in zip(openers, closed) if not cl):
            delim2, dash2 = next((op[2], op[3]) for op, cl in zip(openers, closed) if not cl and op[2] in consumed)
            m = i + 1
            while m < len(lines) and not ((lines[m].lstrip("\t") if dash2 else lines[m]) == delim2):
                m += 1
            end = m if m < len(lines) else len(lines) - 1
        if spans:
            parts, prev = [], 0
            for start, stop in spans:
                parts.append(line[prev:start]); prev = stop
            parts.append(line[prev:]); piece = "".join(parts)
        else:
            piece = line
        out.append(piece)
        i = end + 1
    if pending is not None:
        out.append(pending)
    return out
TEXT = re.compile(r"""\\.|\$'(?:\\.|[^'\\])*'|'[^']*'|"(?:\\.|[^"\\])*"|(?<![^\s;&|()])#[^\n]*|[<>]&|[<>]\||&>""", re.S)
STRUCT = str.maketrans("()`$~;", "\x01\x02\x04\x05\x06\x07")
DQUOTE = str.maketrans("()`~;", "\x01\x02\x04\x06\x07"); UNMASK = str.maketrans("\x01\x02\x04\x07", "()`;")
LIT_UNMASK = str.maketrans("\x05\x06", "$~"); SUB = "\x03"
def plain(m):
    s = m.group(0)
    if s[0] == "#":
        return ""
    if s[0] in "<>&":
        if s == ">&":
            return "\x0b"
        if s == "<&":
            return "\x0c"
        if s == ">|":
            return "\x0e"
        return s.replace("&", "")
    if s.startswith("$'"):
        got = ansi_c_word(s, 2); out = []
        for ch in got[0] if got else s[2:-1]:
            ch = ch.translate(STRUCT); out.append("\\" + ch if ch in '"\\' else ch)
        return '"' + "".join(out) + '"'
    if s[0] == "\\":
        c = s[1]
        if c == "$":
            return "\x05"
        if c == "~":
            return "\x06"
        return s.translate(STRUCT)
    if s[0] == "'":
        return s.translate(STRUCT)
    out, buf, i, end = [], [], 1, len(s) - 1
    budget = 4 * (end + 1)
    def flush():
        if buf:
            out.append('"' + "".join(buf) + '"'); buf.clear()
    while i < end:
        c = s[i]
        if c == "\\" and i + 1 < end:
            nxt = s[i + 1]
            buf.append({"$": "\x05", "~": "\\~"}.get(nxt, c + nxt.translate(STRUCT))); i += 2
            continue
        if c == "$" and i + 1 < end and s[i + 1] == "(":
            k, depth = i + 2, 1
            while k < end and depth and budget > 0:
                budget -= 1; ch = s[k]
                if ch == "\\" and k + 1 < end:
                    k += 2; continue
                if ch == "'":
                    q = s.find("'", k + 1, end)
                    if q >= 0:
                        k = q + 1; continue
                depth += ch == "("; depth -= ch == ")"; k += 1
            if depth == 0:
                flush(); out.append("$(" + TEXT.sub(plain, s[i + 2:k - 1]) + ")"); i = k; continue
        if c == "`":
            k = i + 1
            while k < end:
                if s[k] == "\\" and k + 1 < end:
                    k += 2; continue
                if s[k] == "`":
                    break
                k += 1
            if k < end:
                flush(); out.append("`" + TEXT.sub(plain, s[i + 1:k]) + "`"); i = k + 1; continue
        buf.append(c.translate(DQUOTE)); i += 1
    flush(); return "".join(out) if out else '""'
def segments(cmd):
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
            seg.append(t.replace("\x0b", ">&").replace("\x0c", "<&").replace("\x0e", ">|").translate(UNMASK))
    yield seg, ""
LEAD = ("rtk", "proxy", "sudo", "xargs", "env", "time", "nice", "command", "timeout", "nohup",
        "exec", "stdbuf", "setsid", "taskset", "ionice", "strace", "ltrace", "watch", "unshare",
        "prlimit", "flock", "builtin")
CONTROL = ("if", "then", "elif", "else", "while", "until", "do", "{", "!", "coproc")
def function_name(t):
    return t not in CONTROL and re.match(r"^[^\s;&|()<>{}]+$", t) is not None
CONTROL_NOBRACE = tuple(x for x in CONTROL if x != "{")
def lead_words(seg):
    i = 0
    while i < len(seg) and seg[i] in CONTROL_NOBRACE:
        i += 1
    return seg[i:]
def brace_shape(seg):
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
ARRAY = re.compile(r"[A-Za-z_][A-Za-z0-9_]*(?:\[.*\])?\+?=")  # x=() is an empty array; =() and 9=() define functions
def function_form(seg, nxt):
    if len(seg) == 1 and not ARRAY.match(seg[0]) and function_name(seg[0]) and nxt.startswith("()"):
        return "header"
    if len(seg) >= 2 and seg[0] == "function" and function_name(seg[1]):
        if len(seg) >= 3 and seg[2] == "{":
            return "inline"
        return "header"
    return ""
ASSIGN = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
REDIR = re.compile(r"^[0-9]*(?:<<<|<<-|<<|>>|<>|>&|<&|>\||<|>)")
REDIR_WORD = re.compile(r"^[0-9]*(?:<<<|<<-|<<|>>|<>|>&|<&|>\||<|>)$"); DURATION = re.compile(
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
            i += 2 if REDIR_WORD.fullmatch(t) else 1; continue
        break
    return kept + seg[i:]
def leading_redir(seg):
    i = 0
    while i < len(seg):
        if assignment(seg[i]):
            i += 1; continue
        return REDIR.match(seg[i]) is not None
    return False
def lead_redir_targets(seg):
    out, i, skip = [], 0, False
    while i < len(seg) and seg[i] in CONTROL:
        i += 1
    while i < len(seg):
        t = seg[i]
        if skip:
            skip = False; out.append(t); i += 1; continue
        if assignment(t):
            i += 1; continue
        m = re.match(r"^[0-9]*[<>]+", t)
        if m:
            if m.end() == len(t):
                skip = True
            else:
                out.append(t[m.end():])
            i += 1; continue
        m2 = REDIR.match(t)
        if m2:
            rest_t = t[m2.end():]
            op = m2.group(0)
            if rest_t:
                if op in (">&", "<&") and re.fullmatch(r"[0-9-]+|&[0-9-]*", rest_t):
                    pass
                else:
                    out.append(rest_t)
            else:
                skip = True
            i += 1; continue
        break
    return out
def skip_command_wrapper(seg, i):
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
            i += 1; continue
        if t in ("-i", "-0", "-v", "--ignore-environment", "--null", "--debug",
                 "--list-signal-handling") or t in signals:
            i += 1; continue
        if t in ("-u", "-C", "-S") or t in long_one:
            i += 2; continue
        if re.match(r"^-[uCS].", t) or any(t.startswith(x + "=") for x in long_one + signals):
            i += 1; continue
        if t.startswith("-"):
            return None
        break
    return i
def skip_sudo(seg, i):
    i += 1; one_short = "ughpCDRTrtU"; modes = "vleVK"
    one_long = ("--user", "--group", "--host", "--prompt", "--close-from", "--chdir",
                "--chroot", "--command-timeout", "--role", "--type", "--other-user")
    mode_long = ("--version", "--help", "--list", "--validate", "--edit")
    while i < len(seg):
        t = seg[i]
        if t == "--":
            return i + 1
        if assignment(t):
            i += 1; continue
        if t.startswith("--"):
            name = t.split("=", 1)[0]
            if name in mode_long:
                return None
            i += 2 if name in one_long and "=" not in t else 1; continue
        if t.startswith("-") and t != "-":
            advance = 1
            for k, ch in enumerate(t[1:], 1):  # letters up to a value-taking option; its rest is the value
                if ch in modes:
                    return None
                if ch in one_short:
                    advance = 2 if k == len(t) - 1 else 1; break
            i += advance; continue
        break
    return i
def skip_timeout(seg, i):
    i += 1
    while i < len(seg):
        t = seg[i]
        if t == "--":
            i += 1; break
        if t in ("-k", "-s", "--kill-after", "--signal"):
            i += 2; continue
        if t in ("-v", "--verbose", "--foreground", "--preserve-status") or re.match(
                r"^-[ks].", t) or t.startswith(("--kill-after=", "--signal=")):
            i += 1; continue
        if t.startswith("-"):
            return None
        break
    if i < len(seg) and DURATION.fullmatch(seg[i]):
        return i + 1
    return None
def skip_nice(seg, i):
    i += 1
    while i < len(seg):
        t = seg[i]
        if t == "--":
            return i + 1
        if t in ("-n", "--adjustment"):
            i += 2; continue
        if re.match(r"^-(?:\d+|n.+)$", t) or t.startswith("--adjustment="):
            i += 1; continue
        break
    return i
def skip_gnu_time(seg, i):
    i += 1; one = ("-f", "-o", "--format", "--output")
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
                i += 1 if "=" in t else 2; continue
            if t in noarg_long:
                i += 1; continue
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
    for flag in ("-p", "--"):  # the shell keyword takes each once, in this order
        if i < len(seg) and seg[i] == flag:
            i += 1
    return i
def skip_nohup(seg, i):
    i += 1
    if i < len(seg) and seg[i] == "--":
        i += 1
    return i
def skip_xargs(seg, i):
    i += 1; one = ("-a", "-d", "-E", "-I", "-L", "-n", "-P", "-s", "--arg-file", "--delimiter",
           "--max-lines", "--max-args", "--max-procs", "--max-chars", "--process-slot-var")
    noarg = ("-0", "-o", "-p", "-r", "-t", "-x", "-e", "-i", "--null", "--open-tty",
             "--interactive", "--no-run-if-empty", "--verbose", "--exit", "--show-limits")
    while i < len(seg):
        t = seg[i]
        if t == "--":
            return i + 1
        if t in one:
            i += 2; continue
        if t in noarg or any(t.startswith(x + "=") for x in one):
            i += 1; continue
        if t.startswith("--") and t.split("=", 1)[0] in ("--replace", "--eof"):
            i += 1; continue
        if t.startswith("-") and len(t) > 1 and not t.startswith("--"):
            body = t[1:]
            advance = 1
            for k, ch in enumerate(body):
                if ch in "ie":
                    break
                if ch in "adEILnPs":
                    if k == len(body) - 1:
                        advance = 2
                    break
                if ch not in "0oprtxei":
                    return None
            i += advance; continue
        if t.startswith("-"):
            return None
        break
    return i
def skip_exec(seg, i):
    i += 1
    while i < len(seg):
        t = seg[i]
        if t == "--":
            i += 1; break
        if t == "-" or not t.startswith("-"):
            break
        if t == "-a":
            i += 2; continue
        i += 1
    return i
def skip_builtin(seg, i):
    i += 1
    if i < len(seg) and seg[i] == "--":
        i += 1
    return i
def skip_flock(seg, i):
    i = skip_value_flags(seg, i, {"-w", "--timeout", "-E", "--conflict-exit-code", "-c", "--command"})
    if i < len(seg):
        i += 1  # the locked file or directory precedes the command
    return i
def skip_value_flags(seg, i, value):
    i += 1
    while i < len(seg):
        t = seg[i]
        if t == "--":
            i += 1; break
        if t == "-" or not t.startswith("-"):
            break
        base = t.split("=", 1)[0]
        if base in value and "=" not in t:
            i += 2; continue
        if not t.startswith("--") and "=" not in t and len(t) > 1:
            body = t[1:]
            for k, ch in enumerate(body):
                if "-" + ch not in value:
                    continue
                if k == len(body) - 1:
                    i += 2; break
                i += 1; break
            else:
                i += 1
            continue
        i += 1
    return i
SKIP = {"command": skip_command_wrapper, "env": skip_env, "sudo": skip_sudo,
        "timeout": skip_timeout, "nice": skip_nice, "time": skip_time, "xargs": skip_xargs,
        "nohup": skip_nohup, "exec": skip_exec,
        "stdbuf": lambda s, i: skip_value_flags(s, i, {"-o", "-e", "-i", "--output", "--error", "--input"}),
        "setsid": lambda s, i: skip_value_flags(s, i, set()),
        "taskset": lambda s, i: skip_value_flags(s, i, {"-c", "-p", "--cpu-list", "--pid"}),
        "ionice": lambda s, i: skip_value_flags(s, i, {"-c", "-n", "-p", "-P", "-u", "--class", "--classdata", "--pid", "--pgid", "--uid"}),
        "strace": lambda s, i: skip_value_flags(s, i, {"-o", "-e", "-p", "-I", "-a", "--output", "--error", "--attach", "--columns", "--interruptible"}),
        "ltrace": lambda s, i: skip_value_flags(s, i, {"-o", "-e", "-p", "-l", "-L"}),
        "watch": lambda s, i: skip_value_flags(s, i, {"-n", "-q", "--interval", "--equexit"}),
        "unshare": lambda s, i: skip_value_flags(s, i, {"-R", "-w", "-S", "-G", "--root", "--wd", "--setuid", "--setgid"}),
        "prlimit": lambda s, i: skip_value_flags(s, i, {"-p", "-o", "--pid", "--output"}),
        "flock": skip_flock, "builtin": skip_builtin}
FORK = {t for t in LEAD if t not in ("command", "time", "exec", "builtin")}
def command_start(seg, lead_redir):
    i = 0
    while i < len(seg) and assignment(seg[i]):
        i += 1
    external = i > 0 or lead_redir  # assignments and redirects make time external
    while i < len(seg):
        if REDIR.match(seg[i]):
            i += 2 if REDIR_WORD.fullmatch(seg[i]) else 1; continue
        name = os.path.basename(seg[i]); time_external = external or "/" in seg[i]
        if name not in LEAD:
            return i
        if name in ("rtk", "proxy"):
            j = i + 1
        else:
            skip = SKIP.get(name)
            j = None if skip is None else (skip(seg, i, time_external) if name == "time" else skip(seg, i))
        if j is None or j <= i:
            return None
        external = external or name != "time" or time_external; i = j
        # only env, sudo (not after --) and the shell keyword time take VAR=VAL; elsewhere it is the command word
        if name == "env" or (name == "sudo" and i <= len(seg) and seg[i - 1] != "--") or (name == "time" and not time_external):
            while i < len(seg) and assignment(seg[i]):
                i += 1; external = True
    return None
SHELLS = ("bash", "sh", "zsh", "dash", "script")
def shell_c_command(seg, i):
    has_c, j, short = False, i + 1, False
    dash = os.path.basename(seg[i]) == "dash"
    while j < len(seg):
        t = seg[j]
        if t == "--":
            j += 1; break
        if t in ("-", "+"):
            break
        if t.startswith("--"):
            # long options are only legal before the first -/+ cluster; after that
            # bash reports "--: invalid option" and never runs the command string
            if dash or short or t in ("--help", "--version", "--dump-po-strings", "--dump-strings"):
                return None
            j += 2 if t.split("=", 1)[0] in ("--rcfile", "--init-file") and "=" not in t else 1
            continue
        if t.startswith(("-", "+")):
            short = True
            flags = t[1:]
            if "c" in flags:  # +c and -c both read the command string (bash and dash)
                has_c = True
            if "o" in flags or "O" in flags:
                j += 2
            else:
                j += 1
            continue
        break
    if has_c and j < len(seg):
        return seg[j]
    return None
def find_hint(seg, i, cwd):
    j, follows = i + 1, False
    while j < len(seg):
        a = seg[j]
        if a == "--":
            j += 1; break
        if a in ("-L", "-H", "-P"):
            follows = a != "-P"
            j += 1
        elif a == "-D":
            j += 2
        elif a.startswith(("-D", "-O")):
            j += 1
        else:
            break
    if follows:
        return None
    start = j
    while j < len(seg) and (seg[j] == "-" or not seg[j].startswith("-")) and seg[j] not in ("(", "!"):
        j += 1
    end = j
    while j < len(seg):
        a = seg[j]
        j += 1
        if a == "-follow":
            return None
        if re.match(r"^-[LHPDO]", a):
            return None
        if a in ("-exec", "-execdir", "-ok", "-okdir"):
            while j < len(seg):
                j += 1
                if seg[j-1] == ";" or (a.startswith("-exec") and seg[j-2] == "{}" and seg[j-1] == "+"):
                    break
        elif a in ("-name", "-iname", "-path", "-ipath", "-wholename", "-iwholename",
                   "-lname", "-ilname", "-regex", "-iregex", "-printf",
                   "-fprint", "-fprint0", "-fls", "-anewer", "-cnewer",
                   "-samefile", "-user", "-group", "-fstype", "-files0-from") or a.startswith("-newer"):
            j += 1
        elif a == "-fprintf":
            j += 2
    for a in seg[start:end]:
        shown = a.translate(LIT_UNMASK); p = os.path.join(cwd, expand(a).translate(LIT_UNMASK))
        if not p.endswith("/") and os.path.islink(p) and os.path.isdir(p):
            msg = (f"find hint: '{shown}' is a symlink to a directory; find does not descend "
                   f"a symlinked start folder without a trailing slash. Use '{shown}/' or find -L.")
            return {"hookSpecificOutput": {"hookEventName": "PreToolUse", "additionalContext": msg}}
    return None
def cd_cwd(seg, cwd, lone):
    args, skip_next = [], False
    for t in seg[1:]:
        if skip_next:
            skip_next = False; continue
        if REDIR.match(t):
            if REDIR_WORD.fullmatch(t):
                skip_next = True
            continue
        args.append(t)
    physical, endopts, operands, bad = False, False, [], False
    for t in args:
        if not endopts:
            if t == "--":
                endopts = True; continue
            if t != "-" and t.startswith("-") and len(t) > 1:
                for flag in t[1:]:
                    if flag == "P":
                        physical = True
                    elif flag == "L":
                        physical = False
                    elif flag != "e":
                        bad = True
                continue
        endopts = True; operands.append(t)
    if not bad and len(operands) <= 1 and "-" not in operands and not lone:
        part = expand(operands[0] if operands else "~").translate(LIT_UNMASK)
        cwd = os.path.join(cwd, part)
        if "$" not in cwd and SUB not in cwd:
            if physical and os.path.isabs(cwd):
                cwd = os.path.realpath(cwd)
            else:
                cwd = os.path.normpath(cwd)
    return cwd
def redir_fails(op, target, cwd):
    t = expand(target.translate(LIT_UNMASK))
    if "$" in t or SUB in t or not t:
        return True
    p = os.path.join(cwd, t) if not os.path.isabs(t) else t
    p = os.path.normpath(p)
    if "<&" in op:
        return True
    if "<" in op and ">" not in op:
        return not ((os.path.isfile(p) or os.path.isdir(p)) and os.access(p, os.R_OK))
    if ">" in op:
        d = os.path.dirname(p) or "."
        if os.path.isdir(p) or not os.path.isdir(d) or not os.access(d, os.W_OK):
            return True
        if os.path.exists(p) and not os.access(p, os.W_OK):
            return True
        return False
    return True
def safe_target(t, op=""):
    if t in ("/dev/null", "/dev/full", "/dev/zero"):
        return True
    if re.fullmatch(r"&[0-9-]+", t):
        return True
    return op.endswith("&") and re.fullmatch(r"[0-9-]+", t) is not None
def redir_target(toks, i):
    # shlex splits >& / >| into separate tokens; return (target, next_i, fd_dup)
    if i >= len(toks):
        return None, i, False
    t = toks[i]
    if t == "&":
        if i + 1 < len(toks) and re.fullmatch(r"[0-9-]+", toks[i + 1]):
            return None, i + 2, True
        return (toks[i + 1], i + 2, False) if i + 1 < len(toks) else (None, i + 1, True)
    if t == "|":
        return (toks[i + 1], i + 2, False) if i + 1 < len(toks) else (None, i + 1, True)
    return t, i + 1, False
def lead_redir_pairs(seg):
    out, i = [], 0
    while i < len(seg) and seg[i] in CONTROL:
        i += 1
    while i < len(seg):
        t = seg[i]; i += 1
        if assignment(t):
            continue
        m = REDIR.match(t)
        if not m:
            break
        op = m.group(0)
        rest = t[len(op):]
        if "<<" in op:
            if not rest and i < len(seg):
                i += 1
            continue
        tgt, fd = rest, False
        if not tgt:
            tgt, i, fd = redir_target(seg, i)
        if fd or not tgt or safe_target(tgt, op):
            continue
        out.append((op, tgt))
    return out
def cd_redir_can_fail(words, mid, lead_seg, cwd):
    pairs = []
    def scan(toks):
        i = 0
        while i < len(toks):
            t = toks[i]; i += 1
            if assignment(t):
                continue
            m = REDIR.match(t)
            if not m:
                continue
            op = m.group(0)
            rest = t[len(op):]
            if "<<" in op:
                if not rest and i < len(toks):
                    i += 1
                continue
            tgt, fd = rest, False
            if not tgt:
                tgt, i, fd = redir_target(toks, i)
            if fd or not tgt or safe_target(tgt, op):
                continue
            pairs.append((op, tgt))
    scan(words[1:])
    scan(mid)
    for op, rest in lead_redir_pairs(lead_seg):
        if rest and not safe_target(rest, op) and "<<" not in op:
            pairs.append((op, rest))
    return any(redir_fails(op, tgt, cwd) for op, tgt in pairs)
def seg_status(seg, lead_redir, cwd, lone, lead_tg=()):
    words = [w for w in seg]
    neg = 0
    while words and words[0] == "!":
        words = words[1:]; neg += 1
    while words and words[0] in CONTROL:
        words = words[1:]
    words = strip_leading_redirs(words)
    k = 0
    while k < len(words) and assignment(words[k]):
        k += 1
    i = command_start(words, lead_redir)
    if i is None:
        return False, False, False
    name = os.path.basename(words[i])
    chain = words[:i]
    e = next((k for k, t in enumerate(chain) if t == "exec" and (k == 0 or not chain[k - 1].startswith("-") or chain[k - 1] == "--")), None)
    fork = e is not None and any(os.path.basename(t) in FORK for t in chain[:e])
    if e is not None and not fork and not lone:
        okv = True
        if neg % 2: okv = False
        return True, okv, True
    if name in ("exit", "cd") and "nohup" in words[:i]:
        okv = False
        if neg % 2: okv = True
        return True, okv, False
    if name in ("true", ":"):
        okv = True
        if neg % 2: okv = False
        return True, okv, False
    if name == "false":
        okv = False
        if neg % 2: okv = True
        return True, okv, False
    if name == "exit" and not lone:
        rest = words[i + 1:]
        ops = [t for t in rest if t != "--" and not (t.startswith("-") and t != "-" and len(t) > 1)]
        ops = [t for t in ops if t != "-"]
        ok = not ops or ops[0] in ("0", "true")
        if neg % 2: ok = not ok
        return True, ok, True
    if name == "cd" and not lone:
        rest, targets, skip_next, pend, fdwords = [], [], False, ">", []
        for t in words[i + 1:]:
            if skip_next:
                skip_next = False
                if pend.endswith("&"):
                    if re.fullmatch(r"[0-9-]+", t):
                        continue
                    fdwords.append((pend, t))
                else:
                    targets.append(t)
                continue
            m = REDIR.match(t)
            if m:
                op = m.group(0); rest_t = t[len(op):]
                if op.endswith("&"):
                    if rest_t:
                        if re.fullmatch(r"[0-9-]+", rest_t):
                            continue
                        fdwords.append((op, rest_t))
                    else:
                        pend = op; skip_next = True
                    continue
                if rest_t:
                    targets.append(rest_t)
                else:
                    pend = op; skip_next = True
                continue
            rest.append(t)
        ops = [t for t in rest if t != "--" and not (t.startswith("-") and t != "-" and len(t) > 1)]
        ops = [t for t in ops if t != "-"]
        if len(ops) > 1 or "-" in rest:
            return False, False, False
        cwd2 = cd_cwd(words[i:], cwd, lone)
        okv = os.path.isdir(cwd2)
        # a redirection to a file can fail and fail the cd with it
        if okv and any(not safe_target(t) for t in targets + list(lead_tg)):
            return False, False, False
        if okv and any(redir_fails(op, t, cwd) for op, t in fdwords):
            return False, False, False
        if neg % 2: okv = not okv
        return True, okv, False
    return False, False, False
def check(cmd, cwd="", depth=0):
    if depth > 32:
        return None
    cmd = re.sub(r"^\s*rtk\s+(proxy\s+)?", "", cmd)
    stack, sep = [], ""
    dstack = []; gstack = []; bstack = []
    prev_sep, prev_det, prev_ok, dead = "", False, False, False
    prev_skip = False; grp_sc = False; grp_pend = 0
    snap = (False, False)
    fn, fn_pending = None, False
    for seg, nxt in segments(cmd):
        lead_redir = leading_redir(seg)
        pre_seg = seg
        seg = strip_leading_redirs(seg); raw = seg
        for ch in sep:
            if ch == "(":
                stack.append(cwd); dstack.append(dead); gstack.append(grp_sc)
            elif ch == ")" and stack:
                cwd = stack.pop()
                if dstack:
                    dead = dstack.pop()
                if gstack:
                    grp_sc = gstack.pop()
            elif ch == ")":
                if dstack:
                    dead = dstack.pop()
                if gstack:
                    grp_sc = gstack.pop()
        bw = raw
        while bw and bw[0] in CONTROL_NOBRACE:
            bw = bw[1:]
        if bw and bw[0] == "{":
            bstack.append((dead, prev_det, prev_ok, prev_sep))
        if bw and bw[0] == "}" and bstack:
            snap_d, snap_pd, snap_po, snap_ps = bstack.pop()
            piped = any(("|" in s.replace("||", "")) or ("&" in s.replace("&&", "")) for s in (sep, nxt))
            if piped:
                dead, prev_det, prev_ok, prev_sep = snap_d, snap_pd, snap_po, snap_ps
        if grp_pend:
            grp_sc = True
            grp_pend = 0
        lone = "|" in sep.replace("||", "") or re.search("[|&]", nxt.replace("||", "").replace("&&", ""))
        if not prev_skip:
            prev_sep = sep
        prev_skip = False
        sep = nxt; lead = lead_words(raw); opened_inline = False
        if grp_sc:
            continue
        if not raw and nxt and all(c == "(" for c in nxt):
            sc = dead or (prev_det and ((prev_sep == "&&" and not prev_ok) or (prev_sep == "||" and prev_ok)))
            grp_pend = 1 if sc else 0
            prev_skip = True
            continue
        if raw and all(t == "!" for t in raw) and nxt and all(c == "(" for c in nxt):
            sc = dead or (prev_det and ((prev_sep == "&&" and not prev_ok) or (prev_sep == "||" and prev_ok)))
            grp_pend = 1 if sc else 0
            prev_skip = True
            continue
        st_det, st_ok, st_dead = seg_status(raw, lead_redir, cwd, lone, lead_redir_targets(pre_seg))
        if dead or (prev_det and ((prev_sep == "&&" and not prev_ok) or (prev_sep == "||" and prev_ok))):
            if fn is None and not fn_pending:
                fseg2 = lead
                while fseg2 and fseg2[0] in CONTROL:
                    fseg2 = fseg2[1:]
                if fseg2 and function_form(fseg2, nxt) == "header":
                    fn_pending = True
            continue
        if fn is None and not fn_pending:
            if raw != ["}"]:
                if not raw and ")" in prev_sep:
                    snap = (prev_det, prev_ok)
                prev_det, prev_ok = st_det, st_ok
                if not raw and ")" in prev_sep:
                    prev_det, prev_ok = snap
            if st_dead:
                dead = True
        if fn_pending:
            if not lead:
                continue
            fn_pending = False
            if lead[0] == "{":
                fn = {"depth": 0, "cwd": cwd, "stack": list(stack)}
        fseg = lead  # a brace group or control keyword may precede the definition: { ! f() { ... }; }
        while fseg and fseg[0] in CONTROL:
            fseg = fseg[1:]
        if fn is None and fseg:
            form = function_form(fseg, nxt)
            if form == "header":
                fn_pending = True; continue
            if form == "inline":
                fn = {"depth": 1, "cwd": cwd, "stack": list(stack)}; opened_inline = True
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
        while seg and seg[0] in CONTROL:
            seg = seg[1:]
        lead_redir = lead_redir or leading_redir(seg)
        seg = strip_leading_redirs(seg)
        k = 0
        while k < len(seg) and assignment(seg[k]):
            k += 1
        m = k; external = k > 0 or lead_redir
        while m < len(seg):
            if REDIR.match(seg[m]):
                m += 2 if REDIR_WORD.fullmatch(seg[m]) else 1; external = True
            elif seg[m] == "builtin":
                m += 1
                if m < len(seg) and seg[m] == "--":
                    m += 1
                external = True
            elif seg[m] == "command":
                m = skip_command_wrapper(seg, m); external = True
                if m is None:
                    break
            elif seg[m] == "time" and not external:
                m = skip_time(seg, m)
                if m is None:
                    break
                while m < len(seg) and (assignment(seg[m]) or REDIR.match(seg[m])):
                    if assignment(seg[m]):
                        m += 1
                    else:
                        m += 2 if REDIR_WORD.fullmatch(seg[m]) else 1
                    external = True
            else:
                break
        if m is not None and seg[m:m + 1] == ["cd"]:
            if not cd_redir_can_fail(seg[m:], seg[:m], pre_seg, cwd):
                new = cd_cwd(seg[m:], cwd, lone)
                if os.path.isdir(new) or new == cwd:
                    cwd = new
            continue
        i = command_start(seg, lead_redir)
        if i is not None and os.path.basename(seg[i]) in SHELLS:
            script = shell_c_command(seg, i)
            if script is not None:
                inner = check(script.translate(LIT_UNMASK), cwd, depth + 1)
                if inner:
                    return inner
        if i is None or os.path.basename(seg[i]) != "find":
            if i is not None and os.path.basename(seg[i]) == "eval":
                rest = seg[i + 1:]
                while rest and os.path.basename(rest[0]) == "eval":
                    rest = rest[1:]
                inner = check(" ".join(rest).translate(LIT_UNMASK), cwd, depth + 1)
                if inner:
                    return inner
            if i is not None and os.path.basename(seg[i]) in ("-c", "--command") and "flock" in seg[:i]:
                rest = seg[i + 1:]
                while rest:
                    k = command_start(rest, False)
                    if k is None or os.path.basename(rest[k]) not in ("-c", "--command") or "flock" not in rest[:k]:
                        break
                    rest = rest[k + 1:]
                inner = check(" ".join(rest).translate(LIT_UNMASK), cwd, depth + 1)
                if inner:
                    return inner
            continue
        hint = find_hint(seg, i, cwd)
        if hint:
            return hint
try:
    data = json.loads(raw)
    if data.get("tool_name") == "Bash":
        cmd = str((data.get("tool_input") or {}).get("command", ""))
        out = check(cmd, str(data.get("cwd") or "")) if "find" in cmd and len(cmd) <= 20000 else None
        if out:
            print(json.dumps(out)); sys.stdout.flush()
except BaseException:
    try:
        os.dup2(os.open(os.devnull, os.O_WRONLY), sys.stdout.fileno())
    except BaseException:
        pass
sys.exit(0)
