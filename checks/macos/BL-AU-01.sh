#!/bin/bash
. "$(dirname "$0")/../lib/common.sh"
. "$(dirname "$0")/../lib/launchd.sh"
. "$(dirname "$0")/../lib/baselines.sh"
ID=BL-AU-01
# fortkeep's own weekly job (BL-AU-02's) only reports and never upgrades, though its notification names
# `brew upgrade`: it is skipped by its label and by this repo's launcher and script, under either spelling of the path.
# fortkeep's weekly update job (this control's fix) is any weekly job that runs this repo's update launcher or script,
# whatever its label. It counts only while its runs keep finishing: checks/weekly-update.sh records each one in STORE.
UPDATE=io.github.b0dea.fortkeep.weekly-update
STORE="$HOME/.config/fortkeep/weekly-update.json"
LOGS="See ~/Library/Logs/fortkeep-weekly-update.log"
rp="$(cd "$FORTKEEP_REPO" 2>/dev/null && pwd -P)"
own() {  # PATH — true for this repo's weekly launcher or script
  case "$1" in "$FORTKEEP_REPO"/checks/fortkeep-weekly|"$FORTKEEP_REPO"/checks/weekly.sh|"$rp"/checks/fortkeep-weekly|"$rp"/checks/weekly.sh) return 0 ;; esac
  return 1
}
updater() {  # PATH — true for this repo's weekly update launcher or script
  case "$1" in "$FORTKEEP_REPO"/checks/fortkeep-weekly-update|"$FORTKEEP_REPO"/checks/weekly-update.sh|"$rp"/checks/fortkeep-weekly-update|"$rp"/checks/weekly-update.sh) return 0 ;; esac
  return 1
}
# The record is the job's to write, but a forged one must not put line breaks or terminal escapes into the evidence:
# control, format and line-separator characters become spaces, and each entry is cut short.
CLEAN='.[0:10] | map(gsub("[\\p{Cc}\\p{Cf}\\p{Zl}\\p{Zp}]"; " ") | .[0:160]) | join("; ")'
agents="$(fortkeep_user_agents)" || { fortkeep_result "$ID" ERROR "Could not check the weekly jobs" "a private folder was excluded"; exit 0; }
found=""; unloaded=""; unread=""; priv=""; ours=""; onote=""; r=""
while IFS="$(printf '\t')" read -r l p; do
  [ -n "$l" ] || continue
  [ "$l" != io.github.b0dea.fortkeep.weekly ] || continue
  fortkeep_agent_weekly "$p" || continue
  s="$(fortkeep_agent_script "$p")"
  case "$s" in '~'/*) s="$HOME/${s#\~/}" ;; esac
  if updater "$s"; then
    if fortkeep_agent_loaded "$l"; then ours="$p"; else unloaded="$unloaded, $l"; fi
    continue
  fi
  [ "$l" != "$UPDATE" ] || continue  # fortkeep's label on another copy's job doesn't count
  c="$(fortkeep_agent_command "$p")"
  if [ -n "$c" ]; then
    printf '%s\n' "$c" | grep -Eqs 'brew[[:space:]]+upgrade' || continue
  else
    own "$s" && continue
    if [ -n "$s" ] && fortkeep_is_private "$s"; then priv=" (a private folder was excluded)"; continue; fi
    [ -f "$s" ] || continue
    if [ ! -r "$s" ]; then unread="$unread, $l"; continue; fi
    grep -Eqs 'brew[[:space:]]+upgrade' "$s" || continue
  fi
  if fortkeep_agent_loaded "$l"; then found="$found, $l"; else unloaded="$unloaded, $l"; fi
done <<EOF
$agents
EOF
# fortkeep's update job, when loaded, decides the result: a person who installed it is told when its runs stop or fail.
if [ -n "$ours" ]; then
  alt=""; [ -z "$found" ] || alt=". Or undo BL-AU-01 if you rely on your own job (${found#, })"
  if ! fortkeep_plain_store "${STORE%/*}" "${STORE##*/}"; then
    fortkeep_result "$ID" ERROR "The record of the weekly update job's last run isn't a plain file in a plain folder" "$(fortkeep_tilde "$STORE") or its folder is a symlink or not a file: look at it, then delete it; the job writes it again on its next run"; exit 0
  fi
  # Dated by when the file was made, which a touch to now or later leaves alone (the fix makes it anew each time).
  inst="$(stat -f %B "$ours" 2>/dev/null)"
  case "$inst" in ''|*[!0-9]*) fortkeep_result "$ID" ERROR "Could not tell when the weekly update job was installed" "Could not read the date of its LaunchAgent"; exit 0 ;; esac
  t="$inst"
  if [ -e "$STORE" ]; then
    r="$(jq -ce 'select((.time | type == "number" and . == floor)
      and all(.failed, .skipped; type == "array" and all(type == "string")))' "$STORE" 2>/dev/null)" \
      || { fortkeep_result "$ID" ERROR "Could not read the record of the weekly update job's last run" "$(fortkeep_tilde "$STORE") is not such a record; the job writes it again on its next run"; exit 0; }
    # A run from before this job was installed was an earlier install's: this one hasn't run yet.
    if [ "$(jq -r .time <<<"$r")" -ge "$inst" ]; then t="$(jq -r .time <<<"$r")"; else r=""; fi
  fi
  age=$(( $(date +%s) - t ))
  # A day of clock skew is allowed; a run dated later than that would never go stale.
  if [ "$age" -lt -86400 ]; then
    if [ -n "$r" ]; then fortkeep_result "$ID" ERROR "The weekly update job's last run is dated in the future" "$(fortkeep_tilde "$STORE") is not a record this Mac's clock could have made; the job writes it again on its next run"
    else fortkeep_result "$ID" ERROR "The weekly update job's LaunchAgent is dated in the future" "$(fortkeep_tilde "$ours") was not made by this Mac's clock as it is now: run the fix again to install it anew"; fi
    exit 0
  fi
  days=$(( age > 0 ? age / 86400 : 0 ))
  # Weekly, so more than 15 days means at least two missed runs: a Mac that was off on one Monday still passes.
  if [ -z "$r" ]; then
    if [ "$days" -gt 15 ]; then fortkeep_result "$ID" FAIL "fortkeep's weekly update job was installed $days days ago and has never finished a run" "$LOGS$alt"; exit 0; fi
    found="$found, $UPDATE"; onote="It has not run yet: it runs on Mondays at 09:00"
  elif [ "$days" -gt 15 ]; then fortkeep_result "$ID" FAIL "fortkeep's weekly update job is overdue: its last run was $days days ago" "$LOGS$alt"; exit 0
  elif [ "$(jq '.failed | length' <<<"$r")" -gt 0 ]; then
    fortkeep_result "$ID" FAIL "The last weekly update, $days day(s) ago, had failed steps: $(jq -r ".failed | $CLEAN" <<<"$r")" "$LOGS$alt"; exit 0
  else
    found="$found, $UPDATE (last run $days day(s) ago)"
    [ "$(jq '.skipped | length' <<<"$r")" -eq 0 ] || onote="Skipped: $(jq -r ".skipped | $CLEAN" <<<"$r")"
  fi
fi
note="$onote$priv"
if [ -n "$found" ]; then fortkeep_result "$ID" PASS "Weekly update job: ${found#, }" "${note# }"
elif [ -n "$unread" ]; then fortkeep_result "$ID" ERROR "Could not read the script of the weekly job: ${unread#, }" "Check the script's permissions$priv"
elif [ -n "$priv" ]; then fortkeep_result "$ID" ERROR "Could not check every weekly job's script" "${priv# }"
elif [ -n "$unloaded" ]; then fortkeep_result "$ID" FAIL "A weekly update job exists but is not loaded: ${unloaded#, }" "Log out and back in, or load it with launchctl bootstrap gui/$(id -u) <its plist>"
else fortkeep_result "$ID" FAIL "No weekly job that runs brew upgrade" "The agent can install fortkeep's weekly update job; fortkeep's weekly security check only reports, it never upgrades"; fi
