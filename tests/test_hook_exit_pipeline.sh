#!/usr/bin/env bash
# Regression test: exit in a pipeline or background subshell does not end the shell.
set -u
S="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d)" || exit 1
trap 'rm -rf -- "$T"' EXIT
mkdir -p "$T/real"
ln -s "$T/real" "$T/linkdir"
bash_in() {
  python3 -c 'import json,sys; print(json.dumps({"tool_name":"Bash","cwd":sys.argv[1],"tool_input":{"command":sys.argv[2]}}))' "$T" "$1" \
    | HOME="$T" python3 "$S/scripts/symlink-find-hint.py"
}
out1="$(bash_in "exit | cat; find $T/linkdir")"
out2="$(bash_in "exit & find $T/linkdir")"
if [[ $out1 == *additionalContext* && $out2 == *additionalContext* ]]; then
  echo "PASS hook hints find after a subshell exit"
else
  echo "FAIL hook hints find after a subshell exit out1=$out1 out2=$out2"
  exit 1
fi
