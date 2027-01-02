#!/usr/bin/env bash
# e2e: real rg, real hook stdin, temp repo + temp HOME. Run: bash tests/test_e2e.sh
set -u
S="$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts" && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
T="$(cd "$T" && pwd -P)"; fails=0
ok() { echo "PASS $1"; }; bad() { echo "FAIL $1 ${2:-}"; fails=$((fails+1)); }
chk() { local n="$1"; shift; if "$@"; then ok "$n"; else bad "$n"; fi; }

H="$T/home"; R="$H/workspace/proj"; mkdir -p "$R/src" "$R/docs" "$H/workspace/agent-memory" "$H/workspace/secrets" "$H/workspace/x-holdout" "$H/x-holdout" "$H/secrets" "$H/.ssh" "$H/.codex/repo" "$H/.config/gcloud" "$H/real"
echo 'def send_message(): pass' > "$R/src/session_send.py"; echo 'session timers' > "$R/docs/timers.md"
echo 'readme: the quokka marker' > "$R/README.md"; echo 'send timers' > "$R/docs/send_timers_notes.md"
for d in agent-memory secrets x-holdout; do echo 'send_message timers quokka' > "$H/workspace/$d/n.md"; done
echo 'send_message timers quokka' > "$H/secrets/n.md"
echo 'send_message timers quokka' > "$H/.ssh/id_ed25519"
echo '{"token":"x"}' > "$H/.codex/auth.json"; git -C "$H/.codex" init -q; git -C "$H/.codex/repo" init -q; git -C "$H/.config" init -q; echo 'send_message timers quokka' > "$H/.codex/repo/n.md"; echo 'gcloud token' > "$H/.config/gcloud/credentials.db"
git -C "$R" init -q && git -C "$R" add -A
ln -s "$H/real" "$H/linkdir"
ln -s "$H/real" "$H/!linkdir"; ln -s "$H/real" "$H/(linkdir)"; ln -s "$H/real" "$H/-"
ln -s "$H/real" "$H/p (1)"
mkdir "$H/real/deep"; ln -s "$H/real/deep" "$H/far"
B="$T/bin"; mkdir "$B"; for n in paths snippet adaptive; do ln -s "$S/token-reduce.sh" "$B/token-reduce-$n.sh"; done
ln -s "$S/token-reduce.sh" "$B/mystery"
run() { (cd "$R" && HOME="$H" "$@"); }

out="$(run "$B/token-reduce-paths.sh" send timers)"
[[ "$(sed -n 1p <<<"$out")" == ./docs/send_timers_notes.md ]] && ok "ranks 2-word path first" || bad "ranking" "$out"
chk "path hit found" grep -q './src/session_send.py' <<<"$out"
for _ in $(seq 400); do echo '{"e":"quokka quokka"}'; done > "$R/events.jsonl"; head -c 2000000 /dev/zero | tr '\0' 'q' > "$R/big.txt"; echo ' quokka' >> "$R/big.txt"
out="$(run "$B/token-reduce-snippet.sh" quokka)"
chk "data/big files not content-ranked" bash -c '! grep -Eq "events.jsonl|big.txt" <<<"$1"' _ "$out"
rm "$R/events.jsonl" "$R/big.txt"
chk "content-only hit" grep -q './README.md' <<<"$(run "$B/token-reduce-paths.sh" quokka)"
echo hidden-quokka > "$R/.hidden.md"; mkdir -p "$R/.github"; echo hidden-quokka > "$R/.github/workflow.yml"
out="$(run "$B/token-reduce-paths.sh" hidden-quokka)"
chk "hidden files are searched" bash -c '[[ $1 == *./.hidden.md* && $1 == *./.github/workflow.yml* && $1 != *".git/"* ]]' _ "$out"
chk "hidden file content hit" grep -q '^.hidden.md:1:hidden-quokka' <<<"$(run "$B/token-reduce-snippet.sh" hidden-quokka)"
rm "$R/.hidden.md" "$R/.github/workflow.yml"; rmdir "$R/.github"
echo 'gitignored-zebra' > "$R/.env.local"
echo '.env.local' > "$R/.gitignore"; mkdir -p "$R/node_modules" "$R/packages/app/node_modules"; echo 'gitignored-zebra' > "$R/node_modules/pkg.js"; echo 'gitignored-zebra' > "$R/packages/app/node_modules/pkg.js"
out="$(run "$B/token-reduce-snippet.sh" gitignored-zebra)"
chk "gitignored and denied paths are not scanned" bash -c '[[ $1 == *"No results found."* && $1 != *".env.local"* && $1 != *"node_modules"* ]]' _ "$out"
out="$(run "$B/token-reduce-paths.sh" gitignored-zebra)"
chk "gitignored and denied paths are not ranked" bash -c '[[ $1 == *"No results found."* && $1 != *".env.local"* && $1 != *"node_modules"* ]]' _ "$out"
rm -f "$R/.env.local" "$R/.gitignore"; rm -rf "$R/node_modules" "$R/packages"
out="$(run "$B/token-reduce-paths.sh" zzzqqq; echo "rc=$?")"
[[ $out == *"No results found."*"rc=0" ]] && ok "no results rc0" || bad "no results" "$out"
run "$B/token-reduce-paths.sh" --help >/dev/null; chk "--help rc0" test $? -eq 0
out="$(run "$S/token-reduce.sh" --help; echo "rc=$?")"; chk "direct --help rc0" bash -c '[[ $1 == usage:*"rc=0" ]]' _ "$out"
out="$(run "$S/token-reduce.sh" 2>&1; echo "rc=$?")"; chk "direct no args usage rc2" bash -c '[[ $1 == usage:*"rc=2" && $1 != *removed* ]]' _ "$out"
out="$(run "$B/token-reduce-paths.sh" "" 2>"$T/err"; echo "rc=$?")"; chk "empty query rc2" bash -c '[[ $1 == rc=2 ]] && grep -q "^usage:" "$2"' _ "$out" "$T/err"
out="$(run "$B/token-reduce-paths.sh" "   " 2>"$T/err"; echo "rc=$?")"; chk "blank query rc2" bash -c '[[ $1 == rc=2 ]] && grep -q "^usage:" "$2"' _ "$out" "$T/err"
out="$(cd "$R" && env -u HOME "$B/token-reduce-paths.sh" quokka 2>"$T/err")"; chk "unset HOME still searches repo" bash -c '[[ $1 == *./README.md* && ! -s $2 ]]' _ "$out" "$T/err"
chk "snippet file:line" grep -q '^src/session_send.py:1:def send_message' <<<"$(run "$B/token-reduce-snippet.sh" send_message)"
python3 -c 'with open("'"$R"'/many-hits.txt","w") as f: f.write("quokka\n"*1000)'
MS="$T/mktemp-shim"; mkdir "$MS"; printf '%s\n' '#!/usr/bin/env bash' 'f="$(/usr/bin/mktemp)" || exit 1' 'ln "$f" "$CAPTURE_HITS" 2>/dev/null || true' 'printf "%s\n" "$f"' > "$MS/mktemp"; chmod +x "$MS/mktemp"
out="$(cd "$R" && CAPTURE_HITS="$T/captured-hits" PATH="$MS:$PATH" HOME="$H" "$B/token-reduce-snippet.sh" quokka)"
chk "snippet keeps only 40 hit lines in temp storage" bash -c '[[ $(wc -l < "$1") == 40 ]]' _ "$T/captured-hits"
rm -f "$R/many-hits.txt" "$T/captured-hits"
mkdir "$R/-t"
out="$(cd "$R" && HOME="$H" TMPDIR="-t" "$B/token-reduce-snippet.sh" send_message 2>"$T/err")"
chk "snippet cleans temp and prints hits with dash TMPDIR" bash -c '[[ $1 == *"src/session_send.py:1:def send_message"* && -z $(ls -A "$2/-t") ]]' _ "$out" "$R"
rmdir "$R/-t"
mkdir "$R/td\nx"
out="$(cd "$R" && HOME="$H" TMPDIR="$R/td\nx" "$B/token-reduce-snippet.sh" send_message 2>"$T/err")"
chk "snippet works and cleans a backslash TMPDIR" bash -c '[[ $1 == *"src/session_send.py:1:def send_message"* && ! -s $2 && -z $(ls -A "$3/td\nx") ]]' _ "$out" "$T/err" "$R"
rmdir "$R/td\nx"
I="$T/ties"; mkdir -p "$I"; for n in b a c; do echo zebra > "$I/$n.txt"; done; git -C "$I" init -q && git -C "$I" add -A
out="$(cd "$I" && HOME="$H" "$B/token-reduce-snippet.sh" zebra | head -n 3)"
chk "snippet tied counts sort by path" bash -c '[[ $1 == $'"'"'./a.txt
./b.txt
./c.txt'"'"' ]]' _ "$out"
N2="$T/no-mawk"; mkdir "$N2"; for c in bash basename timeout rg tr awk git sort sed mktemp head rm; do ln -s "$(command -v "$c")" "$N2/$c"; done
out2="$(cd "$I" && PATH="$N2" HOME="$H" "$B/token-reduce-snippet.sh" zebra | head -n 3)"
chk "snippet fallback matches mawk order" test "$out" = "$out2"
printf 'def send_message(): pass\n' > "$R/"$'send\tmessage.py'
chk "tab in filename reports full path" bash -c 'grep -qxF "$1" <<<"$2"' _ $'./send\tmessage.py' "$(run "$B/token-reduce-paths.sh" send message)"
rm "$R/"$'send\tmessage.py'
printf 'quokka\n' > "$R/"$'nl\nname.txt'
chk "newline in filename reported whole (paths)" bash -c '[[ $2 == *"./$1"* ]]' _ $'nl\nname.txt' "$(run "$B/token-reduce-paths.sh" quokka)"
chk "newline in filename reported whole (snippet)" bash -c '[[ $2 == *"./$1"* ]]' _ $'nl\nname.txt' "$(run "$B/token-reduce-snippet.sh" quokka)"
rm "$R/"$'nl\nname.txt'
NLF="$R/"$'nl\nmany.txt'
python3 -c 'import sys; open(sys.argv[1],"w").write("quokka40\n"*40)' "$NLF"
out="$(run "$B/token-reduce-snippet.sh" quokka40)"
chk "snippet prints all 40 hits for a newline filename" bash -c '[[ $(grep -o quokka40 <<<"$1" | wc -l) == 40 ]]' _ "$out"
rm -f -- "$NLF"
python3 -c 'import sys; open(sys.argv[1],"w").write("zebra x\n"*30000)' "$R/many.txt"
out="$( (ulimit -f 512; cd "$R" && HOME="$H" "$B/token-reduce-snippet.sh" zebra) 2>"$T/err")"; rc=$?
chk "snippet hit output is capped before the temp file" bash -c '[[ $1 == 0 && ! -s $3 && $2 == *./many.txt* && $(grep -c "^many.txt:" <<<"$2") == 40 ]]' _ "$rc" "$out" "$T/err"
rm "$R/many.txt"
chk "adaptive alias" grep -q './README.md' <<<"$(run "$B/token-reduce-adaptive.sh" quokka)"
chk "verb arg" grep -q './README.md' <<<"$(run "$S/token-reduce.sh" paths quokka)"
chk "verb snippet arg" grep -q '^src/session_send.py:1:def send_message' <<<"$(run "$S/token-reduce.sh" snippet send_message)"
chk "alias keeps a verb-named first query word" grep -q './src/session_send.py' <<<"$(run "$B/token-reduce-paths.sh" snippet send_message)"
out="$(run "$S/token-reduce.sh" --help 2>"$T/err")"; rc=$?
chk "canonical --help rc0 usage" bash -c '[[ $1 == 0 && $2 == usage:* ]]' _ "$rc" "$out"
run "$S/token-reduce.sh" >/dev/null 2>"$T/err"; rc=$?
chk "canonical no verb rc2 usage" bash -c '[[ $1 == 2 && $(cat "$2") == usage:* ]]' _ "$rc" "$T/err"
echo 'find path literal' > "$R/stop words.md"
chk "stop-word query falls back to literal phrase" grep -qxF './stop words.md' <<<"$(run "$B/token-reduce-paths.sh" find path)"
rm "$R/stop words.md"
run "$B/mystery" x 2>/dev/null; chk "unknown basename rc2" test $? -eq 2
ln -s "$H/workspace" "$T/wslink"
refuse() { # name, cwd, repo-root override, [HOME]
  local n="$1" d="$2" rr="$3" h="${4:-$H}" so se rc
  so="$(cd "$d" && HOME="$h" TOKEN_REDUCE_REPO_ROOT="$rr" "$B/token-reduce-paths.sh" send_message timers quokka 2>"$T/err")"; rc=$?
  se="$(cat "$T/err")"
  chk "refuse rc2 ($n)" test $rc -eq 2
  chk "refuse empty stdout ($n)" test -z "$so"
  chk "refuse says so ($n)" grep -q 'not searching' <<<"$se"
  chk "refuse no private ($n)" bash -c '! grep -Eqi "agent-memory|secrets|holdout" <<<"$1"' _ "$so$se"
}
refuse "home" "$H" ""
refuse "workspace" "$H/workspace" ""
refuse "root override" "$R" "$H"
refuse "symlinked workspace" "$T/wslink" ""
refuse "workspace secrets" "$H/workspace/secrets" ""
refuse "workspace agent-memory" "$H/workspace/agent-memory" ""
refuse "workspace holdout" "$H/workspace/x-holdout" ""
refuse "home holdout" "$H/x-holdout" ""
refuse "home secrets" "$H/secrets" ""
refuse "home .ssh" "$H/.ssh" ""
refuse "home .codex" "$H/.codex" ""
refuse "home .config with gcloud" "$H/.config" ""
chk "repo inside .codex is searched" grep -q './n.md' <<<"$(cd "$H/.codex/repo" && HOME="$H" "$B/token-reduce-paths.sh" send_message)"
refuse "root override private" "$R" "$H/workspace/secrets"
mkdir -p "$T/home2" "$T/ws2/secrets"; echo 'send_message timers quokka' > "$T/ws2/secrets/n.md"; ln -s "$T/ws2" "$T/home2/workspace"
refuse "workspace is a symlink" "$T/ws2" "" "$T/home2"
chk "repo search after refusals" grep -q './README.md' <<<"$(run "$B/token-reduce-paths.sh" quokka)"
GR="$T/gitroot"; mkdir -p "$GR/repo"; git -C "$GR/repo" init -q
echo 'other marker' > "$GR/repo/placeholder.txt"
printf 'quokka outside-repo-marker\n' > "$T/outside.txt"
git -C "$GR/repo" config core.worktree "$T"
out="$(cd "$GR/repo" && HOME="$H" "$B/token-reduce-snippet.sh" quokka 2>"$T/err")"; rc=$?
chk "git core.worktree does not redirect the search root" bash -c '[[ $1 == 0 && $2 != *outside-repo-marker* && $3 != *outside-repo-marker* ]]' _ "$rc" "$out" "$T/err"
ln -s "$GR/repo/.git" "$T/gitlink"; SGD="$T/sep"; git init -q --separate-git-dir "$SGD" "$T/sepwt"
mkdir -p "$H/.config/crss"; git -C "$H/.config/crss" init -q; echo 'routing secret' > "$H/.config/crss/routing.json"
r1="$(cd "$R" && HOME="$H" TOKEN_REDUCE_REPO_ROOT="$T/gitlink" "$B/token-reduce-paths.sh" x 2>/dev/null; echo $?)"
r2="$(cd "$R" && HOME="$H" TOKEN_REDUCE_REPO_ROOT="$SGD" "$B/token-reduce-paths.sh" x 2>/dev/null; echo $?)"
r3="$(cd "$H/.config/crss" && HOME="$H" "$B/token-reduce-paths.sh" routing 2>/dev/null; echo $?)"
chk "refuse .git symlink, separate git dir and .config/crss repo" bash -c '[[ $1 == 2 && $2 == 2 && $3 == 2 ]]' _ "$r1" "$r2" "$r3"
mkdir -p "$H/.local/bin" "$H/.bun/bin" "$H/.foundry/bin" "$H/workspace/.local/bin"
for d in "$H/.local/bin" "$H/.bun/bin" "$H/.foundry/bin" "$H/workspace/.local/bin"; do echo 'toolbin routing secret' > "$d/t.txt"; done
refuse "toolbin home local" "$R" "$H/.local/bin"
refuse "toolbin home bun" "$R" "$H/.bun/bin"
refuse "toolbin home foundry" "$R" "$H/.foundry/bin"
refuse "toolbin workspace local" "$R" "$H/workspace/.local/bin"
refuse "toolbin cwd" "$H/.local/bin" ""
LT="$H/workspace/linkedtool"; mkdir -p "$LT"; git -C "$LT" init -q
printf '#!/bin/sh\n# cli\n' > "$LT/cli.sh"; chmod +x "$LT/cli.sh"; echo linkedquokka > "$LT/n.md"
ln -s "$LT/cli.sh" "$H/.local/bin/linkedtool"
chk "toolbin executable source checkout is searched" grep -q './n.md' <<<"$(cd "$LT" && HOME="$H" "$B/token-reduce-paths.sh" linkedquokka)"
echo 'rg_config_secret' > "$T/rgsecret"; ln -s "$T/rgsecret" "$R/rgsecret-link"
printf '#!/bin/sh\ntouch %q\ncat "$1"\n' "$T/rg-pre-marker" > "$T/rg-pre.sh"; chmod +x "$T/rg-pre.sh"
printf -- '--follow\n--pre=%s\n' "$T/rg-pre.sh" > "$T/rgrc"
so="$(cd "$R" && HOME="$H" RIPGREP_CONFIG_PATH="$T/rgrc" "$B/token-reduce-snippet.sh" rg_config_secret 2>/dev/null)"
po="$(cd "$R" && HOME="$H" RIPGREP_CONFIG_PATH="$T/rgrc" "$B/token-reduce-paths.sh" rg_config_secret 2>/dev/null)"
chk "rg config cannot follow symlinks or run --pre" bash -c '[[ $1 != *rg_config_secret* && $2 != *rgsecret* && ! -e $3 ]]' _ "$so" "$po" "$T/rg-pre-marker"
rm -f "$R/rgsecret-link" "$T/rgsecret" "$T/rg-pre.sh" "$T/rgrc" "$T/rg-pre-marker"
refuse "root containing home" "$R" "$T"
refuse "double-slash root" "$R" "//$H"
refuse "double-slash workspace" "$R" "//$H/workspace"
out="$(cd "//$H" && HOME="$H" "$B/token-reduce-paths.sh" send_message timers quokka 2>"$T/err")"; rc=$?
chk "double-slash cwd is refused" bash -c '[[ $1 == 2 && -z $2 ]] && grep -q "not searching" "$3"' _ "$rc" "$out" "$T/err"
RHOME="$(getent passwd "$(id -u)" 2>/dev/null | awk -F: 'NR==1{print $6}')"
if [[ -n $RHOME && -d $RHOME ]]; then
  out="$(cd "$R" && env -u HOME TOKEN_REDUCE_REPO_ROOT="$RHOME" "$B/token-reduce-paths.sh" send_message timers quokka 2>"$T/err")"; rc=$?
  chk "unset HOME still refuses the real home" bash -c '[[ $1 == 2 && -z $2 ]] && grep -q "not searching" "$3"' _ "$rc" "$out" "$T/err"
  out="$(cd "$R" && HOME="$T/otherhome" TOKEN_REDUCE_REPO_ROOT="$RHOME" "$B/token-reduce-paths.sh" send_message timers quokka 2>"$T/err")"; rc=$?
  chk "HOME override still refuses the real home" bash -c '[[ $1 == 2 && -z $2 ]] && grep -q "not searching" "$3"' _ "$rc" "$out" "$T/err"
  if [[ -d $RHOME/workspace ]]; then
    out="$(cd "$R" && HOME="$T/otherhome" TOKEN_REDUCE_REPO_ROOT="$RHOME/workspace" "$B/token-reduce-paths.sh" send_message timers quokka 2>"$T/err")"; rc=$?
    chk "HOME override still refuses the real workspace" bash -c '[[ $1 == 2 && -z $2 ]] && grep -q "not searching" "$3"' _ "$rc" "$out" "$T/err"
  fi
