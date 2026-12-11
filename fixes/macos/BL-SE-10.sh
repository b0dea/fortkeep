#!/bin/bash -p
# Redacts values that look like secrets in coding agents' transcripts (fixes/files/transcript-scrub.sh apply), and turns
# on weekly redaction: a marker beside the baselines that checks/weekly.sh looks for. Usage: apply | undo
# Nothing it redacts is backed up, since a backup would keep the secrets, so redaction can't be undone. The marker is
# the fix's only state that undo takes back: apply backs it up (as absent) and seals it, so fx_applied sees the fix
# while it is applied. The marker is wholly the fix's own and holds nothing of the person's, so undo removes it
# whatever became of it since. The redaction works without fortkeep, and the marker goes with fortkeep's state
# folder, so fortkeep uninstall leaves the fix in place (fixes/lib/applied.sh):
# fortkeep: stays after uninstall
. "$(dirname "$0")/../lib/fix.sh"
ID=BL-SE-10
fx_require_approval "$ID" "${1:-}"
MARKER="$HOME/.config/fortkeep/transcript-scrub-weekly"
BK="$FORTKEEP_BACKUPS/$ID/$FX_STAMP"
# An agent's shell tool stops a command after a few minutes: what this run can't reach, the weekly run redacts.
BUDGET=90
NO_UNDO="Nothing was backed up, since a backup would keep the secrets: the redaction can't be undone, and undo only turns weekly redaction off."
REVOKE="A secret that reached a transcript was readable there by anything running as you: revoke it and make a new one."
stop() {  # MESSAGE — finish as MANUAL
  echo "MANUAL: $1"; exit 3
}
case "$1" in
  apply)
    applied=""; fx_latest_backup "$ID" >/dev/null && applied=1
    on=""; [ -n "$applied" ] && [ -f "$MARKER" ] && on=1
    if [ -z "$applied" ]; then
      (umask 077; mkdir -p "${MARKER%/*}") || stop "could not create $(fortkeep_tilde "${MARKER%/*}"); nothing was changed"
      fx_backup "$ID" "$MARKER" || { rm -rf "$BK"; stop "could not record weekly redaction; nothing was changed"; }
    fi
    if [ -z "$on" ]; then  # first time, or the marker went missing since
      (umask 077; printf 'on\n' > "$MARKER") || { [ -n "$applied" ] || rm -rf "$BK"; stop "could not write $(fortkeep_tilde "$MARKER"); nothing was changed"; }
    fi
    [ -n "$applied" ] || fx_seal "$ID"
    out="$(fortkeep_timeout $((BUDGET + 60)) "$FORTKEEP_REPO/fixes/files/transcript-scrub.sh" apply "$BUDGET")" || {
      fx_log "$ID" apply "weekly transcript redaction on; this run's redaction failed"
      stop "weekly redaction is on, but this run's redaction failed part way: some transcripts may already be redacted. Run the check again to see what is left. $NO_UNDO"
    }
    # The stored count is out of date now: the next review counts again.
    rm -f "$HOME/.config/fortkeep/transcript-scan.json"
    said="$(printf '%s\n' "$out" | tail -n 1)"
    fx_log "$ID" apply "agent transcripts redacted, weekly redaction on"
    echo "done: $said"
    if [ -n "$on" ]; then echo "Weekly redaction was already on."
    else echo "Weekly redaction is on: the weekly security check (BL-AU-02) redacts new ones before each review."; fi
    echo "$NO_UNDO"
    echo "$REVOKE" ;;
  undo)
    dir="$(fx_latest_backup "$ID")" || { echo "nothing to undo for $ID" >&2; exit 5; }
    rm -f "$MARKER" || { echo "undo incomplete: could not remove $(fortkeep_tilde "$MARKER")" >&2; exit 6; }
    mv "$dir/manifest.tsv" "$dir/manifest.restored.tsv"
    fx_log "$ID" undo "weekly transcript redaction off; redacted values stay redacted"
    echo "restored: weekly redaction is off. Values already redacted stay redacted: no copy of them was kept." ;;
esac
