#!/usr/bin/env bash
# Deterministic latency benchmark for the two hot entry points. Run: bash tests/bench_perf.sh
set -u
export LC_ALL=C
S="$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts" && pwd)"
tmp="$(mktemp -d)" || { echo 'bench: could not create a temp folder' >&2; exit 1; }
trap 'rm -rf -- "$tmp"' EXIT
T="$(cd -- "$tmp" 2>/dev/null && pwd -P)" || { echo 'bench: cannot enter the temp folder' >&2; exit 1; }
repo="$T/repo"; home="$T/home"
mkdir -p "$repo" "$home/real"
ln -s "$home/real" "$home/linkdir"

words=(alpha beta gamma delta epsilon parser worker config cache queue input output value result plain other)
declare -a blocks
for v in {0..9}; do
  block=''
  for i in {1..30}; do
    line="${words[$(((i+v)%16))]} ${words[$(((i*3+v)%16))]} ${words[$(((i*5+v)%16))]} ${words[$(((i*7+v)%16))]}"
    block+="$line"$'\n'
  done
  blocks[$v]=$block
done
for d in {0..119}; do
  dir=$(printf '%s/mod%03d' "$repo" "$d")
  mkdir -p "$dir"
  for f in {0..34}; do
    name=$(printf 'file_%03d.txt' "$f")
    if (( d < 30 && f == 0 )); then
      name=session_send_timers.txt
    fi
    if (( (d*35+f)%97 == 0 )); then
      { printf 'content marker wombat appears here\n'; printf '%s' "${blocks[$(((d+f)%10))]}"; } >"$dir/$name"
    else
      printf '%s' "${blocks[$(((d+f)%10))]}" >"$dir/$name"
    fi
  done
done
awk 'BEGIN{for(i=0;i<3000;i++) print "quokka dense"}' > "$repo/mod000/dense.txt"

export HOME="$home" TOKEN_REDUCE_REPO_ROOT="$repo"
cd "$repo" || exit 1

printf '%s' "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"echo hello\"},\"cwd\":\"$home\"}" > "$T/hook-nofind.json"
printf '%s' "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"echo find mention only\"},\"cwd\":\"$home\"}" > "$T/hook-findword.json"
printf '%s' "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"find linkdir -name x\"},\"cwd\":\"$home\"}" > "$T/hook-hit.json"

time_case() {
  local label="$1" input="$2"; shift 2
  local times="$T/$label.times" timefile="$T/$label.time"
  local out="$T/$label.out" err="$T/$label.err"
  : >"$times"
  local i rc=0
  local start end
  run_once() {
    if [[ -n $input ]]; then "$@" <"$input" >"$out" 2>"$err"; else "$@" >"$out" 2>"$err"; fi
  }
  for i in 1 2; do run_once "$@"; done
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21; do
    start=${EPOCHREALTIME/./}
    run_once "$@"
    rc=$?
    end=${EPOCHREALTIME/./}
    printf '%s\n' "$((end-start))" >>"$times"
  done
  if (( rc != 0 )); then
    printf '%-22s FAILED rc=%s\n' "$label" "$rc"
    failed=1
    return 1
  fi
  if [[ -n $input ]]; then
    /usr/bin/time -q -f '%M' -o "$timefile" "$@" <"$input" >/dev/null 2>/dev/null
  else
    /usr/bin/time -q -f '%M' -o "$timefile" "$@" >/dev/null 2>/dev/null
  fi
  local stats median mean min max maxrss sha lines errbytes hashin
  stats="$(sort -n "$times" | awk '{a[NR]=$1; sum+=$1} END{printf "%.1f %.1f %.1f %.1f", a[int((NR+1)/2)]/1000, sum/NR/1000, a[1]/1000, a[NR]/1000}')"
  read -r median mean min max <<<"$stats"
  read -r maxrss < "$timefile"
  hashin="$out"
  if [[ $label == snippet-* ]]; then
    hashin="$T/$label.norm"
    {
      awk 'BEGIN{before=1} before{print} $0 == ""{before=0}' "$out"
      sed '1,/^$/d' "$out" | sort
    } >"$hashin"
  fi
  sha="$(sha256sum "$hashin")"; sha="${sha:0:16}"
  lines="$(awk 'END{print NR}' "$out")"
  errbytes="$(wc -c < "$err")"; errbytes="${errbytes//[[:space:]]/}"
  printf '%-22s median_ms=%s mean_ms=%s min_ms=%s max_ms=%s max_rss_kb=%s rc=%s sha256=%s lines=%s stderr_bytes=%s\n' \
    "$label" "$median" "$mean" "$min" "$max" "$maxrss" "$rc" "$sha" "$lines" "$errbytes"
}

failed=0
printf 'fixture files=4201 bytes=%s\n' "$(du -sk "$repo" | awk '{print $1}')"
time_case hook-no-find "$T/hook-nofind.json" /usr/bin/python3 "$S/symlink-find-hint.py"
time_case hook-find-word "$T/hook-findword.json" /usr/bin/python3 "$S/symlink-find-hint.py"
time_case hook-symlink-hit "$T/hook-hit.json" /usr/bin/python3 "$S/symlink-find-hint.py"
time_case paths-path-heavy '' "$S/token-reduce-paths.sh" session send timers
time_case paths-content-only '' "$S/token-reduce-paths.sh" wombat
time_case snippet-content '' "$S/token-reduce-snippet.sh" quokka
time_case paths-no-hit '' "$S/token-reduce-paths.sh" zz-no-such-token
exit "$failed"