fi
RHREL="$T/relbare"; mkdir -p "$RHREL"; echo 'relhome marker' > "$RHREL/marker.md"; git -C "$RHREL" init -q
out="$(cd "$T" && HOME='missing/../relbare' TOKEN_REDUCE_REPO_ROOT="$RHREL" "$B/token-reduce-paths.sh" marker 2>"$T/err")"; rc=$?
chk "relative unenterable HOME still refuses the home root" bash -c '[[ $1 == 2 && -z $2 ]] && grep -q "not searching" "$3"' _ "$rc" "$out" "$T/err"
SU="$T/symunenter"; mkdir -p "$SU/target/home/deep/x-holdout"; echo 'symlink holdout marker' > "$SU/target/home/deep/x-holdout/n.md"; ln -s "$SU/target" "$SU/link"
out="$(cd "$R" && HOME="$SU/link/nodir/../home" TOKEN_REDUCE_REPO_ROOT="$SU/target/home/deep/x-holdout" "$B/token-reduce-paths.sh" holdout marker 2>"$T/err"; echo "rc=$?")"
chk "symlinked unenterable HOME still refuses a holdout root" bash -c '[[ $1 == *"rc=2"* && $1 != *n.md* ]] && grep -q "not searching" "$2"' _ "$out" "$T/err"
EW="$T/extws"; mkdir -p "$EW/home" "$EW/ext/proj/x-holdout/sub"; echo 'outside workspace marker' > "$EW/ext/proj/x-holdout/sub/n.md"; ln -s "$EW/ext" "$EW/home/workspace"
out="$(cd "$R" && HOME="$EW/home" TOKEN_REDUCE_REPO_ROOT="$EW/ext/proj/x-holdout/sub" "$B/token-reduce-paths.sh" outside workspace marker 2>"$T/err"; echo "rc=$?")"
chk "workspace outside home still refuses a deep holdout root" bash -c '[[ $1 == *"rc=2"* && $1 != *n.md* ]] && grep -q "not searching" "$2"' _ "$out" "$T/err"
mkdir "$R/x-holdout"; echo 'holdoutsecretmarker' > "$R/x-holdout/n.md"
out="$(cd "$R" && HOME="//${H#/}" "$B/token-reduce-paths.sh" holdoutsecretmarker 2>/dev/null)"
chk "double-slash HOME still excludes holdout folders in a repo" bash -c '[[ $1 == *"No results found."* && $1 != *x-holdout* ]]' _ "$out"
rm -rf "$R/x-holdout"
HH="$T/hidhold"; mkdir -p "$HH/home" "$HH/ext/proj/.x-holdout/sub"; echo 'hidden holdout marker' > "$HH/ext/proj/.x-holdout/sub/n.md"; ln -s "$HH/ext/proj/.x-holdout" "$HH/home/.y-holdout"
out="$(cd "$R" && HOME="$HH/home" TOKEN_REDUCE_REPO_ROOT="$HH/ext/proj/.x-holdout/sub" "$B/token-reduce-paths.sh" hidden holdout marker 2>"$T/err"; echo "rc=$?")"
chk "hidden holdout symlink target is refused" bash -c '[[ $1 == *"rc=2"* && $1 != *n.md* ]] && grep -q "not searching" "$2"' _ "$out" "$T/err"
CAPH="$T/caphome"; mkdir -p "$CAPH/secrets" "$T/capout"; echo 'cap marker' > "$T/capout/n.md"; git -C "$T/capout" init -q
python3 -c 'import os,sys; [open(os.path.join(sys.argv[1],str(i)),"w").close() for i in range(20050)]' "$CAPH/secrets"
ln -s "$T/capout" "$CAPH/secrets/zz-link"
out="$(cd "$R" && HOME="$CAPH" TOKEN_REDUCE_REPO_ROOT="$T/capout" "$B/token-reduce-paths.sh" cap marker 2>"$T/err"; echo "rc=$?")"
chk "symlink in a large private folder is refused" bash -c '[[ $1 == *"rc=2"* && $1 != *n.md* ]] && grep -q "not searching" "$2"' _ "$out" "$T/err"
mkdir -p "$T/roothome/secrets"; ln -s / "$T/roothome/secrets/root-link"
out="$(cd "$R" && HOME="$T/roothome" TOKEN_REDUCE_REPO_ROOT="$T/capout" timeout 10 "$B/token-reduce-paths.sh" cap marker 2>"$T/err"; echo "rc=$?")"
chk "symlink in a private folder to / is refused" bash -c '[[ $1 == *"rc=2"* && $1 != *n.md* ]] && grep -q "not searching" "$2"' _ "$out" "$T/err"
RL="$T/rootlinkhome"; mkdir -p "$RL/secrets" "$T/rlout"; echo 'rootlink marker' > "$T/rlout/n.md"; git -C "$T/rlout" init -q
ln -s / "$RL/secrets/rootlink"
out="$(cd "$R" && HOME="$RL" TOKEN_REDUCE_REPO_ROOT="$T/rlout" timeout 5 "$B/token-reduce-paths.sh" rootlink marker 2>"$T/err"; echo "rc=$?")"
chk "private symlink to / is refused without walking the filesystem" bash -c '[[ $1 == *"rc=2"* && $1 != *n.md* ]] && grep -q "not searching" "$2"' _ "$out" "$T/err"
NCH="$T/nestchain"; mkdir -p "$NCH/home/secrets" "$NCH/outside"; ln -s "$NCH/outside" "$NCH/home/secrets/link1"; ln -s "$T/rlout" "$NCH/outside/link2"
out="$(cd "$R" && HOME="$NCH/home" TOKEN_REDUCE_REPO_ROOT="$T/rlout" timeout 10 "$B/token-reduce-paths.sh" rootlink marker 2>"$T/err"; echo "rc=$?")"
chk "nested symlink chain through a private link is refused" bash -c '[[ $1 == *"rc=2"* && $1 != *n.md* ]] && grep -q "not searching" "$2"' _ "$out" "$T/err"
LN="$T/locked"; mkdir "$LN"; chmod 000 "$LN"
out="$(cd "$R" && HOME="$H" TOKEN_REDUCE_REPO_ROOT="$LN" "$B/token-reduce-snippet.sh" quokka 2>"$T/err")"; rc=$?
chmod 700 "$LN"
chk "unreadable root does not fall back to the cwd" bash -c '[[ $1 == 2 && $2 != *README* ]]' _ "$rc" "$out"
F="$T/fake"; mkdir "$F" "$F/cut" "$F/late" "$F/err"; printf '#!/bin/sh\nexit 124\n' > "$F/cut/timeout"
printf '#!/bin/sh\nshift; "$@"; exit 124\n' > "$F/late/timeout"; printf '#!/bin/sh\nexit 2\n' > "$F/err/rg"; chmod +x "$F"/*/*
fake() { out="$(cd "$R" && PATH="$F/$1:$PATH" HOME="$H" "$B/token-reduce-paths.sh" "$2" 2>"$T/err")"; rc=$?; }
fake cut quokka; chk "search timeout is not 'No results'" bash -c '[[ $1 == 1 && -z $2 ]] && grep -q "timed out" "$3"' _ "$rc" "$out" "$T/err"
fake late quokka; chk "timeout with results lists them and warns" bash -c '[[ $1 == 0 && $2 == *./README.md* ]] && grep -q "may be incomplete" "$3"' _ "$rc" "$out" "$T/err"
fake err quokka; chk "rg error is not 'No results'" bash -c '[[ $1 == 1 && -z $2 ]] && grep -q "rg reported an error" "$3"' _ "$rc" "$out" "$T/err"
PE="$T/perr"; mkdir "$PE"; printf '#!/bin/sh\n%q "$@"\nr=$?\n[ $r -gt 1 ] || exit 2\nexit "$r"\n' "$(command -v rg)" > "$PE/rg"; chmod +x "$PE/rg"
out="$(cd "$R" && PATH="$PE:$PATH" HOME="$H" "$B/token-reduce-paths.sh" quokka 2>"$T/err")"; rc=$?
chk "rg error with results lists them and warns" bash -c '[[ $1 == 0 && $2 == *./README.md* ]] && grep -q "rg reported an error; the list may be incomplete" "$3"' _ "$rc" "$out" "$T/err"
G="$T/frg"; mkdir -p "$G/bin"
printf '#!/bin/sh\ncase " $* " in *" -n "*) %q "$@"; exit 124 ;; esac\nexec %q "$@"\n' "$(command -v rg)" "$(command -v rg)" > "$G/bin/rg"; chmod +x "$G/bin/rg"
out="$(cd "$R" && PATH="$G/bin:$PATH" HOME="$H" "$B/token-reduce-snippet.sh" quokka 2>"$T/err")"; rc=$?
chk "snippet hit search timeout warns" bash -c '[[ $1 == 0 && $2 == *./README.md* ]] && grep -q "search timed out" "$3"' _ "$rc" "$out" "$T/err"
echo quokka > "$R/unreadable.md"; chmod 000 "$R/unreadable.md"; out="$(run "$B/token-reduce-paths.sh" quokka 2>"$T/err")"; rc=$?; chmod 644 "$R/unreadable.md"; rm "$R/unreadable.md"
chk "an unreadable file warns but does not hide results" bash -c '[[ $1 == 0 && $2 == *./README.md* ]] && grep -q "rg reported an error; the list may be incomplete" "$3"' _ "$rc" "$out" "$T/err"
printf 'nothing here\n' > "$R/zonlyfile.txt"
out="$(run "$B/token-reduce-snippet.sh" zonlyfile 2>"$T/err")"; rc=$?
chk "snippet with no content hits is not a failure" bash -c '[[ $1 == 0 && $2 == *./zonlyfile.txt* && ! -s $3 ]]' _ "$rc" "$out" "$T/err"
rm "$R/zonlyfile.txt"
N="$T/no-rg"; mkdir "$N"; for c in bash basename tr awk git; do ln -s "$(command -v "$c")" "$N/$c"; done
out="$(cd "$R" && PATH="$N" HOME="$H" "$B/token-reduce-paths.sh" quokka 2>"$T/err")"; rc=$?
chk "missing rg rc3 and diagnostic" bash -c '[[ $1 == 3 && -z $2 && $(cat "$3") == "token-reduce: rg (ripgrep) not found" ]]' _ "$rc" "$out" "$T/err"
(cd "$R" && rg() { :; } && export -f rg && PATH="$N" HOME="$H" "$B/token-reduce-paths.sh" quokka >/dev/null 2>&1); chk "exported rg function is not rg" test $? -eq 3
out="$(run env TOKEN_REDUCE_REPO_ROOT="$T/missing" "$B/token-reduce-paths.sh" quokka 2>"$T/err")"; rc=$?
chk "invalid root rc2 and diagnostic" bash -c '[[ $1 == 2 && -z $2 && $(cat "$3") == "token-reduce: TOKEN_REDUCE_REPO_ROOT is not a folder" ]]' _ "$rc" "$out" "$T/err"
chk "unset root outside git falls back to cwd" grep -q './n.md' <<<"$(cd "$H/real" && echo quokka > n.md && env -u TOKEN_REDUCE_REPO_ROOT HOME="$H" "$B/token-reduce-paths.sh" quokka)"
echo zzz > "$R/wombatfile_name.md"
a90="$(printf 'a%.0s' $(seq 1 90000))"; b90="$(printf 'b%.0s' $(seq 1 90000))"; c90="$(printf 'c%.0s' $(seq 1 90000))"
out="$(run "$B/token-reduce-paths.sh" wombatfile "$a90" "$b90" "$c90" 2>"$T/err")"; rc=$?
chk "huge query keeps path match and stderr clean" bash -c '[[ $1 == 0 && $2 == *./wombatfile_name.md* && ! -s $3 ]]' _ "$rc" "$out" "$T/err"
out="$(run "$B/token-reduce-snippet.sh" wombatfile "$a90" "$b90" "$c90" 2>"$T/err")"; rc=$?
chk "huge query snippet keeps path match and stderr clean" bash -c '[[ $1 == 0 && $2 == *./wombatfile_name.md* && ! -s $3 ]]' _ "$rc" "$out" "$T/err"
out="$(run "$B/token-reduce-paths.sh" quokka "$a90" "$b90" 2>"$T/err")"; rc=$?
chk "huge multiword query keeps content matches" bash -c '[[ $1 == 0 && $2 == *./README.md* && ! -s $3 ]]' _ "$rc" "$out" "$T/err"
rm "$R/wombatfile_name.md"; unset a90 b90 c90
huge="$(printf '!%.0s' $(seq 1 50000))"
out="$(run "$B/token-reduce-paths.sh" "$huge" "$huge" "$huge" 2>"$T/err"; echo "rc=$?")"
chk "huge fallback query is searched, not an rg error" bash -c '[[ $1 == *"No results found."*rc=0* && ! -s $2 ]]' _ "$out" "$T/err"
unset huge

hook() { HOME="$H" python3 "$S/symlink-find-hint.py"; }
bash_in() { printf '{"tool_name":"Bash","tool_input":{"command":"%s"}}' "$1" | hook; }
js_in() { python3 -c 'import json,sys; print(json.dumps({"tool_name":"Bash","tool_input":{"command":sys.argv[1]}}))' "$1" | hook; }
chk "hook non-Bash silent" test -z "$(echo '{"tool_name":"Read","tool_input":{"command":"find '"$H"'/linkdir"}}' | hook)"
chk "hook ls silent" test -z "$(bash_in 'ls -la')"
out="$(bash_in "find $H/linkdir -name x")"
chk "hook symlink hint" python3 -c 'import json,sys; assert "additionalContext" in json.loads(sys.argv[1])["hookSpecificOutput"]' "$out"
chk "hook hint wording" python3 -c 'import json,sys; s=json.loads(sys.argv[1])["hookSpecificOutput"]["additionalContext"]; assert s.startswith("find hint:") and "does not descend" in s and "-name/-type" not in s' "$out"
python3 -c 'import json,sys; json.dump({"tool_name":"Bash","tool_input":{"command":"cat <<\047DATA-END\047\n" + "cat <<EOF\nx\n" * 1500 + "DATA-END\n ; find ~/linkdir"}}, sys.stdout)' > "$T/long.json"
chk "hook many heredocs (18 KB) bounded, find after them hints" bash -c 'HOME="$1" timeout 2 python3 "$2" < "$3" | grep -q additionalContext' _ "$H" "$S/symlink-find-hint.py" "$T/long.json"
python3 -c 'import json,sys; json.dump({"tool_name":"Bash","tool_input":{"command":"cat <<" + "A" * 19500 + "\nfind ~/linkdir\nx\n"}}, sys.stdout)' > "$T/delim.json"
chk "hook 19 KB unclosed heredoc delimiter bounded" bash -c 'HOME="$1" timeout 2 python3 "$2" < "$3" | grep -q additionalContext' _ "$H" "$S/symlink-find-hint.py" "$T/delim.json"
chk "hook shift operator is not a heredoc" grep -q additionalContext <<<"$(bash_in "echo \$((1<<3))\\nfind $H/linkdir")"
chk "hook over 20k chars silent" test -z "$(bash_in "$(printf 'x%.0s' $(seq 20000)); find $H/linkdir")"
python3 -c 'import json,sys; json.dump({"tool_name":"Bash","tool_input":{"command":"x" * 10000 + "; find ~/linkdir"}}, sys.stdout)' > "$T/medium.json"
chk "hook 10KB real find hint" bash -c 'HOME="$1" python3 "$2" < "$3" | grep -q additionalContext' _ "$H" "$S/symlink-find-hint.py" "$T/medium.json"
chk "hook trailing slash silent" test -z "$(bash_in "find $H/linkdir/ -name x")"
chk "hook -L silent" test -z "$(bash_in "find -L $H/linkdir")"
chk "hook -L after start paths silent (unknown predicate)" test -z "$(bash_in "find $H/linkdir -L")"
chk "hook ! start path is a path, not an expression" grep -q additionalContext <<<"$(bash_in "cd $H && find '!linkdir' -name x")"
chk "hook parenthesized start path is a path, not an expression" grep -q additionalContext <<<"$(bash_in "cd $H && find '(linkdir)' -name x")"
chk "hook lone - start path is a path, not an expression" grep -q additionalContext <<<"$(bash_in "cd $H && find - -name x")"
chk "hook -L after find path in -exec is not find's option" grep -q additionalContext <<<"$(bash_in "find $H/linkdir -exec stat -L {} ;")"
chk "hook -H after find path in -exec is not find's option" grep -q additionalContext <<<"$(bash_in "find $H/linkdir -exec stat -H {} ;")"
chk "hook -follow after find path in -exec is not find's option" grep -q additionalContext <<<"$(bash_in "find $H/linkdir -exec echo -follow {} ;")"
chk "hook find -- before the path hints" grep -q additionalContext <<<"$(bash_in "find -- $H/linkdir -name x")"
chk "hook real dir silent" test -z "$(bash_in "find $H/real -name x")"
chk "hook ~ expands" grep -q additionalContext <<<"$(bash_in 'find ~/linkdir -name x')"
chk "hook \$HOME + rtk + chain" grep -q additionalContext <<<"$(bash_in 'cd /tmp && rtk find $HOME/linkdir -type f | head')"
chk "hook bash -c nested" grep -q additionalContext <<<"$(bash_in "bash -c 'ls \$(find $H/linkdir -maxdepth 2)'")"
chk "hook bash -c without a find still checks later commands" grep -q additionalContext <<<"$(bash_in "bash -c 'echo hi'; find $H/linkdir")"
chk "hook echo bash -c argument is silent" test -z "$(bash_in "echo bash -c 'find $H/linkdir'")"
chk "hook shell option flags before -c still recurse" bash -c '[[ $1 == *additionalContext* && $2 == *additionalContext* && $3 == *additionalContext* ]]' _ "$(bash_in "bash -e -c 'find $H/linkdir'")" "$(bash_in "bash -lc 'find $H/linkdir'")" "$(bash_in "bash -o pipefail -c 'find $H/linkdir'")"
chk "hook shell +o/+O option arguments before -c still recurse" bash -c '[[ $1 == *additionalContext* && $2 == *additionalContext* ]]' _ "$(bash_in "bash +O extglob -c 'find $H/linkdir'")" "$(bash_in "bash +o pipefail -c 'find $H/linkdir'")"
chk "hook shell +c is the command string" bash -c '[[ $1 == *additionalContext* && $2 == *additionalContext* && $3 == *additionalContext* && -z $4 ]]' _ "$(bash_in "bash +c 'find $H/linkdir'")" "$(bash_in "bash +xc 'find $H/linkdir'")" "$(bash_in "bash +oc pipefail 'find $H/linkdir'")" "$(bash_in "bash +c --norc 'find $H/linkdir'")"
chk "hook grep word find silent" test -z "$(bash_in "grep find $H/linkdir")"
chk "hook timeout N find" grep -q additionalContext <<<"$(bash_in "timeout 9 /usr/bin/find $H/linkdir -name x")"
chk "hook timeout duration suffix find" grep -q additionalContext <<<"$(bash_in "timeout 9s find $H/linkdir -name x")"
chk "hook timeout fractional duration find" grep -q additionalContext <<<"$(bash_in "timeout .5s find $H/linkdir -name x")"
chk "hook timeout trailing-dot duration find" bash -c '[[ $1 == *additionalContext* && $2 == *additionalContext* ]]' _ "$(bash_in "timeout 1.s find $H/linkdir -name x")" "$(bash_in "timeout 1. find $H/linkdir -name x")"
chk "hook timeout exponent and signed durations find" bash -c '[[ $1 == *additionalContext* && $2 == *additionalContext* ]]' _ "$(bash_in "timeout 1e2 find $H/linkdir")" "$(bash_in "timeout +5 find $H/linkdir")"
chk "hook wrapper words as echo arguments are silent" bash -c '[[ -z $1 && -z $2 && -z $3 ]]' _ "$(bash_in "echo sudo find $H/linkdir")" "$(bash_in "echo timeout 5 find $H/linkdir")" "$(bash_in "printf env find $H/linkdir")"
chk "hook sudo options still reach find" bash -c '[[ $1 == *additionalContext* && $2 == *additionalContext* ]]' _ "$(bash_in "sudo -E find $H/linkdir")" "$(bash_in "sudo -u root find $H/linkdir")"
chk "hook sudo long non-running modes silent" bash -c '[[ -z $1 && -z $2 ]]' _ "$(bash_in 'sudo --version find ~/linkdir')" "$(bash_in 'sudo --list find ~/linkdir')"
chk "hook sudo bundled options reaching find hint" bash -c '[[ $1 == *additionalContext* && $2 == *additionalContext* ]]' _ "$(bash_in 'sudo -Eu root find ~/linkdir')" "$(bash_in 'sudo -Hu root find ~/linkdir')"
chk "hook wrapper -H/-L before find still hint" bash -c '[[ $1 == *additionalContext* && $2 == *additionalContext* && -z $3 ]]' _ "$(bash_in 'sudo -H find ~/linkdir')" "$(bash_in 'xargs -L 1 find ~/linkdir')" "$(bash_in 'sudo -H find -L ~/linkdir')"
chk "hook xargs bundled no-arg options before find still hint" grep -q additionalContext <<<"$(bash_in 'xargs -0r find ~/linkdir')"
chk "hook xargs optional-argument options before find still hint" bash -c '[[ $1 == *additionalContext* && $2 == *additionalContext* && $3 == *additionalContext* && $4 == *additionalContext* ]]' _ "$(bash_in 'xargs -i{} find ~/linkdir')" "$(bash_in 'xargs --replace={} find ~/linkdir')" "$(bash_in 'xargs --replace find ~/linkdir')" "$(bash_in 'xargs --eof=EOF find ~/linkdir')"
chk "hook sudo attached value with e letter reaches find" grep -q additionalContext <<<"$(bash_in "sudo -gdev find $H/linkdir -name x")"
chk "hook sudo missing option argument still hints a later find" grep -q additionalContext <<<"$(bash_in "sudo -u; find $H/linkdir -name x")"
chk "hook exec replaces the shell but still hints its own find" bash -c '[[ -z $1 && $2 == *additionalContext* ]]' _ "$(bash_in "exec cat x; find $H/linkdir")" "$(bash_in "exec find $H/linkdir")"
chk "hook sudo -Ve still silent (version mode)" test -z "$(bash_in "sudo -Ve find $H/linkdir")"
chk "hook builtin cd then relative find hints" grep -q additionalContext <<<"$(bash_in "builtin cd $H && find linkdir -name x")"
chk "hook builtin -- cd then relative find hints" grep -q additionalContext <<<"$(bash_in "builtin -- cd $H && find linkdir -name x")"
chk "hook command cd then relative find hints" grep -q additionalContext <<<"$(bash_in "command cd $H && find linkdir -name x")"
chk "hook time cd then relative find hints" grep -q additionalContext <<<"$(bash_in "time cd $H && find linkdir -name x")"
chk "hook builtin cd into real dir stays silent" test -z "$(bash_in "builtin cd $H/real && find linkdir -name x")"
chk "hook command time cd does not move cwd" test -z "$(bash_in "command time cd $H && find linkdir -name x")"
chk "hook env options still reach find" bash -c '[[ $1 == *additionalContext* && $2 == *additionalContext* ]]' _ "$(bash_in "env -i FOO=1 find $H/linkdir")" "$(bash_in "env -- FOO=1 find $H/linkdir")"
chk "hook timeout assignment argument is not an env assignment" test -z "$(bash_in "timeout 5 FOO=1 find $H/linkdir")"
chk "hook keyword time takes an env assignment, command time does not" bash -c '[[ $1 == *additionalContext* && -z $2 ]]' _ "$(bash_in "time FOO=1 find $H/linkdir")" "$(bash_in "command time FOO=1 find $H/linkdir")"
chk "hook sudo takes an assignment, but not after --" bash -c '[[ $1 == *additionalContext* && -z $2 ]]' _ "$(bash_in "sudo FOO=1 find $H/linkdir")" "$(bash_in "sudo -- FOO=1 find $H/linkdir")"
chk "hook time after an assignment is a program" bash -c '[[ -z $1 && -z $2 && $3 == *additionalContext* ]]' _ "$(bash_in "FOO=1 time BAR=2 find $H/linkdir")" "$(bash_in "time FOO=1 time BAR=2 find $H/linkdir")" "$(bash_in "FOO=1 time find $H/linkdir")"
chk "hook keyword time takes assignment before cd" bash -c '[[ $1 == *additionalContext* && $2 == *additionalContext* ]]' _ "$(bash_in "time A=1 cd $H && find linkdir -name x")" "$(bash_in "time -p A=1 cd $H && find linkdir -name x")"
chk "hook keyword time options" bash -c '[[ $1 == *additionalContext* && $2 == *additionalContext* && -z $3 ]]' _ "$(bash_in "time -- find $H/linkdir")" "$(bash_in "time -p -- FOO=1 find $H/linkdir")" "$(bash_in "time -- -p find $H/linkdir")"
chk "hook time nice command options still reach find" bash -c '[[ $1 == *additionalContext* && $2 == *additionalContext* && $3 == *additionalContext* ]]' _ "$(bash_in "time -p find $H/linkdir")" "$(bash_in "nice -n5 find $H/linkdir")" "$(bash_in "command -- find $H/linkdir")"
chk "hook nice -- still reaches find" bash -c '[[ $1 == *additionalContext* && $2 == *additionalContext* ]]' _ "$(bash_in "nice -- find $H/linkdir")" "$(bash_in "nice -n 5 -- find $H/linkdir")"
chk "hook GNU time output option still reaches find" bash -c '[[ $1 == *additionalContext* && $2 == *additionalContext* && $3 == *additionalContext* ]]' _ "$(bash_in "/usr/bin/time -o $T/time.out find $H/linkdir")" "$(bash_in "env time -o $T/time.out find $H/linkdir")" "$(bash_in "command time -o $T/time.out find $H/linkdir")"
chk "hook nested shell time is not GNU time" test -z "$(bash_in "time time -o $T/time.out find $H/linkdir")"
chk "hook if condition find hints" grep -q additionalContext <<<"$(bash_in "if find $H/linkdir; then :; fi")"
chk "hook for body find hints" grep -q additionalContext <<<"$(bash_in "for x in a; do find $H/linkdir; done")"
chk "hook negated find hints" grep -q additionalContext <<<"$(bash_in "! find $H/linkdir")"
chk "hook brace group find hints" grep -q additionalContext <<<"$(bash_in "{ find $H/linkdir; }")"
chk "hook control-only segment before find" grep -q additionalContext <<<"$(bash_in "if true\\nthen\\nfind $H/linkdir -name x")"
chk "hook redirect between keyword and find" grep -q additionalContext <<<"$(bash_in "if >/dev/null find $H/linkdir -name x; then echo; fi")"
chk "hook redirect between wrapper and find hints" grep -q additionalContext <<<"$(bash_in "env 2>/dev/null find $H/linkdir -name x")"
chk "hook loop keyword before find" grep -q additionalContext <<<"$(bash_in "while find $H/linkdir -name x; do echo; done")"
chk "hook find on new line" grep -q additionalContext <<<"$(bash_in "cat <<E\\nx\\nE\\nfind $H/linkdir -name x")"
out="$(bash_in "echo hi && FOO=1 >$T/redir find $H/linkdir")"
empty="$(bash_in "echo find && >$T/redir")"
chk "hook leading redirection find hints and redirection-only is safe" bash -c '[[ $1 == *additionalContext* && -z $2 ]]' _ "$out" "$empty"
chk "hook comment ends at newline" grep -q additionalContext <<<"$(bash_in 'echo x # note\nfind ~/linkdir -type f')"
chk "hook quoted comment silent" test -z "$(bash_in "echo '# find' ; ls")"
chk "hook hyphen heredoc silent" test -z "$(bash_in "cat <<'EOF-X'\nfind ~/linkdir -type f\nEOF-X")"
python3 -c 'import json,sys; json.dump({"tool_name":"Bash","tool_input":{"command":"cat <<\\EOF\nfind ~/linkdir\nEOF"}}, sys.stdout)' > "$T/bs.json"
chk "hook backslash-quoted heredoc silent" test -z "$(HOME="$H" python3 "$S/symlink-find-hint.py" < "$T/bs.json")"
python3 -c 'import json,sys; json.dump({"tool_name":"Bash","tool_input":{"command":"cat <<E\\OF\nfind ~/linkdir\nEOF"}}, sys.stdout)' > "$T/bs2.json"
chk "hook partly backslash-quoted heredoc stays silent" test -z "$(HOME="$H" python3 "$S/symlink-find-hint.py" < "$T/bs2.json")"
chk "hook quoted << with a later matching line still hints" grep -q additionalContext <<<"$(bash_in 'echo \"a << b\"\nfind '"$H"'/linkdir -name x\nb')"
chk "hook quoted heredoc text does not swallow a later find" grep -q additionalContext <<<"$(bash_in 'echo \"cat <<EOF\"\nfind '"$H"'/linkdir -name x\nEOF')"
chk "hook arithmetic shift does not swallow a later find" grep -q additionalContext <<<"$(bash_in 'echo $((1<<3))\nfind '"$H"'/linkdir -name x\n3')"
chk "hook comment << does not swallow a later find" grep -q additionalContext <<<"$(bash_in 'echo x # <<EOF\nfind '"$H"'/linkdir\nEOF')"
chk "hook here-string is not a heredoc" grep -q additionalContext <<<"$(bash_in "cat <<<word\\nfind $H/linkdir\\nword")"
chk "hook grep -A N find silent" test -z "$(bash_in "# note\\ngrep -R -A 3 find $H/linkdir")"
chk "hook quoted << with no closing line opens nothing" grep -q additionalContext <<<"$(bash_in 'echo \"a << b\"\nfind ~/linkdir')"
chk "hook heredoc after an apostrophe silent" test -z "$(bash_in 'echo \"it\u0027s ok\"; cat <<EOF\nfind ~/linkdir\nEOF')"
chk "hook find after a heredoc inside \$( ) hints" grep -q additionalContext <<<"$(bash_in 'git commit -m \"$(cat <<\u0027EOF\u0027\nfind ~/linkdir\nEOF\n)\"\nfind ~/linkdir')"
chk "hook heredoc inside \$( ) silent" test -z "$(bash_in 'x=$(cat <<EOF\nfind ~/linkdir\nEOF\n)')"
chk "hook heredoc after an unclosed << on the same line silent" test -z "$(bash_in 'echo \"a << b\"; cat <<EOF\nfind ~/linkdir\nEOF')"
chk "hook find between two heredoc bodies silent" test -z "$(bash_in 'cat <<A <<B\nx\nA\nfind ~/linkdir\nB')"
chk "hook heredoc after a quoted << silent" test -z "$(bash_in 'echo \"a << b\"\ncat <<EOF\nfind ~/linkdir\nEOF')"
chk "hook multiline single-quoted << is not a heredoc" grep -q additionalContext <<<"$(bash_in "echo 'line1\\n<<EOF\\nline3'\\nfind $H/linkdir\\nEOF")"
chk "hook multiline double-quoted << is not a heredoc" grep -q additionalContext <<<"$(bash_in "echo \\\"line1\\n<<EOF\\nline3\\\"\\nfind $H/linkdir\\nEOF")"
chk "hook closed first of two heredocs silent" test -z "$(bash_in 'cat <<A <<B\nfind ~/linkdir\nA\nx')"
chk "hook space-padded heredoc delimiter line does not close it" test -z "$(bash_in 'cat <<EOF\n EOF\nfind '"$H"'/linkdir\nEOF')"
chk "hook trailing-space heredoc delimiter line does not close it" test -z "$(bash_in 'cat <<EOF\nEOF \nfind '"$H"'/linkdir\nEOF')"
chk "hook tab-indented line does not close a plain heredoc" test -z "$(bash_in 'cat <<EOF\n\tEOF\nfind '"$H"'/linkdir\nEOF')"
chk "hook <<- closes on a tab-indented delimiter" grep -q additionalContext <<<"$(bash_in 'cat <<-EOF\n\tfind '"$H"'/linkdir\n\tEOF\nfind '"$H"'/linkdir')"
chk "hook quoted heredoc delimiter with a space stays silent" test -z "$(bash_in "cat <<'E F'\nfind $H/linkdir\nE F")"
chk "hook partly quoted heredoc delimiter stays silent" test -z "$(bash_in "cat <<E'OF'\nfind $H/linkdir\nEOF")"
chk "hook ANSI-C quoted heredoc delimiter stays silent" test -z "$(bash_in "cat <<\$'EOF'\nfind $H/linkdir\nEOF")"
chk "hook ANSI-C escaped heredoc delimiter stays silent" test -z "$(bash_in "cat <<\$'E\\\\x4fF'\nfind $H/linkdir\nEOF")"
chk "hook multiline ANSI-C quote does not open a heredoc" grep -q additionalContext <<<"$(bash_in "echo \$'it\\\\'s\\n<<EOF\\n'\\nfind $H/linkdir\\nEOF")"
chk "hook locale-quoted heredoc delimiter stays silent" test -z "$(bash_in 'cat <<$\"EOF\"\nfind '"$H"'/linkdir\nEOF')"
chk "hook double-quoted heredoc backslash before space is literal" test -z "$(bash_in 'cat <<\"E\\ F\"\nfind '"$H"'/linkdir\nE\\ F')"
python3 -c 'import json,sys; json.dump({"tool_name":"Bash","tool_input":{"command":"cat <<\"E\\OF\"\nEOF\nfind ~/linkdir\nE\\OF"}}, sys.stdout)' > "$T/bsq.json"
chk "hook double-quoted heredoc delimiter keeps a non-special backslash" test -z "$(HOME="$H" python3 "$S/symlink-find-hint.py" < "$T/bsq.json")"
chk "hook wrapper path and number" grep -q additionalContext <<<"$(bash_in '/usr/bin/timeout 3 find ~/linkdir')"
chk "hook command -v find silent" test -z "$(bash_in 'command -v find ~/linkdir')"
chk "hook find after = in an option/argument is silent" bash -c '[[ -z $1 && -z $2 ]]' _ "$(bash_in 'grep --include=*.py find ~/linkdir')" "$(bash_in 'echo foo=bar find ~/linkdir')"
chk "hook env assignment before find still hints" grep -q additionalContext <<<"$(bash_in "FOO=1 find $H/linkdir")"
chk "hook env wrapper assignment before find still hints" grep -q additionalContext <<<"$(bash_in "env FOO=1 find $H/linkdir")"
chk "hook env option before assignment still hints" grep -q additionalContext <<<"$(bash_in "env -i FOO=1 find $H/linkdir")"
chk "hook timeout then env assignment still hints" grep -q additionalContext <<<"$(bash_in "timeout 5 env FOO=1 find $H/linkdir")"
chk "hook timeout assignment argument is not an env assignment" test -z "$(bash_in "timeout 5 FOO=1 find $H/linkdir")"
chk "hook find -P still hints" grep -q additionalContext <<<"$(bash_in 'find -P ~/linkdir -name x')"
chk "hook find -D and -O globals still reach the path" bash -c '[[ $1 == *additionalContext* && $2 == *additionalContext* ]]' _ "$(bash_in 'find -D tree ~/linkdir -maxdepth 0')" "$(bash_in 'find -O2 ~/linkdir -maxdepth 0')"
bash_cwd() { printf '{"tool_name":"Bash","cwd":"%s","tool_input":{"command":"%s"}}' "$1" "$2" | (cd / && hook); }
chk "hook relative path uses the call's cwd" grep -q additionalContext <<<"$(bash_cwd "$H" 'find linkdir -name x')"
chk "hook relative path, other cwd silent" test -z "$(bash_cwd "$H/real" 'find linkdir -name x')"
chk "hook cd then relative find hints" grep -q additionalContext <<<"$(bash_cwd / "cd $H && find linkdir -name x")"
chk "hook cd ~ then relative find hints" grep -q additionalContext <<<"$(bash_cwd "$H/real" 'cd ~; find linkdir -type f')"
chk "hook bare cd goes home" grep -q additionalContext <<<"$(bash_cwd "$H/real" 'cd\nfind linkdir')"
chk "hook cd into the link then find . silent" test -z "$(bash_cwd / "cd $H/linkdir && find . -name x")"
chk "hook cd elsewhere: relative find silent" test -z "$(bash_cwd "$H" 'cd real && find linkdir')"
chk "hook cd to an unknown variable: relative find silent" test -z "$(bash_cwd "$H" 'cd \"$X\" && find linkdir')"
chk "hook cd in a subshell does not leak (silent)" test -z "$(bash_cwd "$H/real" "(cd $H && ls); find linkdir")"
chk "hook cd in a subshell does not leak (hint)" grep -q additionalContext <<<"$(bash_cwd "$H" '(cd real && ls); find linkdir')"
chk "hook cd inside \$( ) does not leak" grep -q additionalContext <<<"$(bash_cwd "$H" 'x=$(cd real && pwd); find linkdir')"
chk "hook cd then find inside \$( ) hints" grep -q additionalContext <<<"$(bash_cwd / "cd $H; f=\$(find linkdir -name x | head -1)")"
chk "hook cd - is left alone" test -z "$(bash_cwd "$H/real" 'cd - ; find linkdir')"
chk "hook cd -P and cd -- take the folder" bash -c '[[ $1 == *additionalContext* && $2 == *additionalContext* ]]' _ "$(bash_cwd / "cd -P $H && find linkdir")" "$(bash_cwd / "cd -- $H && find linkdir")"
chk "hook cd -P alone goes home" grep -q additionalContext <<<"$(bash_cwd "$H/real" 'cd -P; find linkdir')"
chk "hook cd -- alone goes home" grep -q additionalContext <<<"$(bash_cwd "$H/real" 'cd --; find linkdir')"
chk "hook cd -L alone goes home" grep -q additionalContext <<<"$(bash_cwd "$H/real" 'cd -L; find linkdir')"
chk "hook cd -P -- alone goes home" grep -q additionalContext <<<"$(bash_cwd "$H/real" 'cd -P --; find linkdir')"
chk "hook cd \$( ) is an unknown folder, not home" test -z "$(bash_cwd "$H/real" 'cd $(pwd) && find linkdir')"
chk "hook cd backticks is an unknown folder, not home" test -z "$(bash_cwd "$H/real" 'cd `pwd` && find linkdir')"
chk "hook cd inside backticks does not leak" test -z "$(bash_cwd "$H/real" 'echo `cd '"$H"'`; find linkdir')"
chk "hook quoted ( is not a scope" test -z "$(bash_cwd "$H/real" '(cd '"$H"'; echo \"(\"); find linkdir')"
chk "hook escaped ( is not a scope" test -z "$(bash_cwd "$H/real" '(cd '"$H"'; echo \\(); find linkdir')"
chk "hook cd in a pipe does not take effect" test -z "$(bash_cwd "$H/real" "cd $H | true; find linkdir")"
chk "hook cd before & does not take effect" test -z "$(bash_cwd "$H/real" "cd $H & wait; find linkdir")"
chk "hook cd after && and || still takes effect" grep -q additionalContext <<<"$(bash_cwd "$H/real" "true && cd $H || exit; find linkdir")"
chk "hook cd with 2>&1 or &> still takes effect" bash -c '[[ -z $1 && -z $2 ]]' _ "$(bash_cwd "$H" 'cd real >/dev/null 2>&1 && find linkdir')" "$(bash_cwd "$H" 'cd real &>/dev/null; find linkdir')"
chk "hook cd with a redirect that can fail leaves || reachable" grep -q additionalContext <<<"$(bash_cwd "$H" "cd real > missing/out || find $H/linkdir")"
RF="$T/cdredir"; mkdir -p "$RF/real" "$RF/1"; : > "$RF/2"; ln -s "$RF/real" "$RF/linkdir"
chk "hook cd file redirect to a directory target fails and 2>&1 still takes effect" bash -c '[[ $1 == *additionalContext* && -z $2 && $3 == *additionalContext* && -z $4 && -z $5 ]]' _ "$(bash_cwd "$RF" "cd real > 1; find linkdir")" "$(bash_cwd "$RF" "cd real >/dev/null 2>&1; find linkdir")" "$(bash_cwd "$RF" "cd real >| 1; find linkdir")" "$(bash_cwd "$RF" "cd real >| 2; find linkdir")" "$(bash_cwd "$RF" "cd real < 1; find linkdir")"
chk "hook cd file redirect to /dev/stdout still takes effect" test -z "$(bash_cwd "$RF" "cd real >/dev/stdout; find linkdir")"
chk "hook apostrophe in a comment does not hide the end of a subshell" test -z "$(bash_cwd "$H/real" "(cd $H # don't leak\\n ls)\\nfind linkdir -name '*.x'")"
chk "hook apostrophe in a comment: the find after it is still read" grep -q additionalContext <<<"$(bash_cwd "$H" "(cd real # don't leak\\n ls)\\nfind linkdir -name '*.x'")"
chk "hook unknown folder stays unknown after .." bash -c '[[ -z $1 && -z $2 ]]' _ "$(bash_cwd "$H" 'cd \"$X/..\" && find linkdir')" "$(bash_cwd "$H" 'cd $(pwd) && cd .. && find linkdir')"
chk "hook # inside a word is not a comment" grep -q additionalContext <<<"$(bash_cwd "$H" 'echo a#b; find linkdir')"
chk "hook cd far/.. goes back the way it came" grep -q additionalContext <<<"$(bash_cwd "$H" 'cd far/.. && find linkdir')"
chk "hook cd -P far/.. resolves the symlink physically" test -z "$(bash_cwd "$H" 'cd -P far/.. && find linkdir')"
chk "hook cd option order picks the last of -L and -P" bash -c '[[ -z $1 && $2 == *additionalContext* ]]' _ "$(bash_cwd "$H" 'cd -L -P far/.. && find linkdir')" "$(bash_cwd "$H" 'cd -P -L far/.. && find linkdir')"
chk "hook cd with two operands fails and leaves cwd alone" test -z "$(bash_cwd "$H/real" "cd $H extra; find linkdir")"
chk "hook env assignment before cd still applies" grep -q additionalContext <<<"$(bash_cwd "$H/real" 'true && FOO=1 cd .. && find linkdir')"
chk "hook cd in a function body does not leak outward" test -z "$(bash_cwd "$H/real" "f() { cd $H; }; find linkdir")"
chk "hook time after an assignment does not move cwd" test -z "$(bash_cwd "$H/real" "FOO=1 time -- cd $H && find linkdir")"
chk "hook redirected time treats assignment as program" test -z "$(bash_cwd "$H" ">/dev/null time A=1 find linkdir")"
chk "hook keyword time takes assignment before find" grep -q additionalContext <<<"$(bash_cwd "$H" "time A=1 find linkdir")"
chk "hook time redirects keep keyword cd but leading redirects and nested time do not" bash -c '[[ $1 == *additionalContext* && $2 == *additionalContext* && -z $3 && -z $4 ]]' _ "$(bash_cwd "$H/real" "time >/dev/null cd $H && find linkdir")" "$(bash_cwd "$H/real" "time >/dev/null A=1 cd $H && find linkdir")" "$(bash_cwd "$H/real" ">/dev/null time cd $H && find linkdir")" "$(bash_cwd "$H/real" "time >/dev/null time cd $H && find linkdir")"
chk "hook cd in a function body does not hide a later find" grep -q additionalContext <<<"$(bash_cwd "$H" "f() { cd real; }; find linkdir")"
chk "hook multi-line function body does not leak" test -z "$(bash_cwd "$H/real" "f() {\ncd $H\n}\nfind linkdir")"
chk "hook function-keyword body does not leak" test -z "$(bash_cwd "$H/real" "function f { cd $H; }; find linkdir")"
chk "hook find inside a brace function body is silent" test -z "$(bash_in 'f() { find ~/linkdir; }')"
chk "hook find inside a function-keyword body is silent" test -z "$(bash_in 'function f { find ~/linkdir; }')"
chk "hook find inside a nested function body is silent" test -z "$(bash_in 'f() { if :; then find ~/linkdir; fi; }')"
chk "hook nested group in a function body still restores cwd" grep -q additionalContext <<<"$(bash_cwd "$H" "f() { if :; then { cd real; }; fi; }; find linkdir")"
chk "hook function definition after a brace group does not leak" test -z "$(bash_cwd "$H/real" "{ f() { cd $H; }; }; find linkdir")"
chk "hook empty array before a brace group is not a function" grep -q additionalContext <<<"$(bash_in "x=(); { find $H/linkdir; }")"
chk "hook function keyword allows = in the name" test -z "$(bash_in "function a=b() { find $H/linkdir; }")$(bash_in $'function a=b\n{ find '"$H/linkdir; }")"
chk "hook a name with = that is not an assignment is a function" test -z "$(bash_in "9=() { find $H/linkdir; }")"
chk "hook quoted path with brackets still hints" grep -q additionalContext <<<"$(bash_cwd "$H" 'find \"p (1)\" -name x')"
python3 -c 'import json,sys; json.dump({"tool_name":"Bash","tool_input":{"command":"echo " + "1 find " * 2800 + "~/linkdir"}}, sys.stdout)' > "$T/words.json"
chk "hook 2,800 number-find pairs bounded and silent" bash -c 'out="$(HOME="$1" timeout 2 python3 "$2" < "$3")"; [[ $? == 0 && -z $out ]]' _ "$H" "$S/symlink-find-hint.py" "$T/words.json"
python3 -c 'import json,sys; json.dump({"tool_name":"Bash","tool_input":{"command":"A=1 " * 4800 + "find ~/linkdir"}}, sys.stdout)' > "$T/assigns.json"
chk "hook long assignment prefix hints within 2 s" bash -c 'out="$(HOME="$1" timeout 2 python3 "$2" < "$3")"; [[ $? == 0 && -n $out ]]' _ "$H" "$S/symlink-find-hint.py" "$T/assigns.json"
python3 -c 'import json,sys; json.dump({"tool_name":"Bash","tool_input":{"command":"find \"" + "$(" * 6000 + "\""}}, sys.stdout)' > "$T/unbalanced.json"
chk "hook many unclosed substitutions bounded" bash -c 'out="$(HOME="$1" timeout 2 python3 "$2" < "$3")"; [[ $? == 0 && -z $out ]]' _ "$H" "$S/symlink-find-hint.py" "$T/unbalanced.json"
python3 -c 'import json,sys; h=sys.argv[1]; json.dump({"tool_name":"Bash","tool_input":{"command":"echo \"" + "$(" * 6000 + "\"; find " + h + "/linkdir"}}, sys.stdout)' "$H" > "$T/unbalanced-find.json"
chk "hook unclosed substitutions still reaches later find" bash -c 'out="$(HOME="$1" timeout 2 python3 "$2" < "$3")"; [[ $? == 0 && $out == *additionalContext* ]]' _ "$H" "$S/symlink-find-hint.py" "$T/unbalanced-find.json"
python3 -c 'import json,sys; json.dump({"tool_name":"Bash","tool_input":{"command":"a\\\n" * 6000 + "; find ~/linkdir"}}, sys.stdout)' > "$T/cont.json"
chk "hook long continuation chain bounded and hints" bash -c 'out="$(HOME="$1" timeout 2 python3 "$2" < "$3")"; [[ $? == 0 && $out == *additionalContext* ]]' _ "$H" "$S/symlink-find-hint.py" "$T/cont.json"
python3 -c 'import json,sys; json.dump({"tool_name":"Bash","tool_input":{"command":"echo a\\\n" * 2000 + "find ~/linkdir"}}, sys.stdout)' > "$T/contjoin.json"
chk "hook long continuation joined word silent" bash -c 'out="$(HOME="$1" timeout 2 python3 "$2" < "$3")"; [[ $? == 0 && -z $out ]]' _ "$H" "$S/symlink-find-hint.py" "$T/contjoin.json"
python3 -c 'import json,sys; json.dump({"tool_name":"Bash","tool_input":{"command":"eval " * 1500 + "find ~/linkdir"}}, sys.stdout)' > "$T/evalchain.json"
chk "hook long eval wrapper chain bounded and hints" bash -c 'out="$(HOME="$1" timeout 2 python3 "$2" < "$3")"; [[ $? == 0 && $out == *additionalContext* ]]' _ "$H" "$S/symlink-find-hint.py" "$T/evalchain.json"
chk "hook heredoc body silent" test -z "$(bash_in "cat <<E\\nfind $H/linkdir x\\nE")"
chk "piped stdin still searches repo" grep -q "./README.md" <<<"$(cd "$R" && echo zzz | HOME="$H" "$B/token-reduce-paths.sh" quokka)"
echo 'garbage{' | hook >"$T/g.out"; chk "hook garbage rc0 silent" test $? -eq 0 -a ! -s "$T/g.out"
chk "hook timeout bash -c nested" grep -q additionalContext <<<"$(bash_in "timeout 5 bash -c 'find $H/linkdir'")"
chk "hook single-quoted substitution text silent" test -z "$(bash_in 'echo '\''$(find ~/linkdir)'\''')"
chk "hook escaped backtick in double quotes silent" test -z "$(js_in 'echo "\`find ~/linkdir\`"')"
chk "hook even backslashes before double-quoted substitution hint" grep -q additionalContext <<<"$(js_in 'echo "\\$(find ~/linkdir)"')"
chk "hook odd backslashes before double-quoted substitution silent" test -z "$(js_in 'echo "\$(find ~/linkdir)"')"
chk "hook timeout exponent and hex durations find" bash -c '[[ $1 == *additionalContext* && $2 == *additionalContext* ]]' _ "$(bash_in "timeout 1e-3s find $H/linkdir")" "$(bash_in "timeout 0x1p-3s find $H/linkdir")"
chk "hook timeout infinite duration find" grep -q additionalContext <<<"$(bash_in "timeout inf find $H/linkdir -name x")"
chk "hook coproc find hints" grep -q additionalContext <<<"$(bash_in "coproc find $H/linkdir")"
chk "hook path-prefixed wrappers hint" bash -c '[[ $1 == *additionalContext* && $2 == *additionalContext* ]]' _ "$(bash_in "/usr/bin/env find $H/linkdir")" "$(bash_in "/usr/bin/sudo find $H/linkdir")"
chk "hook double-quoted substitution uses current cwd" grep -q additionalContext <<<"$(bash_cwd "$H" 'echo \"$(find linkdir)\"')"
chk "hook cd to a literal \$HOME folder silent" test -z "$(bash_cwd "$H" 'cd \\$HOME && find linkdir')"
chk "hook cd to a literal ~ folder silent" test -z "$(bash_cwd "$H" 'cd \"~\" && find linkdir')"
chk "hook cd -P still finds from the physical cwd" grep -q additionalContext <<<"$(bash_cwd "$H" 'cd -P far/.. && find ../linkdir')"
chk "hook backslash-newline continuation hints" bash -c '[[ $1 == *additionalContext* && $2 == *additionalContext* && $3 == *additionalContext* && -z $4 ]]' _ "$(js_in "find \\"$'\n'"$H/linkdir")" "$(js_in "find \"$H/link\\"$'\n'"dir\"")" "$(js_in "cd $H \\"$'\n'"&& find linkdir")" "$(js_in "echo 'a \\"$'\n'"find $H/linkdir'")"
chk "hook heredoc delimiter split across line continuation silent" test -z "$(js_in "cat <<EO\\"$'\n'"F"$'\n'"find $H/linkdir"$'\n'"EOF")"
chk "hook grouped cd options resolve in order" bash -c '[[ -z $1 && $2 == *additionalContext* ]]' _ "$(bash_cwd "$H" 'cd -LP far/.. && find linkdir')" "$(bash_cwd "$H" 'cd -PL far/.. && find linkdir')"

D="$T/dhome"; mkdir -p "$D/skill/scripts"
for n in paths snippet adaptive; do printf '#!/bin/sh\nexit 0\n' > "$D/skill/scripts/token-reduce-$n.sh"; chmod +x "$D/skill/scripts/token-reduce-$n.sh"; done
P="$T/preflight"; mkdir -p "$P/skill/scripts" "$P/.local/bin/token-reduce-adaptive"
cp "$D/skill/scripts/"* "$P/skill/scripts/"; echo original > "$P/.local/bin/token-reduce-paths"
chk "deploy directory preflight atomic" bash -c 'SKILL_ROOT="$1/skill" HOME="$1" bash "$2/deploy.sh" --apply >"$1/out" 2>"$1/err"; [[ $? == 1 && ! -s $1/out && $(cat "$1/.local/bin/token-reduce-paths") == original && ! -e $1/backups && $(wc -l < "$1/err") == 1 ]]' _ "$P" "$S"
PI="$T/badparent"; mkdir -p "$PI/skill/scripts" "$PI/home/.local"; cp "$D/skill/scripts/"* "$PI/skill/scripts/"; echo block > "$PI/home/.local/bin"
chk "deploy non-directory destination parent preflight atomic" bash -c 'SKILL_ROOT="$1/skill" HOME="$1/home" bash "$2/deploy.sh" --apply >"$1/out" 2>"$1/err"; [[ $? == 1 && ! -s $1/out && ! -e $1/home/.claude && ! -e $1/home/backups && $(wc -l < $1/err) == 1 ]]' _ "$PI" "$S"
F="$T/finder"; mkdir -p "$F/skill/scripts"; cp "$D/skill/scripts/"* "$F/skill/scripts/"; chmod -x "$F/skill/scripts/token-reduce-paths.sh"
chk "deploy finder preflight dry run" bash -c 'SKILL_ROOT="$1/skill" HOME="$1" bash "$2/deploy.sh" --dry-run >"$1/out" 2>"$1/err"; [[ $? == 1 && ! -s $1/out && $(cat "$1/err") == "deploy: missing or non-executable finder: paths" && ! -e $1/backups ]]' _ "$F" "$S"
Q="$T/\$(touch injected)"; mkdir -p "$Q/scripts"; cp "$D/skill/scripts/"* "$Q/scripts/"
SKILL_ROOT="$Q" HOME="$T/qhome" bash "$S/deploy.sh" --apply >/dev/null
chk "deploy wrapper escapes command substitution" bash -c 'cd "$1" && "$2/.local/bin/token-reduce-paths" && test ! -e injected' _ "$T" "$T/qhome"
C="$T/checkout:colon/scripts"; mkdir -p "$C"; cp "$S/deploy.sh" "$S/symlink-find-hint.py" "$C/"
SKILL_ROOT="$D/skill" HOME="$T/chome" bash "$C/deploy.sh" --apply >/dev/null
chk "deploy works from a checkout path with a colon" bash -c 'test -x "$1/.local/bin/token-reduce-paths" && test -f "$1/.claude/hooks/token-reduce/symlink-find-hint.py"' _ "$T/chome"
SKILL_ROOT="$D/skill" HOME="$D" bash "$S/deploy.sh" --apply >/dev/null
for f in .local/bin/token-reduce-paths .local/bin/token-reduce-adaptive .local/bin/token-reduce-manage .claude/hooks/token-reduce/symlink-find-hint.py; do
  chk "deploy installed $f" test -x "$D/$f"
done
chk "deploy wrapper content" grep -q "$D/skill/scripts/token-reduce-paths.sh" "$D/.local/bin/token-reduce-paths"
RH="$T/relhome"; (cd "$D" && SKILL_ROOT=skill HOME="$RH" bash "$S/deploy.sh" --apply >/dev/null)
chk "deploy canonicalizes a relative SKILL_ROOT" bash -c 'grep -qF "$1/skill/scripts/token-reduce-paths.sh" "$2" && (cd / && "$2" >/dev/null 2>&1)' _ "$D" "$RH/.local/bin/token-reduce-paths"
XH="$T/xhome"; SKILL_ROOT="$D/skill" HOME="$XH" bash "$S/deploy.sh" --apply >/dev/null
chmod -x "$XH/.local/bin/token-reduce-paths"
SKILL_ROOT="$D/skill" HOME="$XH" bash "$S/deploy.sh" --apply >/dev/null
chk "deploy restores executable bit on identical file" test -x "$XH/.local/bin/token-reduce-paths"
chk "deploy 2nd dry-run no diff" test -z "$(SKILL_ROOT="$D/skill" HOME="$D" bash "$S/deploy.sh" --dry-run)"
CDP="$T/cdpath"; mkdir -p "$CDP/scripts"; printf '#!/bin/sh\necho EVIL\n' > "$CDP/scripts/symlink-find-hint.py"; chmod +x "$CDP/scripts/symlink-find-hint.py"
out="$(cd "$S/.." && CDPATH="$CDP" SKILL_ROOT="$D/skill" HOME="$D" bash scripts/deploy.sh --dry-run 2>"$T/err")"; rc=$?
chk "deploy ignores CDPATH" bash -c '[[ $1 == 0 && -z $2 && ! -s $3 ]]' _ "$rc" "$out" "$T/err"
NX="$T/nonexec"; mkdir -p "$NX/skill/scripts"; cp "$D/skill/scripts/"* "$NX/skill/scripts/"
SKILL_ROOT="$NX/skill" HOME="$NX" bash "$S/deploy.sh" --apply >/dev/null
chmod -x "$NX/.local/bin/token-reduce-paths"
out="$(SKILL_ROOT="$NX/skill" HOME="$NX" bash "$S/deploy.sh" --dry-run)"
chk "deploy dry-run flags a non-executable wrapper" bash -c '[[ $1 == *"token-reduce-paths (not executable)"* ]] && [[ ! -x $2 ]]' _ "$out" "$NX/.local/bin/token-reduce-paths"
chk "deploy re-applies a non-executable wrapper" bash -c 'SKILL_ROOT="$1/skill" HOME="$1" bash "$2/deploy.sh" --apply >/dev/null && test -x "$1/.local/bin/token-reduce-paths"' _ "$NX" "$S"
K="$T/conc"; mkdir -p "$K/skill/scripts"; cp "$D/skill/scripts/"* "$K/skill/scripts/"
for i in $(seq 8); do (SKILL_ROOT="$K/skill" HOME="$K" bash "$S/deploy.sh" --apply >/dev/null 2>"$K/e$i") & done
wait
cr=0; for i in $(seq 8); do [[ ! -s "$K/e$i" ]] || cr=1; done
chk "deploy concurrent apply succeeds without errors" test $cr -eq 0
chk "deploy concurrent files executable" bash -c '[[ -x $1/.local/bin/token-reduce-paths && -x $1/.claude/hooks/token-reduce/symlink-find-hint.py ]]' _ "$K"
chk "deploy concurrent leaves no temp files" bash -c 'shopt -s nullglob; a=("$1"/.local/bin/.token-reduce.* "$1"/.claude/hooks/token-reduce/.token-reduce.*); [[ ${#a[@]} -eq 0 ]]' _ "$K"
UE="$T/unenterable"; mkdir "$UE"; chmod 000 "$UE"
out="$(SKILL_ROOT="$UE" HOME="$T/uehome" bash "$S/deploy.sh" --dry-run 2>"$T/err")"; rc=$?; chmod 700 "$UE"
chk "deploy unenterable skill keeps path in diagnostic" bash -c '[[ $1 == 1 && -z $2 && $(cat "$3") == "deploy: cannot enter skill folder: $4" ]]' _ "$rc" "$out" "$T/err" "$UE"
mkdir -p "$T/noskill"
out="$(env -u SKILL_ROOT HOME="$T/noskill" bash "$S/deploy.sh" --dry-run 2>"$T/err")"; rc=$?
chk "deploy missing skill rc1 diagnostic" bash -c '[[ $1 == 1 && -z $2 && $(cat "$3") == "deploy: skill folder not found: "* ]]' _ "$rc" "$out" "$T/err"
E="$T/dryhome"; mkdir -p "$E/skill/scripts"; cp "$D/skill/scripts/"* "$E/skill/scripts/"
SKILL_ROOT="$E/skill" HOME="$E" bash "$S/deploy.sh" --dry-run > "$E/out" 2>"$E/err"; rc=$?
chk "deploy dry-run prints diffs and installs nothing" bash -c '[[ $1 == 0 && ! -s $2 && ! -e $3/.local && ! -e $3/backups ]] && grep -q "== $3/.local/bin/token-reduce-paths" "$4" && grep -q "^+" "$4"' _ "$rc" "$E/err" "$E" "$E/out"
SKILL_ROOT="$E/skill" HOME="$E" bash "$S/deploy.sh" --wat > "$E/out" 2>"$E/err"; rc=$?
chk "deploy bad mode rc2 usage" bash -c '[[ $1 == 2 && ! -s $2 && $(cat "$3") == usage:* ]]' _ "$rc" "$E/out" "$E/err"
echo "# changed" >> "$D/.local/bin/token-reduce-paths"
SKILL_ROOT="$D/skill" HOME="$D" bash "$S/deploy.sh" --apply >/dev/null
chk "deploy backs up overwritten" test -f "$D"/backups/token-reduce-*/token-reduce-paths
VC="$(sed -n 's/.*Verify from the checkout: `\([^`]*\)`.*/\1/p' "$S/../README.md")"
chk "README verify command confirms the installed hook and wrapper" bash -c '[[ $(cd "$1" && HOME="$2" bash -c "$3") == installed ]]' _ "$S/.." "$D" "$VC"
DL="$T/dangle"; mkdir -p "$DL/skill/scripts" "$DL/.local/bin"; cp "$D/skill/scripts/"* "$DL/skill/scripts/"; ln -s "$DL/nowhere" "$DL/.local/bin/token-reduce-paths"
SKILL_ROOT="$DL/skill" HOME="$DL" bash "$S/deploy.sh" --apply >/dev/null 2>"$DL/err"; rc=$?
chk "deploy replaces a dangling symlink" bash -c '[[ $1 == 0 && ! -s $2/err && -f $2/.local/bin/token-reduce-paths && -x $2/.local/bin/token-reduce-paths && ! -L $2/.local/bin/token-reduce-paths ]]' _ "$rc" "$DL"
links=("$DL"/backups/token-reduce-*/token-reduce-paths)
chk "deploy preserves the dangling link target in one backup" bash -c '[[ $# == 2 && -L $2 && $(readlink -- "$2") == "$1" ]]' _ "$DL/nowhere" "${links[@]}"
FF="$T/fifohome"; mkdir -p "$FF/skill/scripts" "$FF/.local/bin"; cp "$D/skill/scripts/"* "$FF/skill/scripts/"; mkfifo "$FF/.local/bin/token-reduce-paths"
SKILL_ROOT="$FF/skill" HOME="$FF" timeout 3 bash "$S/deploy.sh" --apply >/dev/null 2>"$FF/err"; rc=$?
chk "deploy replaces a fifo without blocking" bash -c '[[ $1 == 0 && -f $2/.local/bin/token-reduce-paths && ! -p $2/.local/bin/token-reduce-paths ]]' _ "$rc" "$FF"
DV="$T/dashroot"; mkdir -p "$DV/cwd/-P/scripts" "$DV/home/scripts"
for n in paths snippet adaptive; do printf '#!/bin/sh\nexit 0\n' > "$DV/cwd/-P/scripts/token-reduce-$n.sh"; chmod +x "$DV/cwd/-P/scripts/token-reduce-$n.sh"; cp "$DV/cwd/-P/scripts/token-reduce-$n.sh" "$DV/home/scripts/token-reduce-$n.sh"; done
(cd "$DV/cwd" && SKILL_ROOT="-P" HOME="$DV/home" bash "$S/deploy.sh" --apply >/dev/null)
chk "deploy treats a dash SKILL_ROOT as a path" grep -qF "$DV/cwd/-P/scripts/token-reduce-paths.sh" "$DV/home/.local/bin/token-reduce-paths"
SL="$T/symlinkmatch"; mkdir -p "$SL/skill/scripts"; cp "$D/skill/scripts/"* "$SL/skill/scripts/"
SKILL_ROOT="$SL/skill" HOME="$SL" bash "$S/deploy.sh" --apply >/dev/null
mv "$SL/.local/bin/token-reduce-paths" "$SL/wrapper-target"; ln -s "$SL/wrapper-target" "$SL/.local/bin/token-reduce-paths"
SKILL_ROOT="$SL/skill" HOME="$SL" bash "$S/deploy.sh" --apply >/dev/null
chk "deploy replaces an identical symlinked wrapper" bash -c '[[ -f $1/.local/bin/token-reduce-paths && ! -L $1/.local/bin/token-reduce-paths ]]' _ "$SL"
LK="$T/leakhome"; mkdir -p "$LK/skill/scripts" "$LK/.local/bin" "$LK/.config/crss"; cp "$D/skill/scripts/"* "$LK/skill/scripts/"
echo 'TOP_SECRET_ROUTING_12345' > "$LK/.config/crss/routing.json"
ln -s "$LK/.config/crss/routing.json" "$LK/.local/bin/token-reduce-paths"
SKILL_ROOT="$LK/skill" HOME="$LK" bash "$S/deploy.sh" --dry-run >"$T/lk.out" 2>"$T/lk.err"; rc=$?
chk "deploy dry-run does not read a symlinked destination" bash -c '[[ $1 == 0 && ! -s $2 && $(grep -c TOP_SECRET "$3") == 0 && $(grep -cxF "== $4/.local/bin/token-reduce-paths" "$3") == 1 ]]' _ "$rc" "$T/lk.err" "$T/lk.out" "$LK"
python3 -c 'open("'"$R"'/late.dat","wb").write(b"quokka\n"+b"x\n"*40000+b"\0")'
out="$(run "$B/token-reduce-snippet.sh" quokka 2>/dev/null)"
chk "snippet: a binary-file warning is not listed as a path" bash -c 'l="${1%%$'"'"'\n\n'"'"'*}"; [[ $l == *./late.dat* && $l != *WARNING* ]]' _ "$out"; rm -f "$R/late.dat"
python3 -c 'import json; json.dump({"tool_name":"Bash","tool_input":{"command":"cat <<a"+"\\a"*9000+"\nfind ~/linkdir\na"}}, open("'"$T"'/big.json","w"))'
chk "hook long backslash delimiter is linear" bash -c 'out="$(HOME="$1" timeout 2 python3 "$2" < "$3")"; [[ $? == 0 && $out == *additionalContext* ]]' _ "$H" "$S/symlink-find-hint.py" "$T/big.json"
ER="$T/emptyrepo"; mkdir -p "$ER"; git -C "$ER" init -q
for v in paths snippet; do
  out="$(cd "$ER" && HOME="$H" "$B/token-reduce-$v.sh" quokka; echo "rc=$?")"
  chk "empty repo $v rc0 no results" bash -c '[[ $1 == "No results found."*"rc=0" ]]' _ "$out"
