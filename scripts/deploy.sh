#!/usr/bin/env bash
# Install token-reduce hook + PATH wrappers on the live host. Manual; idempotent.
# Usage: deploy.sh [--dry-run|--apply]. Does not edit settings.json or crontab.
set -eu
unset CDPATH
[[ $# -le 1 ]] || { echo "usage: $0 [--dry-run|--apply]" >&2; exit 2; }
mode="${1-}"
if [[ $# -eq 0 ]]; then mode="--dry-run"; fi
case "$mode" in --dry-run|--apply) ;; *) echo "usage: $0 [--dry-run|--apply]" >&2; exit 2 ;; esac
[[ -n ${HOME:-} ]] || { echo 'deploy: HOME is not set' >&2; exit 1; }
[[ $HOME == /* ]] || { echo "deploy: HOME must be an absolute path: $HOME" >&2; exit 1; }
home="$(readlink -f -- "$HOME")" || { echo "deploy: cannot resolve HOME: $HOME" >&2; exit 1; }
HOME="$home"
here="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
skill="${SKILL_ROOT:-$(readlink -f -- "$HOME/.claude/skills/token-reduce" 2>/dev/null || true)}"
[[ -n $skill && -d $skill ]] || { echo "deploy: skill folder not found: ${skill:-$HOME/.claude/skills/token-reduce}" >&2; exit 1; }
resolved="$(cd -- "$skill" 2>/dev/null && pwd -P)" || { echo "deploy: cannot enter skill folder: $skill" >&2; exit 1; }
skill="$resolved"
bak=""
tmp="$(mktemp -d)" || { echo 'deploy: could not create a temp folder' >&2; exit 1; }
trap 'rm -rf -- "$tmp"' EXIT
backup_file() {  # src dst target: returns 2 if dst was replaced with src meanwhile
  local tries=0
  while ! cp -a -- "$2" "$3" 2>/dev/null; do
    if [[ -f $2 && ! -L $2 && -x $2 ]] && cmp -s -- "$1" "$2"; then return 2; fi
    tries=$((tries + 1)); [[ $tries -lt 5 ]] || return 1
    rm -f -- "$3" 2>/dev/null || true
    sleep 0.05 2>/dev/null || true
  done
  return 0
}
srcs=("$here/symlink-find-hint.py")
dsts=("$HOME/.claude/hooks/token-reduce/symlink-find-hint.py")
for n in paths snippet adaptive; do
  [[ -f $skill/scripts/token-reduce-$n.sh && -x $skill/scripts/token-reduce-$n.sh ]] || { echo "deploy: missing or non-executable finder: $n" >&2; exit 1; }
  printf '#!/usr/bin/env bash\nexec %q "$@"\n' "$skill/scripts/token-reduce-$n.sh" > "$tmp/w-$n"
  srcs+=("$tmp/w-$n"); dsts+=("$HOME/.local/bin/token-reduce-$n")
done
for n in manage settings setup structural telemetry-sync updates; do
  printf '#!/usr/bin/env bash\necho "token-reduce-%s was removed (2026-11-08 shrink); use token-reduce-paths <words>" >&2\nexit 2\n' "$n" > "$tmp/w-$n"
  srcs+=("$tmp/w-$n"); dsts+=("$HOME/.local/bin/token-reduce-$n")
done
check_parents() {
  local p q found=""; p="$(dirname -- "$1")"
  while [[ -n $p && $p != / && $p != . ]]; do
    if [[ ( -e $p || -L $p ) && ! -d $p ]]; then
      echo "deploy: destination parent is not a directory: $p" >&2; exit 1
    fi
    if [[ -d $p ]]; then found="$p"; break; fi
    q="$(dirname -- "$p")"
    [[ $q != "$p" ]] || break
    p="$q"
  done
  [[ -n $found ]] || found="$p"
  if [[ $mode == --apply && ( ! -w $found || ! -x $found ) ]]; then
    echo "deploy: destination folder is not writable: $found" >&2; exit 1
  fi
}
for dst in "${dsts[@]}"; do
  [[ ! -d $dst ]] || { echo "deploy: destination is a directory: $dst" >&2; exit 1; }
  check_parents "$dst"
done
if [[ $mode == --apply ]]; then
  need=0
  for i in "${!srcs[@]}"; do
    src="${srcs[$i]}"; dst="${dsts[$i]}"
    [[ -e $dst || -L $dst ]] || continue
    if [[ -f $dst && ! -L $dst ]] && cmp -s -- "$src" "$dst" && [[ -x $dst ]]; then continue; fi
    need=1; break
  done
  if [[ $need == 1 ]]; then check_parents "$HOME/backups/.token-reduce-preflight"; fi
fi
for i in "${!srcs[@]}"; do
  src="${srcs[$i]}"; dst="${dsts[$i]}"
  if [[ -f $dst && ! -L $dst ]] && cmp -s -- "$src" "$dst"; then
    [[ -x $dst ]] && continue
    if [[ $mode == --dry-run ]]; then echo "== $dst (not executable)"; continue; fi
  fi
  if [[ $mode == --dry-run ]]; then
    echo "== $dst"; diff -u -- "$([[ -f $dst && ! -L $dst ]] && echo "$dst" || echo /dev/null)" "$src" || true; continue
  fi
  if [[ -e $dst || -L $dst ]]; then
    if [[ -z $bak ]]; then
      mkdir -p -- "$HOME/backups" || { echo 'deploy: could not create the backup folder' >&2; exit 1; }
      bak="$(mktemp -d -- "$HOME/backups/token-reduce-$(date +%Y%m%d-%H%M%S)-XXXXXX")" || { echo 'deploy: could not create a backup folder' >&2; exit 1; }
    fi
    rc=0; backup_file "$src" "$dst" "$bak/$(basename -- "$dst")" || rc=$?
    if [[ $rc -eq 2 ]]; then
      if rmdir -- "$bak" 2>/dev/null; then bak=""; fi
      continue
    elif [[ $rc -ne 0 ]]; then
      echo "deploy: could not back up $dst" >&2; exit 1
    fi
  fi
  dir="$(dirname -- "$dst")"
  mkdir -p -- "$dir" || { echo "deploy: could not create $dir" >&2; exit 1; }
  t="$(mktemp -- "$dir/.token-reduce.XXXXXX")" || { echo "deploy: could not create a temp file in $dir" >&2; exit 1; }
  if ! cp -- "$src" "$t" || ! chmod 755 -- "$t"; then
    rm -f -- "$t"; echo "deploy: could not install $dst" >&2; exit 1
  fi
  if ! mv -f -- "$t" "$dst"; then
    rm -f -- "$t"; echo "deploy: could not install $dst" >&2; exit 1
  fi
  echo "installed $dst"
done
