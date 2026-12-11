#!/bin/bash -p
# Brings the files an applied fix copied out of this folder up to this release: the git scanner (BL-RC-02) and the
# PATH snippet (BL-SC-02). checks/update.sh runs it from the release it moved to. Only a copy still exactly as the fix
# left it is replaced, and the fix's record of it follows, so undo still works. One edited since stays as it is (the BL-RC-02
# check then says the scanner is out of date). It asks for no approval: it runs only from a signed release, when the
# person updates, and writes only that release's copy to those two places.
. "$(dirname "$0")/lib/fix.sh"
rc=0
refresh() {  # ID FILE DEST — FILE in fixes/files, DEST where the ID fix copied it
  local id="$1" src="$FORTKEEP_REPO/fixes/files/$2" dest="$3" d dir="" tmp
  { [ -f "$dest" ] && [ ! -L "$dest" ]; } || return 0
  cmp -s "$src" "$dest" && return 0
  # The apply that wrote it, among those not undone: an apply that found it current didn't seal it.
  for d in "$FORTKEEP_BACKUPS/$id"/*/; do
    [ -f "$d/manifest.tsv" ] && awk -F'\t' -v f="$dest" '$1 == f { found = 1 } END { exit !found }' "$d/sealed.tsv" 2>/dev/null && dir="${d%/}"
  done
  [ -n "$dir" ] || return 0  # not put there by a fix that is still applied
  if [ "$(awk -F'\t' -v f="$dest" '$1 == f { print $2 }' "$dir/sealed.tsv")" != "$(fx_state "$dest")" ]; then
    echo "Left $(fortkeep_tilde "$dest") as it is: it changed after the $id fix installed it."
    return 0
  fi
  # The record first, the file second: a failure before the file moves leaves both as they were.
  tmp="$dest.fortkeep.$$"; seal="$dir/sealed.tsv.$$"
  trap 'rm -f "$tmp" "$seal"' EXIT
  if cp "$src" "$tmp" && chmod "$(stat -f %Lp "$dest")" "$tmp" \
     && (umask 077; awk -F'\t' -v OFS='\t' -v f="$dest" -v h="$(fx_state "$tmp")" '$1 == f { $2 = h } { print }' "$dir/sealed.tsv" > "$seal") \
     && mv -f "$tmp" "$dest" && mv -f "$seal" "$dir/sealed.tsv"; then
    mkdir -p "$FORTKEEP_REPORTS" && fx_log "$id" refresh "$(fortkeep_tilde "$dest") replaced with this release's copy"
    echo "Updated $(fortkeep_tilde "$dest") to this release's copy."
  else
    rc=1
    echo "Could not update $(fortkeep_tilde "$dest") to this release's copy." >&2
  fi
  rm -f "$tmp" "$seal"; trap - EXIT
}
refresh BL-RC-02 git-scan-new-files "$HOME/.local/bin/git-scan-new-files"
refresh BL-SC-02 path-front.sh "$HOME/.config/fortkeep/path-front.sh"
exit "$rc"
