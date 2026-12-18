#!/usr/bin/env bash
# Regression tests for tests/bench_perf.sh. Run: bash tests/test_bench_defects.sh
set -u
S="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BENCH="$S/tests/bench_perf.sh"
T="$(mktemp -d)" || exit 1
trap 'rm -rf -- "$T"' EXIT
T="$(cd -- "$T" && pwd -P)" || exit 1
fails=0
ok() { echo "PASS $1"; }
bad() { echo "FAIL $1 ${2:-}"; fails=$((fails+1)); }

if command -v localedef >/dev/null 2>&1 && mkdir -p "$T/loc" && localedef -i de_DE -f UTF-8 "$T/loc/de_DE.UTF-8" 2>/dev/null; then
  LOCPATH="$T/loc" LC_ALL=de_DE.UTF-8 bash "$BENCH" >"$T/de.out" 2>"$T/de.err"
  rc=$?
  if [[ $rc == 0 && $(grep -Ec 'median_ms=[0-9]+\.[0-9]+' "$T/de.out") -ge 7 && ! -s "$T/de.err" ]]; then
    ok "bench keeps C numeric formatting under a comma-decimal locale"
  else
    bad "bench keeps C numeric formatting under a comma-decimal locale" "rc=$rc err=$(tr '\n' '|' < "$T/de.err") out=$(head -2 "$T/de.out" | tr '\n' '|')"
  fi
else
  echo "SKIP bench locale test (localedef de_DE unavailable)"
fi

mkdir -p "$T/fail-rg"
printf '#!/bin/sh\nexit 2\n' > "$T/fail-rg/rg"
chmod +x "$T/fail-rg/rg"
PATH="$T/fail-rg:$PATH" bash "$BENCH" >"$T/fr.out" 2>"$T/fr.err"
rc=$?
if [[ $rc != 0 ]] && ! grep -q 'Command exited with non-zero status' "$T/fr.out" "$T/fr.err"; then
  ok "bench fails cleanly when a measured command exits non-zero"
else
  bad "bench fails cleanly when a measured command exits non-zero" "rc=$rc out=$(grep -m1 'paths-path-heavy' "$T/fr.out" || true)"
fi

if (( EUID != 0 )); then
  mkdir -p "$T/shims" "$T/cwd1" "$T/cwd2"
  cat > "$T/shims/mkdir" <<'SH'
#!/usr/bin/env bash
for a in "$@"; do
  case $a in
    /repo|/repo/*|/home|/home/*) printf '%s\n' "$a" >> "$BAD_LOG"; exit 1 ;;
  esac
done
exec /usr/bin/mkdir "$@"
SH
  cat > "$T/shims/ln" <<'SH'
#!/usr/bin/env bash
for a in "$@"; do
  case $a in
    /repo|/repo/*|/home|/home/*) printf '%s\n' "$a" >> "$BAD_LOG"; exit 1 ;;
  esac
done
exec /usr/bin/ln "$@"
SH
  cat > "$T/shims/mktemp" <<'SH'
#!/usr/bin/env bash
exit 1
SH
  chmod +x "$T/shims/mkdir" "$T/shims/ln" "$T/shims/mktemp"
  (cd "$T/cwd1" && BAD_LOG="$T/bad1" PATH="$T/shims:$PATH" bash "$BENCH") >"$T/t1.out" 2>"$T/t1.err"
  rc=$?
  if [[ $rc != 0 && ! -s "$T/bad1" && -d "$T/cwd1" && $(cat "$T/t1.err") == 'bench: could not create a temp folder' ]]; then
    ok "bench fails cleanly when mktemp cannot create the temp folder"
  else
    bad "bench fails cleanly when mktemp cannot create the temp folder" "rc=$rc cwd=$(test -d "$T/cwd1" && echo kept || echo gone) bad=$(cat "$T/bad1" 2>/dev/null | tr '\n' '|') err=$(tr '\n' '|' < "$T/t1.err")"
  fi

  : > "$T/notadir"
  cat > "$T/shims/mktemp" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$FAKE_TMP"
SH
  chmod +x "$T/shims/mktemp"
  (cd "$T/cwd2" && FAKE_TMP="$T/notadir" BAD_LOG="$T/bad2" PATH="$T/shims:$PATH" bash "$BENCH") >"$T/t2.out" 2>"$T/t2.err"
  rc=$?
  if [[ $rc != 0 && ! -s "$T/bad2" && $(cat "$T/t2.err") == 'bench: cannot enter the temp folder' && ! -e "$T/notadir" ]]; then
    ok "bench fails cleanly when the temp folder cannot be entered"
  else
    bad "bench fails cleanly when the temp folder cannot be entered" "rc=$rc bad=$(cat "$T/bad2" 2>/dev/null | tr '\n' '|') err=$(tr '\n' '|' < "$T/t2.err")"
  fi
else
  echo "SKIP bench temp-failure tests (running as root)"
fi

[[ $fails -eq 0 ]] && echo "ALL PASS" || echo "$fails FAILED"
exit $((fails > 0))
