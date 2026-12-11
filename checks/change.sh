#!/bin/bash -p
# Changes one file the guards keep your coding agent from editing (its settings and hooks, shell start-up files, git
# config), with the new version the agent wrote somewhere it may write. Shows the difference and applies it only after
# you type apply. Only you can: it refuses inside an agent or without a terminal, whatever agent prepared the file.
# Usage: checks/change.sh TARGET PROPOSED
# Exit: 0 changed, or nothing to change; 1 not changed; 2 refused (usage, or a file it won't take or change);
#       3 you run the sudo command it prints; 4 not run by a person in a terminal, or not a signed release
unset BASH_ENV ENV CDPATH
case "$0" in */*) here="${0%/*}" ;; *) here=. ;; esac  # no PATH lookup (dirname) before the agent check
# Only a copy that is exactly a signed release, checked before anything else is sourced.
. "$here/lib/repo.sh"
fortkeep_release_gate "$here/.." || exit 4
. "$here/lib/common.sh"
fortkeep_clean_start "$0" "$@"
. "$here/lib/agent.sh"
[ $# -eq 2 ] && [ -n "$1" ] && [ -n "$2" ] || { echo "usage: fortkeep change FILE NEW_VERSION" >&2; exit 2; }

# /bin/ps is fixed here on purpose: no environment variable may switch the agent check off.
fortkeep_require_person /bin/ps
umask 077
MAX=5242880
refuse() { echo "$1" >&2; exit "${2:-2}"; }
# The physical path, symlinks resolved; a last part that doesn't exist yet is kept as named.
canon() {
  local r
  if [ -e "$1" ] || [ -L "$1" ]; then r="$(fortkeep_realpath "$1")"
  else r="$(fortkeep_realpath "${1%/*}")" && [ -n "$r" ] && r="$r/${1##*/}"; fi
  printf '%s\n' "$r"
}
lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
# PATH spelled from HOME when it is under it, so ~ and the folder rules below see it.
homed() { case "$1" in "$H"|"$H"/*) printf '%s\n' "$HOME${1#"$H"}" ;; *) printf '%s\n' "$1" ;; esac; }
quote() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }
# Characters that show as nothing, or turn text around: soft hyphen, the Arabic letter mark, zero-width and direction
# marks (U+200B-200F, 202A-202E, 2060-2069), variation selectors, the byte-order mark, and all of the tags block.
HIDDEN='\xc2\xad|\xd8\x9c|\xe2\x80[\x8b-\x8f\xaa-\xae]|\xe2\x81[\xa0-\xa9]|\xef\xb8[\x80-\x8f]|\xef\xbb\xbf|\xf3\xa0[\x80-\xbf][\x80-\xbf]'
export HIDDEN
# What the files hold is shown, never obeyed: control characters (but tab) are removed, then the C1 ones (again while
# removing one joins the bytes of another), and the hidden characters are shown by their code, so no line can hide
# or rewrite another.
show() {
  /usr/bin/perl -pe 's/[\x00-\x08\x0b-\x1f\x7f]//g; 1 while s/\xc2[\x80-\x9f]//g;
    s/($ENV{HIDDEN})/my $c = $1; utf8::decode($c); sprintf("<U+%04X>", ord $c)/ge;
    s/^/  /'
}
hidden() { /usr/bin/perl -0777 -ne 'my $n = () = /$ENV{HIDDEN}/g; print $n' "$1"; }
binary() { /usr/bin/perl -0777 -ne 'exit(/\0/ ? 0 : 1)' "$1"; }
is_json() { case "$(lower "$1")" in *.json) return 0 ;; esac; return 1; }
# Changing an agent control file (GD-AI-01) or one in an agent's config folder makes the baseline check fail until
# you accept it again.
baseline_note() {
  case "$C" in
    "$HOME"/.claude*|"$HOME"/.codex*|"$HOME"/.config/opencode/*|"$HOME"/.cursor/*|"/Library/Application Support/ClaudeCode/"*|\
    "$HOME"/.gitconfig|"$HOME"/.zshenv|"$HOME"/.zprofile|"$HOME"/.zshrc|"$HOME"/.zlogin|"$HOME"/.bashrc|"$HOME"/.bash_profile|"$HOME"/.profile)
      echo "This file is part of your baseline: type fortkeep baseline accept." ;;
  esac
}

T="$1"; P="$2"
H="$(canon "$HOME")"; [ -n "$H" ] || H="$HOME"
for f in "$T" "$P"; do case "$f" in *[[:cntrl:]]*) refuse "A file name with control characters in it is refused: nothing changed." ;; esac; done
case "$T" in /*) ;; *) T="$PWD/$T" ;; esac
case "$P" in /*) ;; *) P="$PWD/$P" ;; esac

# The proposed version: a plain file you can read, at most 5 MB.
[ ! -L "$P" ] || refuse "$(fortkeep_tilde "$P") is a link. Give the file itself: nothing changed."
[ -f "$P" ] || refuse "$(fortkeep_tilde "$P") is not a file. Give the file with the new version: nothing changed."
[ -r "$P" ] || refuse "You can't read $(fortkeep_tilde "$P"): nothing changed."

# The file to change, a link followed once to the file it points to.
if [ -L "$T" ]; then
  real="$(homed "$(canon "$T")")"
  [ -n "$real" ] || refuse "$(fortkeep_tilde "$T") is a link to nothing: nothing changed."
  echo "$(fortkeep_tilde "$T") is a link. The file that would change is $(fortkeep_tilde "$real")."
fi
case "${T%/}" in */.|*/..) refuse "Name a file, not a folder: nothing changed." ;; esac
[ "${T%/}" = "$T" ] || refuse "Name a file, not a folder: nothing changed."
C="$(canon "$T")"; [ -z "$C" ] || C="$(homed "$C")"
[ -n "$C" ] || refuse "The folder for $(fortkeep_tilde "$T") doesn't exist: nothing changed."
if [ -e "$C" ]; then
  [ -f "$C" ] || refuse "$(fortkeep_tilde "$C") is a folder or a special file, not a plain file: nothing changed."
