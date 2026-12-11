load helpers

setup() {
  setup_env; fix_tree
  # A job labelled "mine" is always loaded; fortkeep's once bootstrapped.
  stub launchctl 'echo "$*" >> "$BATS_TEST_TMPDIR/launchctl.log"; case "$1" in print) case "$2" in */mine) exit 0 ;; esac; [ -f "$BATS_TEST_TMPDIR/loaded" ] ;; bootstrap) touch "$BATS_TEST_TMPDIR/loaded" ;; bootout) rm -f "$BATS_TEST_TMPDIR/loaded" ;; esac'
}
fix() { run /bin/bash "$T/fixes/macos/BL-AU-01.sh" "$1"; }
approve() { date +%s > "$FORTKEEP_REPORTS/.approvals/BL-AU-01.$1"; }
P() { printf '%s\n' "$HOME/Library/LaunchAgents/io.github.b0dea.fortkeep.weekly-update.plist"; }
au01() { FORTKEEP_REPO="$T" /bin/bash "$T/checks/macos/BL-AU-01.sh" | jq -r .status; }

@test "refuses without approval and touches nothing" {
  fix apply; [ "$status" -eq 4 ]; [ ! -e "$BATS_TEST_TMPDIR/launchctl.log" ]; [ ! -e "$(P)" ]
}
@test "apply writes and loads the Monday update job, BL-AU-01 passes; again: nothing to change; undo unloads and removes it" {
  [ "$(au01)" = FAIL ]
  approve apply; fix apply; [ "$status" -eq 0 ]
  [ "$(plutil -extract ProgramArguments.0 raw "$(P)")" = "$(cd "$T" && pwd -P)/checks/fortkeep-weekly-update" ]
  [ "$(plutil -extract StartCalendarInterval.Weekday raw "$(P)")" = 1 ]
  [ "$(plutil -extract StandardOutPath raw "$(P)")" = "$HOME/Library/Logs/fortkeep-weekly-update.log" ]
  grep -q '^bootstrap gui/' "$BATS_TEST_TMPDIR/launchctl.log"
  grep -q '| BL-AU-01 | apply |' "$FORTKEEP_REPORTS/change-log.md"
  [ "$(au01)" = PASS ]
  approve apply; fix apply; [ "$status" -eq 0 ]; [[ "$output" == *"nothing to change: the weekly update job is installed and loaded"* ]]
  echo '{"time":1,"failed":[],"skipped":[]}' > "$HOME/.config/fortkeep/weekly-update.json"
  approve undo; fix undo; [ "$status" -eq 0 ]
  [ ! -e "$(P)" ]; [ ! -e "$BATS_TEST_TMPDIR/loaded" ]
  [ ! -e "$HOME/.config/fortkeep/weekly-update.json" ]
  [ "$(au01)" = FAIL ]
}
@test "a weekly update job of the person's own that meets the control: says so and changes nothing" {
  L="$HOME/Library/LaunchAgents"; mkdir -p "$L"
  printf '#!/bin/zsh\nbrew update && brew upgrade\n' > "$HOME/mine.sh"
  plutil -create xml1 "$L/mine.plist"; plutil -insert Label -string mine "$L/mine.plist"
  plutil -insert ProgramArguments -json "[\"/bin/zsh\",\"$HOME/mine.sh\"]" "$L/mine.plist"
  plutil -insert StartCalendarInterval -json '{"Weekday":1,"Hour":9}' "$L/mine.plist"
  approve apply; fix apply; [ "$status" -eq 0 ]
  [[ "$output" == *"nothing to change: your own weekly update job"*mine* ]]
  [ ! -e "$(P)" ]; run grep -q '^bootstrap' "$BATS_TEST_TMPDIR/launchctl.log"; [ "$status" -eq 1 ]
  [ -z "$(ls "$FORTKEEP_BACKUPS/BL-AU-01" 2>/dev/null)" ]
}
