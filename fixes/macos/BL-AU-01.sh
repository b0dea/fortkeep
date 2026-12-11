#!/bin/bash -p
# Installs the weekly update job: a LaunchAgent that runs checks/weekly-update.sh (via its named launcher) every
# Monday at 09:00 and logs to ~/Library/Logs/fortkeep-weekly-update.log. Usage: apply | undo
. "$(dirname "$0")/../lib/fix.sh"
ID=BL-AU-01
fx_require_approval "$ID" "${1:-}"
LABEL=io.github.b0dea.fortkeep.weekly-update
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
DOMAIN="gui/$(id -u)"
LOG="$HOME/Library/Logs/fortkeep-weekly-update.log"
JOB="$FORTKEEP_REPO/checks/fortkeep-weekly-update"
BK="$FORTKEEP_BACKUPS/$ID/$FX_STAMP"
stop() {  # MESSAGE — finish as MANUAL
  echo "MANUAL: $1"; exit 3
}
case "$1" in
  apply)
    if [ -f "$PLIST" ] && launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1 &&
       ! plutil -extract Program raw "$PLIST" >/dev/null 2>&1 &&
       [ "$(plutil -extract ProgramArguments.0 raw "$PLIST" 2>/dev/null)" = "$JOB" ] &&
       ! plutil -extract ProgramArguments.1 raw "$PLIST" >/dev/null 2>&1; then
      echo "nothing to change: the weekly update job is installed and loaded"; exit 0
    fi
    # The person's own weekly job already meets the control: a second one would upgrade the same tools twice.
    r="$(/bin/bash -p "$FORTKEEP_REPO/checks/macos/$ID.sh")"
    if [ "$(jq -r .status <<<"$r" 2>/dev/null)" = PASS ]; then
      echo "nothing to change: your own weekly update job already meets this control ($(jq -r .evidence <<<"$r"))"; exit 0
    fi
    mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs" || stop "could not create ~/Library/LaunchAgents; nothing was changed"
    fx_backup "$ID" "$PLIST" || { rm -rf "$BK"; stop "could not back up $(fortkeep_tilde "$PLIST"); nothing was changed"; }
    rm -f "$PLIST"
    if ! { plutil -create xml1 "$PLIST" && plutil -insert Label -string "$LABEL" "$PLIST" &&
           plutil -insert ProgramArguments -json "$(jq -cn --arg s "$JOB" '[$s]')" "$PLIST" &&
           plutil -insert StartCalendarInterval -json '{"Weekday":1,"Hour":9,"Minute":0}' "$PLIST" &&
           plutil -insert StandardOutPath -string "$LOG" "$PLIST" && plutil -insert StandardErrorPath -string "$LOG" "$PLIST"; } >/dev/null 2>&1; then
      if fx_restore_file "$BK" "$PLIST"; then rm -rf "$BK"; stop "could not write the LaunchAgent; your previous setup was put back, nothing was changed"; fi
      stop "could not write the LaunchAgent, and the previous file could not be put back; backup kept in $(fortkeep_tilde "$BK")"
    fi
    fx_seal "$ID"
    launchctl bootout "$DOMAIN/$LABEL" >/dev/null 2>&1
    launchctl bootstrap "$DOMAIN" "$PLIST" >/dev/null 2>&1 || {
      fx_log "$ID" apply "weekly update job written but not loaded"
      stop "the job is written but didn't load; log out and back in, then re-check"
    }
    fx_log "$ID" apply "weekly update job installed (Mondays 09:00)"
    echo "done: the weekly update job runs every Monday at 09:00" ;;
  undo)
    # The LaunchAgent is wholly the fix's own, so undo removes it only if it is unchanged since apply. The record
    # of its runs goes too: it would otherwise date a later install. What the job upgraded stays upgraded; the log stays.
    dir="$(fx_latest_backup "$ID")" || { echo "nothing to undo for $ID" >&2; exit 5; }
    fx_check_seal "$dir"  # before bootout, so a stopped undo leaves the job running
    launchctl bootout "$DOMAIN/$LABEL" >/dev/null 2>&1
    fx_restore "$ID"
    rm -f "$HOME/.config/fortkeep/weekly-update.json"
    fx_log "$ID" undo "removed the weekly update job"
    echo "restored" ;;
esac
