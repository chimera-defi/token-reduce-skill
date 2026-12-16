#!/usr/bin/env bash
# Install token-reduce hook + PATH wrappers on the live host. Manual; idempotent.
# Usage: deploy.sh [--dry-run|--apply]. Does not edit settings.json or crontab.
set -eu
mode="${1:---dry-run}"
case "$mode" in --dry-run|--apply) ;; *) echo "usage: $0 [--dry-run|--apply]" >&2; exit 2 ;; esac
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
skill="${SKILL_ROOT:-$(readlink -f "$HOME/.claude/skills/token-reduce" 2>/dev/null || true)}"
[[ -n $skill && -d $skill ]] || { echo "deploy: skill folder not found: ${skill:-$HOME/.claude/skills/token-reduce}" >&2; exit 1; }
skill_dir="$(cd "$skill" 2>/dev/null && pwd -P)" || { echo "deploy: cannot enter skill folder: $skill" >&2; exit 1; }
skill="$skill_dir"
bak=""
tmp="$(mktemp -d)" || { echo 'deploy: could not create a temp folder' >&2; exit 1; }
trap 'rm -rf "$tmp"' EXIT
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
for dst in "${dsts[@]}"; do
  [[ ! -d $dst ]] || { echo "deploy: destination is a directory: $dst" >&2; exit 1; }
done
for i in "${!srcs[@]}"; do
  src="${srcs[$i]}"; dst="${dsts[$i]}"
  if [[ -f $dst && -x $dst ]] && cmp -s "$src" "$dst"; then continue; fi
  if [[ $mode == --dry-run ]]; then
    if [[ -f $dst ]] && cmp -s "$src" "$dst"; then
      echo "== $dst (not executable)"; continue
    fi
    echo "== $dst"; diff -u "$([[ -f $dst ]] && echo "$dst" || echo /dev/null)" "$src" || true; continue
  fi
  if [[ -e $dst || -L $dst ]]; then
    if [[ -z $bak ]]; then
      mkdir -p "$HOME/backups" || { echo 'deploy: could not create the backup folder' >&2; exit 1; }
      bak="$(mktemp -d "$HOME/backups/token-reduce-$(date +%Y%m%d-%H%M%S)-XXXXXX")" || { echo 'deploy: could not create a backup folder' >&2; exit 1; }
    fi
    bflag=-p; [[ -L $dst && ! -e $dst ]] && bflag=-pP
    cp $bflag "$dst" "$bak/$(basename "$dst")" || { echo "deploy: could not back up $dst" >&2; exit 1; }
  fi
  dir="$(dirname "$dst")"
  mkdir -p "$dir" || { echo "deploy: could not create $dir" >&2; exit 1; }
  t="$(mktemp "$dir/.token-reduce.XXXXXX")" || { echo "deploy: could not create a temp file in $dir" >&2; exit 1; }
  if ! cp "$src" "$t" || ! chmod 755 "$t"; then
    rm -f "$t"; echo "deploy: could not install $dst" >&2; exit 1
  fi
  if ! mv -f "$t" "$dst"; then
    rm -f "$t"; echo "deploy: could not install $dst" >&2; exit 1
  fi
  echo "installed $dst"
done
