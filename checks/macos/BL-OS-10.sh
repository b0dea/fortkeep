#!/bin/bash
. "$(dirname "$0")/../lib/common.sh"
ID=BL-OS-10
# Under launchd the responsible app is not a terminal, so the answer says nothing about the terminal.
if [ -n "${FORTKEEP_WEEKLY_RUN:-}" ]; then
  fortkeep_result "$ID" NA "The weekly run isn't started from your terminal, so it can't tell" "Run /posture or checks/run.sh from your terminal to check it"
  exit 0
fi
# This check runs inside the app that started it, so macOS answers for that app. User data that only Full Disk Access
# can open is probed (not the TCC database: reading that is stealer behaviour EDRs alert on). Any readable probe
# means FDA; PASS needs every probe that exists to be denied.
denied=0; odd=0
for f in "$HOME/Library/Safari/Bookmarks.plist" "$HOME/Library/Mail" "$HOME/Library/Messages"; do
  fortkeep_is_private "$f" && continue
  case "$f" in
    */Bookmarks.plist) err="$(head -c1 "$f" 2>&1 >/dev/null)"; rc=$? ;;
    *) err="$(ls "$f" 2>&1 >/dev/null)"; rc=$? ;;
  esac
  if [ "$rc" -gt 128 ]; then
    fortkeep_result "$ID" ERROR "Something stopped the read test (signal $(fortkeep_signal_name "$rc" || echo "$rc")), most likely a security tool running on this Mac" "Ask whoever manages it to allow this one check (docs/security-tools.md)"
    exit 0
  fi
  if [ "$rc" -eq 0 ]; then
    # The responsible app is the outermost app bundle among the parents.
    app=""; pid=$$; n=0
    while [ "$n" -lt 40 ]; do
      pid="$(ps -o ppid= -p "$pid" 2>/dev/null)"; pid="${pid//[[:space:]]/}"
      case "$pid" in ''|*[!0-9]*) break ;; esac
      [ "$pid" -gt 1 ] || break
      comm="$(ps -o comm= -p "$pid" 2>/dev/null)"
      case "$comm" in *.app/Contents/*) a="${comm%%.app/Contents/*}"; app="${a##*/}" ;; esac
      n=$((n + 1))
    done
    fortkeep_result "$ID" FAIL "${app:-The app running this check} has Full Disk Access" "Agents and install scripts it starts inherit it. Turn it off in System Settings → Privacy & Security → Full Disk Access"
    exit 0
  fi
  case "$err" in *"Operation not permitted"*) denied=$((denied + 1)) ;; *"No such file"*) ;; *) odd=1 ;; esac
done
if [ "$odd" -eq 1 ]; then fortkeep_result "$ID" ERROR "Could not test Full Disk Access: a protected file gave an unexpected error"
elif [ "$denied" -gt 0 ]; then fortkeep_result "$ID" PASS "The app running this check has no Full Disk Access"
else fortkeep_result "$ID" ERROR "Could not test Full Disk Access: none of the protected files could be read or found"; fi