else
  [ -d "${C%/*}" ] || refuse "The folder for $(fortkeep_tilde "$C") doesn't exist: nothing changed."
fi

# fortkeep's own files never change this way: its folder (with the approval records) and reports, and your baselines,
# which change only through fortkeep baseline accept. Compared by their real paths, in any letter case (APFS ignores it).
lc="$(lower "$C")"
for r in "$here/.." "$FORTKEEP_REPORTS" "$HOME/.config/fortkeep/baseline"; do
  r="$(canon "$r")"; [ -n "$r" ] || continue; r="$(homed "$r")"
  case "$lc" in "$(lower "$r")"|"$(lower "$r")"/*)
    refuse "$(fortkeep_tilde "$C") is one of fortkeep's own files or your baselines. It never changes this way (your baselines change with fortkeep baseline accept): nothing changed." ;;
  esac
done
D="${C%/*}"; name="${C##*/}"; shown="$(fortkeep_tilde "$C")"

# Private copies: what you see is exactly what is applied, even if a file is swapped in the meantime.
tmpd=""; tt=""
trap 'rm -rf "$tmpd"; [ -z "$tt" ] || rm -f "$tt"' EXIT
trap 'exit 130' INT; trap 'exit 143' TERM HUP
tmpd="$(mktemp -d "${TMPDIR:-/tmp}/fortkeep-change.XXXXXX")" || refuse "Could not make a private temporary folder: nothing changed." 1
N="$tmpd/proposed"; O="$tmpd/current"
head -c $((MAX + 1)) < "$P" > "$N" || refuse "Could not read $(fortkeep_tilde "$P"): nothing changed." 1
[ "$(stat -f %z "$N")" -le "$MAX" ] || refuse "$(fortkeep_tilde "$P") is larger than 5 MB: nothing changed."
if [ -e "$C" ]; then
  cp "$C" "$O" 2>/dev/null || refuse "You can't read $shown, so the difference can't be shown: nothing changed." 1
  read -r owner group mode <<<"$(stat -f '%Su %Sg %Lp' "$C")"
else
  O=/dev/null
  read -r owner group <<<"$(stat -f '%Su %Sg' "$D")"
  case "$D/" in "$HOME"/.config/*|"$HOME"/.claude*/*|"$HOME"/.codex*/*|"$HOME"/.ssh/*) mode=600 ;; *) mode=644 ;; esac
fi

# A settings file that doesn't parse can switch an agent's hooks off.
if is_json "${T##*/}" || is_json "$name"; then
  jq -e -s 'length == 1' "$N" >/dev/null 2>&1 || refuse "$(fortkeep_tilde "$P") is not valid JSON: nothing changed." 1
