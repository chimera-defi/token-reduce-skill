#!/usr/bin/env bash
# token-reduce: path finder. Verbs: paths, snippet. Deps: bash, rg, coreutils, git.
set -u
export LC_ALL=C
usage() { echo "usage: token-reduce-paths <words...> | token-reduce-snippet <words...>
Lists up to 20 candidate files, 10 plus file:line hits for snippet (paths are ./rel to the repo root)."; }
name="$(basename "$0")"; verb=""
case "${1:-}" in
  paths|snippet) verb="$1"; shift ;;
  -h|--help) usage; exit 0 ;;
  *) case "$name" in
       token-reduce.sh) usage >&2; exit 2 ;;
       *snippet*) verb=snippet ;;
       *paths*|*adaptive*) verb=paths ;;
       token-reduce|token-reduce.sh) ;;
       *) echo "token-reduce: '$name' was removed; use token-reduce-paths <words>" >&2; exit 2 ;;
     esac ;;
esac
case "${1:-}" in -h|--help) usage; exit 0 ;; esac
[[ -n $verb ]] || { usage >&2; exit 2; }
[[ $# -gt 0 ]] || { usage >&2; exit 2; }
type -P rg >/dev/null || { echo 'token-reduce: rg (ripgrep) not found' >&2; exit 3; }
if [[ -n ${TOKEN_REDUCE_REPO_ROOT:-} && ! -d $TOKEN_REDUCE_REPO_ROOT ]]; then
  echo 'token-reduce: TOKEN_REDUCE_REPO_ROOT is not a folder' >&2; exit 2
fi
query="$*"
query="${query//$'\n'/ }"
[[ -n ${query//[[:space:]]/} ]] || { usage >&2; exit 2; }
top=20; [[ $verb == snippet ]] && top=10

stop=" find path paths repo this that only return the and for with use using script scripts file files where how "
words=()
while IFS= read -r w; do
  [[ ${#w} -ge 3 && $stop != *" $w "* ]] && words+=("$w")
done < <(printf '%s' "${query,,}" | tr -cs 'a-z0-9_.-' '\n' | awk '!s[$0]++')
words=("${words[@]:0:6}")
pat=()
if [[ ${#words[@]} -eq 0 ]]; then pat=(-e "$query"); else for w in "${words[@]}"; do pat+=(-e "$w"); done; fi

is_repo_root() {
  [[ -f $1/.git/HEAD ]] && return 0
  if [[ -f $1/.git ]]; then
    local line=""
    IFS= read -r -n 64 line < "$1/.git"
    [[ $line == gitdir:* ]] && return 0
  fi
  return 1
}
root="${TOKEN_REDUCE_REPO_ROOT:-}"
if [[ -z $root ]]; then
  root="$(pwd -P 2>/dev/null)" || root="$PWD"
  d="$root"
  while [[ $d != / ]] && ! is_repo_root "$d"; do d="$(dirname "$d")"; done
  is_repo_root "$d" && root="$d"
fi
root="$(cd -- "$root" 2>/dev/null && pwd -P)" || { echo 'token-reduce: cannot enter the search root' >&2; exit 2; }
home=""; [[ -n ${HOME:-} ]] && { home="$(cd -- "$HOME" 2>/dev/null && pwd -P)" || home="$HOME"; }
ws=""; [[ -n $home ]] && ws="$(cd -- "$home/workspace" 2>/dev/null && pwd -P)" || ws=""
contains() { [[ $2 == "$1" || $2 == "$1"/* || ( $1 == / && $2 == /* ) ]]; }
if { [[ -n $home ]] && contains "$root" "$home"; } || { [[ -n $ws ]] && contains "$root" "$ws"; }; then
  echo 'token-reduce: not searching $HOME or ~/workspace as a whole; cd into a repo or set TOKEN_REDUCE_REPO_ROOT to one' >&2
  exit 2
fi

cd -- "$root" || { echo 'token-reduce: cannot enter the search root' >&2; exit 2; }
# hidden files are repo files too, but VCS internals are not; content search skips big and data files
hf=(--hidden -g '!**/.git' -g '!**/.git/**')
cx=(--max-filesize 1M -g '!artifacts/token-reduction/**' -g '!*.{jsonl,ndjson,log,csv,tsv}')
hits=""
pscan=""
if [[ $verb == snippet ]]; then
  hits="$(mktemp)" || { echo 'token-reduce: could not create a temp file' >&2; exit 1; }
else
  pscan="$(mktemp)" || { echo 'token-reduce: could not create a temp file' >&2; exit 1; }
fi
trap 'rm -f "$hits" "$pscan"' EXIT
merge_st() { local r="$1"; [[ $r -le 1 || $st -eq 124 ]] || st=$r; }
st=0
if [[ $verb == paths ]]; then
  timeout 20 rg --files "${hf[@]}" -g '!artifacts/token-reduction/**' 2>/dev/null \
    | awk '
        BEGIN {
          cnt=0; while ((getline l < "/dev/fd/3") > 0) { q = cnt++ ? q "\n" l : l }
          n=0; while ((getline l < "/dev/fd/4") > 0) if (l != "") {
            m=split(l,a," "); for (i=1;i<=m;i++) w[++n]=a[i]
          }
          if (!n) { w[1]=q; n=1 }
        }
        {p=tolower($0); s=0; for(i=1;i<=n;i++) if(index(p,w[i])) s++; if(s) printf "P\t%d\t%s\n", s, $0}' \
        3<<<"${query,,}" 4<<<"${words[*]:-}" > "$pscan"
  r=${PIPESTATUS[0]}
  merge_st "$r"
  pcount=0
  while (( pcount < top )) && IFS= read -r _; do pcount=$((pcount + 1)); done < "$pscan"
  if (( pcount < top )); then
    timeout 20 rg -c -i -F --no-messages "${hf[@]}" "${cx[@]}" "${pat[@]}" . 2>/dev/null </dev/null \
      | sed 's/^\(\.\/\)\?\(.*\):\([0-9][0-9]*\)$/C\t\3\t\2/' >> "$pscan"
    r=${PIPESTATUS[0]}
    merge_st "$r"
  fi
  list="$(set -o pipefail; sort -s -t$'\t' -k1,1r -k2,2nr -k3 "$pscan" \
    | awk -F'\t' -v top="$top" '{p=$3; for(i=4;i<=NF;i++) p=p "\t" $i
        if(!seen[p]++ && n++ < top) print "./" p}')"
  outst=$?
  [[ $st -ne 0 || $outst -eq 0 ]] || st=$outst
else
  list="$(
    set -o pipefail
    {
      st=0  # 124 = a search hit the 20 s cap, 2 = rg reported an error
      timeout 20 rg --files "${hf[@]}" -g '!artifacts/token-reduction/**' 2>/dev/null \
        | awk '
            BEGIN {
              cnt=0; while ((getline l < "/dev/fd/3") > 0) { q = cnt++ ? q "\n" l : l }
              n=0; while ((getline l < "/dev/fd/4") > 0) if (l != "") {
                m=split(l,a," "); for (i=1;i<=m;i++) w[++n]=a[i]
              }
              if (!n) { w[1]=q; n=1 }
            }
            {p=tolower($0); s=0; for(i=1;i<=n;i++) if(index(p,w[i])) s++; if(s) printf "P\t%d\t%s\n", s, $0}' \
            3<<<"${query,,}" 4<<<"${words[*]:-}"
      r=${PIPESTATUS[0]}; [[ $r -le 1 || $st -eq 124 ]] || st=$r
      # one rg pass feeds both the per-file counts and the printed hits;
      # keep only the first 40 hit lines so a common query cannot fill /tmp
      if type -P mawk >/dev/null && [[ "$(printf 'a\0b\n' | mawk '{print index($0,"\0")}' 2>/dev/null)" == 2 ]]; then
        timeout 20 rg -n --null -i -F --no-messages --max-columns 200 "${hf[@]}" "${cx[@]}" "${pat[@]}" . 2>/dev/null </dev/null \
          | mawk -v hf="$hits" '{i=index($0,"\0"); if(i) {
              p=substr($0,1,i-1); if(substr(p,1,2)=="./") p=substr(p,3); c[p]++
              if(nh<40) {print p ":" substr($0,i+1) > hf; nh++}
            }}
            END {for(p in c) printf "C\t%d\t%s\n", c[p], p}'
        r=${PIPESTATUS[0]}; [[ $r -le 1 || $st -eq 124 ]] || st=$r
      else
        timeout 20 rg -n --null -i -F --no-messages --max-columns 200 "${hf[@]}" "${cx[@]}" "${pat[@]}" . 2>/dev/null </dev/null \
          | tr '\0' '\001' \
          | awk -v hf="$hits" '{i=index($0,"\001"); if(i) {
              p=substr($0,1,i-1); if(substr(p,1,2)=="./") p=substr(p,3); c[p]++
              if(nh<40) {print p ":" substr($0,i+1) > hf; nh++}
            }}
            END {for(p in c) printf "C\t%d\t%s\n", c[p], p}'
        r=${PIPESTATUS[0]}; [[ $r -le 1 || $st -eq 124 ]] || st=$r
      fi
      exit "$st"
    } | sort -s -t$'\t' -k1,1r -k2,2nr -k3 \
      | awk -F'\t' -v top="$top" '{p=$3; for(i=4;i<=NF;i++) p=p "\t" $i
          if(!seen[p]++ && n++ < top) print "./" p}'
  )"; st=$?
fi
if [[ -z $list ]]; then
  case $st in
    0) echo "No results found."; exit 0 ;;
    124) echo 'token-reduce: search timed out after 20 s; no results' >&2 ;;
    *) echo 'token-reduce: no results, and rg reported an error, so the search may be incomplete' >&2 ;;
  esac
  exit 1
fi
if [[ $st -eq 124 ]]; then
  echo 'token-reduce: search timed out after 20 s; the list may be incomplete' >&2
elif [[ $st -ne 0 ]]; then
  echo 'token-reduce: rg reported an error; the list may be incomplete' >&2
fi
printf '%s\n' "$list"
if [[ $verb == snippet ]]; then
  echo
  head -n 40 "$hits"
fi
exit 0
