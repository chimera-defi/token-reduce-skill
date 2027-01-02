#!/usr/bin/env bash
# token-reduce: path finder. Verbs: paths, snippet. Deps: bash, rg, coreutils, git.
set -u
export LC_ALL=C
unset CDPATH
usage() { echo "usage: token-reduce-paths <words...> | token-reduce-snippet <words...>
Lists up to 20 candidate files, 10 plus file:line hits for snippet (paths are ./rel to the repo root)."; }
name="$(basename "$0")"; verb=""
case "$name" in  # an alias name fixes the verb, so "paths" or "snippet" stays a query word
  *snippet*) verb=snippet ;;
  *paths*|*adaptive*) verb=paths ;;
  *) case "${1:-}" in
       paths|snippet) verb="$1"; shift ;;
       -h|--help) ;;
       *) case "$name" in
            token-reduce|token-reduce.sh) ;;
            *) echo "token-reduce: '$name' was removed; use token-reduce-paths <words>" >&2; exit 2 ;;
          esac ;;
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
canon() { local p="$1"; while [[ $p == //* ]]; do p=${p#/}; done; printf '%s' "$p"; }
norm() {  # lexical cleanup for a path cd could not enter; never touches the disk
  local p="$1" pre="" seg out=()
  [[ $p == /* ]] && pre=/
  local IFS=/
  while [[ -n $p ]]; do  # split on / without globbing the segments
    if [[ $p == */* ]]; then seg=${p%%/*}; p=${p#*/}; else seg=$p; p=""; fi
    case $seg in
      ''|.) ;;
      ..) if (( ${#out[@]} )) && [[ ${out[${#out[@]}-1]} != .. ]]; then out=("${out[@]:0:${#out[@]}-1}")
          elif [[ -z $pre ]]; then out+=(..); fi ;;
      *) out+=("$seg") ;;
    esac
  done
  if (( ${#out[@]} )); then printf '%s%s' "$pre" "${out[*]}"; else printf '%s' "$pre"; fi
}
start_dir="$(pwd -P 2>/dev/null)" || start_dir="${PWD:-/}"
abs_norm() {  # canonical path relative to the starting folder; resolves symlinks when possible
  local p="$1" r
  [[ $p == /* ]] || p="$start_dir/$p"
  if type -P realpath >/dev/null 2>&1 && r="$(realpath -m -- "$p" 2>/dev/null)" && [[ -n $r ]]; then
    printf '%s' "$r"; return
  fi
  norm "$p"
}
given="$root"
[[ $given == /* ]] || given="$PWD/$given"
given="$(norm "$given")"
root="$(cd -- "$root" 2>/dev/null && pwd -P)" || { echo 'token-reduce: cannot enter the search root' >&2; exit 2; }
root="$(canon "$root")"
is_gitdir() { [[ -f $1/HEAD && ( -d $1/objects || -f $1/commondir ) ]]; }
in_gitdir() { local d="$1"; while :; do is_gitdir "$d" && return 0; [[ $d == / ]] && return 1; d="${d%/*}"; [[ -n $d ]] || d=/; done; }
in_dotgit() { case $1 in /.git|/.git/*|*/.git|*/.git/*) return 0 ;; esac; return 1; }
if in_dotgit "$given" || in_dotgit "$root" || in_gitdir "$root"; then
  echo 'token-reduce: not searching inside .git; cd into the worktree' >&2; exit 2
fi
contains() { [[ $2 == "$1" || $2 == "$1"/* || ( $1 == / && $2 == /* ) ]]; }
is_under() { [[ $1 == "$2" || $1 == "$2"/* || ( $2 == / && $1 == /* ) ]]; }
protect=(); private=(); credential=(); scan=()
add_private_path() {  # a folder or file the search root must not be inside of
  local c="$1" src="$1" islink=0
  [[ -n $c && ( -e $c || -L $c ) ]] || return 0
  [[ -L $src ]] && islink=1
  c="$(cd -- "$src" 2>/dev/null && pwd -P)" || c="$(abs_norm "$src")"
  [[ -n $c ]] || return 0
  c="$(canon "$c")"
  private+=("$c")
  [[ $islink == 0 && -d $c ]] && scan+=("$c")
}
add_credential_path() {  # like add_private_path, but a git repo inside it stays searchable
  local c="$1" src="$1"
  [[ -n $c && ( -e $c || -L $c ) ]] || return 0
  c="$(cd -- "$src" 2>/dev/null && pwd -P)" || c="$(abs_norm "$src")"
  [[ -n $c ]] && credential+=("$(canon "$c")")
}
walk_symlinks() {
  local -a dirs=("$1"); local i=0 d e
  while (( i < ${#dirs[@]} )); do
    d="${dirs[i]}"; i=$((i + 1))
    for e in "$d"/* "$d"/.*; do
      [[ $e == "$d"/. || $e == "$d"/.. ]] && continue
      [[ -e $e || -L $e ]] || continue
      (( BVISITS++ > 20000 )) && return 0
      [[ -L $e ]] && return 0
      [[ -d $e ]] && dirs+=("$e")
    done
  done
  return 1
}
home_has_symlink_bridge() {  # any symlink on a scanned path or its ancestors can resolve into the root
  local base="$1" c d p
  BVISITS=0
  for base in "$1" ${2:+"$2"}; do
    [[ -L $base || -L $base/workspace ]] && return 0
    for c in secrets agent-memory .config/crss .ssh .gnupg .aws .docker .kube .password-store .config/gcloud .config/gh .local/bin .bun/bin .foundry/bin .codex .claude .gemini .config; do
      d="$base/$c"
      while [[ $d == "$base"/* ]]; do [[ -L $d ]] && return 0; d="${d%/*}"; done
      p="$base/$c"
      [[ -d $p && ! -L $p ]] && { walk_symlinks "$p" && return 0; }
    done
    for c in "$base"/*[hH][oO][lL][dD][oO][uU][tT]* "$base"/.*[hH][oO][lL][dD][oO][uU][tT]*; do
      [[ -L $c ]] && return 0
      [[ -d $c && ! -L $c ]] && { walk_symlinks "$c" && return 0; }
    done
  done
  return 1
}
add_protected_home() {
  local h="$1" p w c rel
  [[ -n $h ]] || return 0
  p="$(cd -- "$h" 2>/dev/null && pwd -P)" || p="$(abs_norm "$h")"
  p="$(canon "$p")"
  [[ -n $p ]] || return 0
  protect+=("$p")
  w=""
  if [[ -d "$p/workspace" || -L "$p/workspace" ]]; then
    w="$(cd -- "$p/workspace" 2>/dev/null && pwd -P)" || w=""
    [[ -n $w ]] && w="$(canon "$w")"
  fi
  [[ -n $w && $w != "$p" ]] && protect+=("$w")
  # skip expensive private/credential scans when root is unrelated to this home
  rel=0
  if contains "$root" "$p" || is_under "$root" "$p"; then rel=1
  elif [[ -n $w ]] && { contains "$root" "$w" || is_under "$root" "$w"; }; then rel=1
  fi
  # a symlinked private/credential/holdout path can resolve into an unrelated root,
  # so the scans may only be skipped when no bridge exists
  if [[ $rel == 0 ]] && home_has_symlink_bridge "$p" "$w"; then rel=1; fi
  [[ $rel == 1 ]] || return 0
  # a private folder is refused when it is the search root, not only when the root contains it
  add_private_path "$p/secrets"
  add_private_path "$p/agent-memory"
  add_private_path "$p/.config/crss"
  # credential stores are never searched as a whole; an installed skill checkout inside one is a repo
  for c in .ssh .gnupg .aws .docker .kube .password-store .config/gcloud .config/gh .local/bin .bun/bin .foundry/bin; do
    add_private_path "$p/$c"
  done
  for c in .codex .claude .gemini .config; do add_credential_path "$p/$c"; done
  for c in "$p"/*[hH][oO][lL][dD][oO][uU][tT]* "$p"/.*[hH][oO][lL][dD][oO][uU][tT]*; do add_private_path "$c"; done
  if [[ -n $w && $w != "$p" ]]; then
    add_private_path "$w/secrets"
    add_private_path "$w/agent-memory"
    add_private_path "$w/.config/crss"
    for c in .ssh .gnupg .aws .docker .kube .password-store .config/gcloud .config/gh .local/bin .bun/bin .foundry/bin; do
      add_private_path "$w/$c"
    done
    for c in .codex .claude .gemini .config; do add_credential_path "$w/$c"; done
    for c in "$w"/*[hH][oO][lL][dD][oO][uU][tT]* "$w"/.*[hH][oO][lL][dD][oO][uU][tT]*; do add_private_path "$c"; done
  fi
}
add_protected_home "${HOME:-}"
# system credential stores outside any home are refused too
for c in /etc/ssh /etc/pki /etc/ssl/private /etc/security /etc/ipsec.d; do add_private_path "$c"; done
# the account's passwd home is protected even when the caller overrides HOME
passwd_home="$(unset HOME; printf '%s' ~)"
if [[ $passwd_home != /* ]]; then
  passwd_home="$(getent passwd "$(id -u 2>/dev/null)" 2>/dev/null | awk -F: 'NR==1{print $6}')"
  [[ $passwd_home == /* ]] || passwd_home=""
fi
add_protected_home "$passwd_home"
collect_private_symlinks() {
  local e
  if type -P find >/dev/null; then
    # find does not follow symlinks, so this lists the symlink entries under real
    # folders only; it also stops at filesystem loops and scans large trees fast.
    # only a directory symlink can lead to a search root or hold further symlinks
    while IFS= read -r -d '' e; do [[ -d $e ]] && add_private_path "$e"; done < <(find "$1" -type l -print0 2>/dev/null)
    return 0
  fi
  local -a dirs=("$1"); local i=0 d
  while (( i < ${#dirs[@]} )); do
    d="${dirs[i]}"; i=$((i + 1))
    for e in "$d"/* "$d"/.*; do
      [[ $e == "$d"/. || $e == "$d"/.. ]] && continue
      [[ -e $e || -L $e ]] || continue
      if [[ -L $e ]]; then [[ -d $e ]] && add_private_path "$e"; continue; fi
      [[ -d $e ]] && dirs+=("$e")
    done
  done
}
declare -A EXPANDED=()
walked=()
for d in ${scan[@]+"${scan[@]}"}; do
  [[ -d $d && ! -L $d ]] || continue
  [[ -n ${EXPANDED[$d]:-} ]] && continue
  EXPANDED[$d]=1
  # a folder already matching the search root settles the refusal below, and a
  # folder inside one already walked has had its symlinks collected; walking
  # either again (say a private symlink to /) makes the scan unbounded
  if contains "$root" "$d" || is_under "$root" "$d"; then continue; fi
  skip=0
  for wr in ${walked[@]+"${walked[@]}"}; do
    if is_under "$d" "$wr"; then skip=1; break; fi
  done
  (( skip )) && continue
  walked+=("$d")
  collect_private_symlinks "$d"
done
unset EXPANDED walked
refused=0
# a root inside a *holdout* folder in $HOME or ~/workspace is refused at any depth
holdout_chain() {
  local base="$1" rest seg
  [[ $root == "$base" || $root == "$base"/* ]] || return 1
  rest="${root#"$base"/}"
  [[ -n $rest ]] || return 1
  while IFS= read -r seg; do
    [[ ${seg,,} == *holdout* ]] && return 0
  done <<<"${rest//\//$'\n'}"
  return 1
}
for h in "${HOME:-}" "$passwd_home"; do
  [[ -n $h ]] || continue
  b="$(cd -- "$h" 2>/dev/null && pwd -P)" || b="$(abs_norm "$h")"
  b="$(canon "$b")"
  [[ -n $b ]] || continue
  # holdout_chain is false outside its base; ~/workspace may resolve outside home, so check both
  holdout_chain "$b" && { refused=1; break; }
  bw="$(cd -- "$b/workspace" 2>/dev/null && pwd -P)" || bw=""
  [[ -n $bw ]] && bw="$(canon "$bw")"
  [[ -n $bw ]] || continue
  holdout_chain "$bw" && { refused=1; break; }
done
for p in ${protect[@]+"${protect[@]}"}; do
  if contains "$root" "$p"; then refused=1; break; fi
done
for p in ${private[@]+"${private[@]}"}; do
  if contains "$root" "$p" || is_under "$root" "$p"; then refused=1; break; fi
done
if [[ $refused == 0 ]]; then
  for p in ${credential[@]+"${credential[@]}"}; do
    if contains "$root" "$p" || { is_under "$root" "$p" && ! is_repo_root "$root"; }; then refused=1; break; fi
  done
fi
if [[ $refused == 1 ]]; then
  echo 'token-reduce: not searching $HOME, ~/workspace or a private folder in them; cd into a repo or set TOKEN_REDUCE_REPO_ROOT to one' >&2
  exit 2
fi

cd -- "$root" || { echo 'token-reduce: cannot enter the search root' >&2; exit 2; }
# hidden files are repo files too, but VCS internals are not; content search skips big and data files
hf=(--hidden -g '!**/.git' -g '!**/.git/**')
inhome=0
for h in "${HOME:-}" "$passwd_home"; do
  [[ -n $h ]] || continue
  b="$(cd -- "$h" 2>/dev/null && pwd -P)" || b="$(abs_norm "$h")"
  b="$(canon "$b")"
  [[ -n $b ]] || continue
  [[ $root == "$b" || $root == "$b"/* ]] && inhome=1
  bw="$(cd -- "$b/workspace" 2>/dev/null && pwd -P)" || bw=""
  [[ -n $bw ]] && bw="$(canon "$bw")"
  [[ -n $bw && ( $root == "$bw" || $root == "$bw"/* ) ]] && inhome=1
done
[[ $inhome == 1 ]] && hf+=(--iglob '!*holdout*')
cx=(--max-filesize 1M -g '!artifacts/token-reduction/**' -g '!*.{jsonl,ndjson,log,csv,tsv}')
ig=(-g '!**/vendor/**' -g '!**/build/**' -g '!**/node_modules/**' -g '!**/dist/**' -g '!**/target/**' -g '!.env*' -g '!*.env')
pf=""; tmp="$(mktemp)" || { echo 'token-reduce: could not create a temp file' >&2; exit 1; }
trap 'rm -f -- "$tmp" ${pf:+"$pf"}' EXIT
patterns=("${words[@]}")
(( ${#patterns[@]} )) || patterns=("$query")
if [[ ${#query} -gt 100000 ]]; then
  pf="$(mktemp)" || { echo 'token-reduce: could not create a temp file' >&2; exit 1; }
  printf '%s\n' "${patterns[@]}" > "$pf" || { echo 'token-reduce: could not write a pattern file' >&2; exit 1; }
  pat=(-f "$pf")
else
  pat=()
  for w in "${patterns[@]}"; do pat+=(-e "$w"); done
fi
# a NUL-safe awk reads rg's --null output, so a newline in a file name cannot split a path;
# records in the line-based sort stream escape backslash, tab and newline
awkbin=""; for a in mawk awk; do
  type -P "$a" >/dev/null || continue
  [[ "$(printf 'a\0b\0' | "$a" 'BEGIN{RS="\0"}{n++} END{print n+0}' 2>/dev/null)" == 2 ]] && { awkbin="$a"; break; }
done
nul=0; [[ -n $awkbin ]] && nul=1; awkbin="${awkbin:-awk}"
nullopt=""; [[ $nul == 1 ]] && nullopt=--null
esc_awk='function esc(s,   o,i,c){o="";for(i=1;i<=length(s);i++){c=substr(s,i,1)
    if(c=="\\")o=o"\\\\";else if(c=="\t")o=o"\\t";else if(c=="\n")o=o"\\n";else o=o c}return o}
  function unesc(s,   o,i,c){o="";for(i=1;i<=length(s);i++){c=substr(s,i,1)
    if(c!="\\"){o=o c;continue}i++
    if(i>length(s)){o=o"\\";break}c=substr(s,i,1)
    if(c=="t")o=o"\t";else if(c=="n")o=o"\n";else o=o c}return o}'
# rg prints binary-file notices on stdout without the NUL path separator; they are not hits.
# a notice about a file whose name has a newline spans several lines, so hold path fragments
# until a NUL-bearing line proves they are a real path, and drop them with the notice
warn_filter='BEGIN{RS="\n"}
  index($0,"\0") {if(buf!=""){printf "%s",buf; buf=""} print; next}
  /: (WARNING: stopped searching binary file|binary file matches)/ {buf=""; next}
  {buf=buf $0 "\n"}
  END {if(buf!="") printf "%s",buf}'
merge_st() { local r="$1"; [[ $r -le 1 || $st -eq 124 ]] || st=$r; }
scan_paths() {  # rank file paths by how many query words they contain; returns rg's status
  timeout 20 rg --no-config --files "${hf[@]}" "${ig[@]}" -g '!artifacts/token-reduction/**' $nullopt 2>/dev/null \
    | "$awkbin" -v nul="$nul" "$esc_awk"'
        BEGIN {
          cnt=0; while ((getline l < "/dev/fd/3") > 0) { q = cnt++ ? q "\n" l : l }
          n=0; while ((getline l < "/dev/fd/4") > 0) if (l != "") {
            m=split(l,a," "); for (i=1;i<=m;i++) w[++n]=a[i]
          }
          if (!n) { w[1]=q; n=1 }
          RS = nul ? "\0" : "\n"
        }
        $0 != "" {p=tolower($0); s=0; for(i=1;i<=n;i++) if(index(p,w[i])) s++; if(s) printf "P\t%d\t%s\n", s, esc($0)}' \
        3<<<"${query,,}" 4<<<"${words[*]:-}"
  local r=${PIPESTATUS[0]}
  return "$r"
}
rank() { sort -s -t$'\t' -k1,1r -k2,2nr -k3 \
  | "$awkbin" -F'\t' -v top="$top" "$esc_awk"'{p=$3; for(i=4;i<=NF;i++) p=p "\t" $i; if(!seen[p]++ && n++ < top) print "./" unesc(p)}'; }
st=0
if [[ $verb == paths ]]; then
  scan_paths > "$tmp"
  merge_st "$?"
  pcount=0
  while (( pcount < top )) && IFS= read -r _; do pcount=$((pcount + 1)); done < "$tmp"
  if (( pcount < top )); then
    if [[ $nul == 1 ]]; then
      timeout 20 rg --no-config -c --null -i -F --no-messages "${hf[@]}" "${cx[@]}" "${ig[@]}" "${pat[@]}" . 2>/dev/null </dev/null \
        | "$awkbin" "$warn_filter" \
        | "$awkbin" "$esc_awk"' BEGIN{RS="\0"}
          NR==1 {p=$0; next}
          {i=index($0,"\n"); if(!i) next
           s=p; if(substr(s,1,2)=="./") s=substr(s,3)
           printf "C\t%s\t%s\n", substr($0,1,i-1), esc(s)
           p=substr($0,i+1)}' >> "$tmp"
    else
      timeout 20 rg --no-config -c -i -F --no-messages "${hf[@]}" "${cx[@]}" "${ig[@]}" "${pat[@]}" . 2>/dev/null </dev/null \
        | "$awkbin" "$esc_awk"' {if(match($0, /:[0-9]+$/)) {
            s=substr($0,1,RSTART-1); if(substr(s,1,2)=="./") s=substr(s,3)
            printf "C\t%s\t%s\n", substr($0,RSTART+1), esc(s)} }' >> "$tmp"
    fi
    merge_st "${PIPESTATUS[0]}"
  fi
  list="$(set -o pipefail; rank < "$tmp")"
  outst=$?
  [[ $st -ne 0 || $outst -eq 0 ]] || st=$outst
else
  list="$(
    set -o pipefail
    {
      st=0  # 124 = a search hit the 20 s cap, 2 = rg reported an error
      scan_paths; merge_st "$?"
      # one rg pass feeds both the per-file counts and the printed hits;
      # keep only the first 40 hit lines so a common query cannot fill /tmp
      rgcmd=(timeout 20 rg --no-config -n --null -i -F --no-messages --max-columns 200 "${hf[@]}" "${cx[@]}" "${ig[@]}" "${pat[@]}" .)
      if [[ $nul == 1 ]]; then
        "${rgcmd[@]}" 2>/dev/null </dev/null \
          | "$awkbin" "$warn_filter" \
          | HF="$tmp" "$awkbin" "$esc_awk"' BEGIN{RS="\0"}
            NR==1 {p=$0; if(substr(p,1,2)=="./") p=substr(p,3); next}
            {i=index($0,"\n"); if(!i) next
             line=substr($0,1,i-1)
             if(p!="") {c[p]++; if(nh<40) {print p ":" line > ENVIRON["HF"]; nh++}}
             p=substr($0,i+1); if(substr(p,1,2)=="./") p=substr(p,3)}
            END {for(p in c) printf "C\t%d\t%s\n", c[p], esc(p)}'
      else
        "${rgcmd[@]}" 2>/dev/null </dev/null | tr '\0' '\001' \
          | HF="$tmp" "$awkbin" "$esc_awk"' {i=index($0,"\001"); if(i) {
              p=substr($0,1,i-1); if(substr(p,1,2)=="./") p=substr(p,3); c[p]++
              if(nh<40) {print p ":" substr($0,i+1) > ENVIRON["HF"]; nh++}
            }}
            END {for(p in c) printf "C\t%d\t%s\n", c[p], esc(p)}'
      fi
      merge_st "${PIPESTATUS[0]}"
      exit "$st"
    } | rank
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
  cat -- "$tmp"
fi
exit 0