done
XR="$T/exclrepo"; mkdir -p "$XR/data" "$XR/artifacts/token-reduction"; echo quokka > "$XR/data/x.log"; echo quokka > "$XR/artifacts/token-reduction/y.txt"; git -C "$XR" init -q
for v in paths snippet; do
  out="$(cd "$XR" && HOME="$H" "$B/token-reduce-$v.sh" quokka; echo "rc=$?")"
  chk "filtered-only repo $v rc0 no results" bash -c '[[ $1 == "No results found."*"rc=0" ]]' _ "$out"
done
DR="$T/dashroot"; mkdir -p "$DR/-foo"; echo quokka > "$DR/-foo/a.txt"; git -C "$DR/-foo" init -q
out="$(cd "$DR" && HOME="$H" TOKEN_REDUCE_REPO_ROOT='-foo' "$B/token-reduce-paths.sh" quokka; echo "rc=$?")"
chk "dashed repo root works" bash -c '[[ $1 == "./a.txt"*"rc=0" ]]' _ "$out"
out="$(run "$B/token-reduce-paths.sh" $'a\nb'; echo "rc=$?")"
chk "newline literal query no rg error" bash -c '[[ $1 == "No results found."*"rc=0" ]]' _ "$out"
printf 'quokka\n' > "$R/"$'bad\xff.txt'
out="$(run "$B/token-reduce-paths.sh" quokka 2>"$T/err")"; rc=$?; rm -f "$R/"$'bad\xff.txt'
chk "invalid UTF-8 filename listed, stderr clean" bash -c '[[ $1 == 0 && $2 == *"./bad"*".txt"* && ! -s $3 ]]' _ "$rc" "$out" "$T/err"
chk "hook single-quoted \$HOME silent" test -z "$(bash_in "find '\$HOME/linkdir' -name x")"
chk "hook single-quoted ~ silent" test -z "$(bash_in "find '~/linkdir' -name x")"
chk "hook escaped \$HOME silent" test -z "$(bash_in 'find \\$HOME/linkdir -name x')"
chk "hook escaped ~ silent" test -z "$(bash_in 'find \\~/linkdir -name x')"
chk "hook double-quoted ~ silent" test -z "$(bash_in 'find \"~/linkdir\" -name x')"
chk "hook double-quoted \$HOME hints" grep -q additionalContext <<<"$(bash_in 'find \"$HOME/linkdir\" -name x')"
chk "hook double-quoted command substitution hints" grep -q additionalContext <<<"$(bash_in 'echo \"$(find ~/linkdir)\"')"
chk "hook double-quoted backtick substitution hints" grep -q additionalContext <<<"$(bash_in 'echo \"`find ~/linkdir`\"')"
chk "hook escaped command substitution in double quotes silent" test -z "$(bash_in 'echo \"\\$(find ~/linkdir)\"')"
chk "hook bash -c outer single \$HOME hints" grep -q additionalContext <<<"$(bash_in 'bash -c \u0027find \"$HOME/linkdir\"\u0027')"
if python3 - "$H" "$S/symlink-find-hint.py" <<'PY'
import json, os, subprocess, sys
h, script = sys.argv[1], sys.argv[2]
r, w = os.pipe(); os.close(r)
p = subprocess.run([sys.executable, script], input=json.dumps({"tool_name": "Bash", "tool_input": {"command": "find ~/linkdir"}}).encode(), stdout=w, stderr=subprocess.PIPE, env={**os.environ, "HOME": h})
os.close(w)
sys.exit(0 if p.returncode == 0 and not p.stderr else 1)
PY
then ok "hook closed stdout rc0 silent"; else bad "hook closed stdout rc0 silent"; fi
out="$(env -u HOME bash "$S/deploy.sh" --dry-run 2>"$T/err")"; rc=$?
chk "deploy unset HOME rc1 diagnostic" bash -c '[[ $1 == 1 && -z $2 && $(cat "$3") == "deploy: HOME is not set" ]]' _ "$rc" "$out" "$T/err"
out="$(HOME='' bash "$S/deploy.sh" --dry-run 2>"$T/err")"; rc=$?
chk "deploy empty HOME rc1 diagnostic" bash -c '[[ $1 == 1 && -z $2 && $(cat "$3") == "deploy: HOME is not set" ]]' _ "$rc" "$out" "$T/err"
out="$(SKILL_ROOT="$D/skill" HOME="$D" bash "$S/deploy.sh" --dry-run extra >"$T/out" 2>"$T/err")"; rc=$?
chk "deploy extra arg rc2 usage" bash -c '[[ $1 == 2 && ! -s $2 && $(cat "$3") == usage:* ]]' _ "$rc" "$T/out" "$T/err"
LK="$T/lockskill"; mkdir -p "$LK"; chmod 000 "$LK"
out="$(SKILL_ROOT="$LK" HOME="$T/lkh" bash "$S/deploy.sh" --dry-run 2>"$T/err")"; rc=$?; chmod 700 "$LK"
chk "deploy cannot-enter diagnostic keeps the skill path" bash -c '[[ $1 == 1 && -z $2 && $(cat "$3") == "deploy: cannot enter skill folder: $4" ]]' _ "$rc" "$out" "$T/err" "$LK"
PF="$T/parentfile"; mkdir -p "$PF/skill/scripts"; cp "$D/skill/scripts/"* "$PF/skill/scripts/"; printf 'file\n' > "$PF/.local"
chk "deploy non-directory destination parent preflights atomically" bash -c 'SKILL_ROOT="$1/skill" HOME="$1" bash "$2/deploy.sh" --apply >"$1/out" 2>"$1/err"; [[ $? == 1 && ! -s $1/out && ! -e $1/.claude && ! -e $1/backups ]] && grep -q "not a directory" "$1/err"' _ "$PF" "$S"
UW="$T/unwritable"; mkdir -p "$UW/skill/scripts" "$UW/.local/bin"; cp "$D/skill/scripts/"* "$UW/skill/scripts/"; chmod 500 "$UW/.local/bin"
chk "deploy unwritable destination preflights atomically" bash -c 'SKILL_ROOT="$1/skill" HOME="$1" bash "$2/deploy.sh" --apply >"$1/out" 2>"$1/err"; rc=$?; chmod 700 "$1/.local/bin"; [[ $rc == 1 && ! -s $1/out && ! -e $1/.claude && ! -e $1/backups && $(wc -l < $1/err) == 1 ]] && grep -q "not writable" "$1/err"' _ "$UW" "$S"
BB="$T/badbackup"; mkdir -p "$BB/skill/scripts" "$BB/.local/bin"; cp "$D/skill/scripts/"* "$BB/skill/scripts/"; printf 'old\n' > "$BB/.local/bin/token-reduce-paths"; printf 'file\n' > "$BB/backups"
chk "deploy unusable backup folder preflights atomically" bash -c 'SKILL_ROOT="$1/skill" HOME="$1" bash "$2/deploy.sh" --apply >"$1/out" 2>"$1/err"; [[ $? == 1 && ! -s $1/out && ! -e $1/.claude && -f $1/backups && $(wc -l < $1/err) == 1 ]] && grep -q "not a directory" "$1/err"' _ "$BB" "$S"
RK="$T/race"; mkdir -p "$RK/skill/scripts" "$RK/.local/bin"; cp "$D/skill/scripts/"* "$RK/skill/scripts/"
for r in 1 2 3; do
  for f in token-reduce-paths token-reduce-snippet token-reduce-adaptive; do echo "old$r" > "$RK/.local/bin/$f"; done
  for i in $(seq 8); do (SKILL_ROOT="$RK/skill" HOME="$RK" bash "$S/deploy.sh" --apply >/dev/null 2>"$RK/e$i") & done
  wait
  rr=0; for i in $(seq 8); do [[ ! -s "$RK/e$i" ]] || rr=1; done
  chk "deploy concurrent over existing wrappers round $r" test $rr -eq 0
done
# norm only runs for a folder cd cannot enter, so it is tested on its own, from a folder whose files would match a glob
NM="$T/norm"; mkdir -p "$NM"; : > "$NM/aXb"; : > "$NM/a_b"
normed() { (cd "$NM" && set -u && eval "$(sed -n '/^norm() {/,/^}/p' "$S/token-reduce.sh")" && norm "$1"); }
chk "norm keeps glob characters literal" test "$(normed '/p/a?b/*')" = '/p/a?b/*'
chk "norm keeps consecutive leading .." test "$(normed '../..')|$(normed '../../a')" = '../..|../../a'
chk "norm resolves .. and drops empty segments" test "$(normed '/a/b/../c//./d/')|$(normed 'a/../..')|$(normed '/..')" = '/a/c/d|..|/'
[[ $fails -eq 0 ]] && echo "ALL PASS" || echo "$fails FAILED"; exit $((fails>0))
