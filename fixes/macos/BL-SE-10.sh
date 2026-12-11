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
# An agent's shell tool stops a command after two minutes (Claude Code's default): this run returns within about 100
# seconds, listing the files included, and says when it stopped early. The weekly run, or the fix run again, goes on.
BUDGET=60
LIMIT=95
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
    out="$(fortkeep_timeout "$LIMIT" "$FORTKEEP_REPO/fixes/files/transcript-scrub.sh" apply "$BUDGET")"; rc=$?
    # The stored count is out of date now, even after a run that stopped early: the next review counts again.
    rm -f "$HOME/.config/fortkeep/transcript-scan.json"
    if [ "$rc" -ne 0 ]; then
      fx_log "$ID" apply "weekly transcript redaction on; this run's redaction stopped early"
      why="failed (exit $rc)"; [ "$rc" -ne 142 ] || why="stopped after ${LIMIT}s"
      stop "weekly redaction is on, but this run's redaction $why: the files it finished are redacted, the rest not yet. Run the fix again, or let the weekly security check continue. $NO_UNDO $REVOKE"
    fi
    said="$(printf '%s\n' "$out" | tail -n 1)"
    fx_log "$ID" apply "agent transcripts redacted, weekly redaction on"
    echo "done: $said"
    case "$said" in *"not reached in time"*) echo "This run stopped early, as an agent's command must finish within two minutes: run the fix again, or let the weekly security check continue." ;; esac
    if [ -n "$on" ]; then echo "Weekly redaction was already on."
    else echo "Weekly redaction is on: the weekly security check (BL-AU-02) redacts new ones before each review."; fi
    echo "$NO_UNDO"
    echo "$REVOKE" ;;
  undo)
    # The marker goes first, whatever became of the backups: weekly redaction must stop when the person says so.
    dir="$(fx_latest_backup "$ID")" || dir=""
    if [ -z "$dir" ] && [ ! -e "$MARKER" ] && [ ! -L "$MARKER" ]; then echo "nothing to undo for $ID" >&2; exit 5; fi
    rm -f "$MARKER" || { echo "undo incomplete: could not remove $(fortkeep_tilde "$MARKER")" >&2; exit 6; }
    [ -z "$dir" ] || mv "$dir/manifest.tsv" "$dir/manifest.restored.tsv"
    fx_log "$ID" undo "weekly transcript redaction off; redacted values stay redacted"
    echo "restored: weekly redaction is off. Values already redacted stay redacted: no copy of them was kept." ;;
esac