fi
if cmp -s "$O" "$N" && [ -e "$C" ]; then echo "$shown already holds exactly this: nothing to change."; exit 0; fi
# A version with a NUL byte in it can't be shown as text, and you would be saying yes to something you never saw.
if binary "$O" || binary "$N"; then refuse "One of the two versions is not text, so the difference can't be shown: nothing changed."; fi

if [ -e "$C" ]; then echo "File: $shown, owned by $owner, mode $mode"
else echo "File: $shown, new: it will be made, owned by you, mode $mode"; fi
d="$(/usr/bin/diff -u --label "$shown (now)" --label "$shown (proposed)" "$O" "$N")"
[ $? -le 1 ] || refuse "Could not compare the two versions: nothing changed." 1
printf '%s\n' "$d" | show
printf '%s\n' "$d" | awk 'NR > 2 && /^\+/ { a++ } NR > 2 && /^-/ { r++ } END { printf "%d line(s) added, %d removed.\n", a, r }'
n="$(hidden "$N")"
[ "$n" -eq 0 ] || echo "WARNING: the new version holds $n invisible character(s) that can hide what a line does (shown above as <U+...>). Look at those lines closely."

printf 'Type apply to make this change: '
IFS= read -r answer || answer=""
[ "$answer" = apply ] || { echo "Not applied: nothing changed."; exit 1; }
# Unchanged since it was shown, or the difference you said yes to is not the one that would be made.
if [ -e "$C" ]; then cmp -s "$O" "$C" || refuse "$shown changed while you were reading. Nothing changed: run the command again." 1
else [ ! -e "$C" ] && [ ! -L "$C" ] || refuse "$shown appeared while you were reading. Nothing changed: run the command again." 1; fi

# The old version first, in a folder only you can read, with a line saying where it came from.
B="$FORTKEEP_BACKUPS/change"; stamp="$(date -u +%Y%m%dT%H%M%SZ)"
{ mkdir -p "$B" && chmod 700 "$B"; } || refuse "Could not make the backups folder $(fortkeep_tilde "$B"): nothing changed." 1
k="$stamp"; i=1
until mkdir "$B/$k" 2>/dev/null; do
  i=$((i + 1)); k="$stamp-$i"
  [ "$i" -le 20 ] || refuse "Could not make a backup folder in $(fortkeep_tilde "$B"): nothing changed." 1
done
chmod 700 "$B/$k"
old=""
if [ -e "$C" ]; then
  old="$B/$k/$name"
  { cp "$O" "$old" && chmod 600 "$old"; } || refuse "Could not back up $shown: nothing changed." 1
fi
{ printf '%s\t%s\t%s\n' "$k" "$C" "$mode" >> "$B/manifest.tsv" && chmod 600 "$B/manifest.tsv"; } \
  || refuse "Could not write $(fortkeep_tilde "$B/manifest.tsv"): nothing changed." 1

# fortkeep never runs sudo. A file you can't write keeps its owner: you install the checked copy yourself.
why=""
if [ -e "$C" ] && [ ! -O "$C" ]; then why="it belongs to $owner"; elif [ ! -w "$D" ]; then why="you can't write in its folder"; fi
if [ -n "$why" ]; then
  # Kept in fortkeep's config folder, where the agent guards refuse writes: the copy you checked can't be swapped
  # before you install it.
  K="$HOME/.config/fortkeep/change/$k"
  { mkdir -p "$K" && cp "$N" "$K/proposed" && chmod 600 "$K/proposed"; } || refuse "Could not keep a copy of the new version: nothing changed." 1
  echo "You can't change $shown yourself: $why. Nothing changed."
  echo "To make this change, type this in the Terminal app. It asks for your password:"
  echo "  sudo install -o $owner -g $group -m $mode $(quote "$K/proposed") $(quote "$C")"
  [ -z "$old" ] || echo "The old version is kept in $(fortkeep_tilde "$old")."
  baseline_note
  exit 3
fi

# Written beside the file, then renamed over it: never half-written.
tt="$(mktemp "$D/.$name.fortkeep.XXXXXX")" || refuse "Could not write in $(fortkeep_tilde "$D"): nothing changed." 1
{ cat "$N" > "$tt" && chmod "$mode" "$tt" && mv -f "$tt" "$C"; } || refuse "Could not write $shown: nothing changed." 1
tt=""
echo "Changed $shown."
if [ -n "$old" ]; then
  echo "The old version is in $(fortkeep_tilde "$old")."
  echo "To put it back: fortkeep change $(quote "$C") $(quote "$old")"
fi
baseline_note
