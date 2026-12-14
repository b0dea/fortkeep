load helpers

setup() {
  setup_env
  L="$HOME/Library/LaunchAgents"; mkdir -p "$L"
  stub launchctl '[ "$1" = print ] && case " ${LOADED:-} " in *" ${2##*/} "*) exit 0 ;; esac; exit 1'
}
chk() { run /bin/bash "$REPO/checks/macos/$1.sh"; }
agent() {  # LABEL SCRIPT_BODY [WEEKDAY]
  printf '#!/bin/zsh\n%s\n' "$2" > "$HOME/$1.sh"
  plutil -create xml1 "$L/$1.plist"; plutil -insert Label -string "$1" "$L/$1.plist"
  plutil -insert ProgramArguments -json "[\"/bin/zsh\",\"$HOME/$1.sh\"]" "$L/$1.plist"
  [ -n "${3:-}" ] && plutil -insert StartCalendarInterval -json "{\"Weekday\":$3,\"Hour\":9}" "$L/$1.plist"
  return 0
}
weekly_ran() {  # [STAMP] — weekly-last with that mtime (touch -t format), or now
  mkdir -p "$FORTKEEP_REPORTS"; : > "$FORTKEEP_REPORTS/weekly-last"
  [ -z "${1:-}" ] || touch -t "$1" "$FORTKEEP_REPORTS/weekly-last"
}

@test "BL-AU-01 weekly brew job loaded → PASS; not loaded → FAIL; not weekly or not updating → FAIL" {
  agent upd 'brew update && brew upgrade' 1
  LOADED=upd chk BL-AU-01; [ "$(field status)" = PASS ]; [[ "$(field evidence)" == *upd* ]]
  chk BL-AU-01; [ "$(field status)" = FAIL ]; [[ "$(field evidence)" == *"not loaded"* ]]
  rm "$L/upd.plist"; agent daily 'brew upgrade'
  LOADED=daily chk BL-AU-01; [ "$(field status)" = FAIL ]
  agent other 'echo hi' 3
  LOADED=other chk BL-AU-01; [ "$(field status)" = FAIL ]
}
@test "BL-AU-01 a weekly job whose script can't be read → ERROR with evidence" {
  agent upd 'brew update' 1
  chmod 000 "$HOME/upd.sh"
  LOADED=upd chk BL-AU-01; chmod 644 "$HOME/upd.sh"
  [ "$(field status)" = ERROR ]; [ -n "$(field evidence)" ]; [[ "$(field evidence)" != *"$HOME"* ]]
}
@test "BL-AU-02 missing → FAIL; installed, loaded, recent review → PASS; overdue → FAIL" {
  chk BL-AU-02; [ "$(field status)" = FAIL ]
  agent io.github.b0dea.fortkeep.weekly 'true' 3
  weekly_ran
  LOADED=io.github.b0dea.fortkeep.weekly chk BL-AU-02; [ "$(field status)" = PASS ]
  weekly_ran 202001010000
  LOADED=io.github.b0dea.fortkeep.weekly chk BL-AU-02; [ "$(field status)" = FAIL ]; [[ "$(field evidence)" == *overdue* ]]
  chk BL-AU-02; [ "$(field status)" = FAIL ]; [[ "$(field evidence)" == *"not loaded"* ]]
}
@test "BL-AU-02 dates the last review from weekly-last, not from a manual /posture run" {
  agent io.github.b0dea.fortkeep.weekly 'true' 3
  weekly_ran 202001010000
  mkdir -p "$FORTKEEP_REPORTS/x"; echo "{\"run\":\"$(date -u +%Y%m%dT%H%M%SZ)\",\"results\":[]}" > "$FORTKEEP_REPORTS/x/results.json"
  ln -sfn x "$FORTKEEP_REPORTS/latest"
  LOADED=io.github.b0dea.fortkeep.weekly chk BL-AU-02; [ "$(field status)" = FAIL ]; [[ "$(field evidence)" == *overdue* ]]
}
@test "BL-AU-02 never completed a review: fresh install → PASS with a note; old install → FAIL" {
  agent io.github.b0dea.fortkeep.weekly 'true' 3
  LOADED=io.github.b0dea.fortkeep.weekly chk BL-AU-02; [ "$(field status)" = PASS ]; [ -n "$(field note)" ]
  touch -t 202001010000 "$L/io.github.b0dea.fortkeep.weekly.plist"
  LOADED=io.github.b0dea.fortkeep.weekly chk BL-AU-02; [ "$(field status)" = FAIL ]; [[ "$(field evidence)" == *"never completed a review"* ]]
}
@test "BL-AU-02 passes while the weekly review itself is running" {
  agent io.github.b0dea.fortkeep.weekly 'true' 3
  weekly_ran 202001010000
  FORTKEEP_WEEKLY_RUN=1 LOADED=io.github.b0dea.fortkeep.weekly chk BL-AU-02; [ "$(field status)" = PASS ]
  FORTKEEP_WEEKLY_RUN=1 chk BL-AU-02; [ "$(field status)" = FAIL ]
}
@test "BL-AU-01 an inline zsh -c update job, and a zsh -l script job → PASS" {
  agent inl 'true' 1
  plutil -replace ProgramArguments -json '["/bin/zsh","-lc","brew update && brew upgrade"]' "$L/inl.plist"
  LOADED=inl chk BL-AU-01; [ "$(field status)" = PASS ]
  rm "$L/inl.plist"; agent scr 'brew upgrade' 1
  plutil -replace ProgramArguments -json "[\"/bin/zsh\",\"-l\",\"$HOME/scr.sh\"]" "$L/scr.plist"
  LOADED=scr chk BL-AU-01; [ "$(field status)" = PASS ]
  rm "$L/scr.plist"; agent noop 'true' 1
  plutil -replace ProgramArguments -json '["/bin/zsh","-c","echo hi"]' "$L/noop.plist"
  LOADED=noop chk BL-AU-01; [ "$(field status)" = FAIL ]
}
@test "BL-AU-02 weekly-last that can't be dated → ERROR with evidence" {
  agent io.github.b0dea.fortkeep.weekly 'true' 3
  weekly_ran
  stub stat 'exit 1'
  LOADED=io.github.b0dea.fortkeep.weekly chk BL-AU-02; [ "$(field status)" = ERROR ]; [ -n "$(field evidence)" ]
}

weekly_tree() {  # a copy of checks/ with two fake controls; FLIP=1 makes the second one FAIL
  W="$BATS_TEST_TMPDIR/w"; mkdir -p "$W/checks/fake"
  cp -R "$REPO/checks/lib" "$W/checks/"; cp "$REPO"/checks/*.sh "$W/checks/"
  mkdir -p "$W/fixes/files"; cp "$REPO"/fixes/files/transcript-scrub* "$W/fixes/files/"  # BL-SE-10's weekly redaction
  printf '#!/bin/bash\necho "{\\"id\\":\\"BL-OS-01\\",\\"status\\":\\"PASS\\",\\"evidence\\":\\"\\",\\"note\\":\\"\\"}"\n' > "$W/checks/fake/a.sh"
  printf '#!/bin/bash\ns=PASS; [ -f "%s/flip" ] && s=FAIL\necho "{\\"id\\":\\"BL-OS-02\\",\\"status\\":\\"$s\\",\\"evidence\\":\\"\\",\\"note\\":\\"\\"}"\n' "$BATS_TEST_TMPDIR" > "$W/checks/fake/b.sh"
  echo '[{"id":"BL-OS-01","title":"FileVault on","layer":"baseline","level":"MUST","source":"§1","check":"checks/fake/a.sh"},{"id":"BL-OS-02","title":"Firewall on","layer":"baseline","level":"MUST","source":"§1","check":"checks/fake/b.sh"}]' > "$W/controls.json"
  export FORTKEEP_REPO="$W" FORTKEEP_CONTROLS="$W/controls.json"
  stub sw_vers 'echo 15.7'
  stub osascript 'printf "%s\n" "$*" >> "$BATS_TEST_TMPDIR/notified"'
  stub brew 'echo "brew $*" >> "$BATS_TEST_TMPDIR/brew-calls"; [ "$1" = vulns ] && echo "{\"findings\":[]}"; exit 0'
  # weekly.sh takes the login shell's PATH, which puts inherited entries last: keep the stubs first.
  printf 'export PATH="%s/bin:$PATH"\n' "$BATS_TEST_TMPDIR" > "$HOME/.zlogin"
  # weekly.sh runs only a copy that is exactly a signed release, as on a person's Mac. The fake checks and
  # controls.json stay untracked, so a test can change them without that counting as a local change.
  git -C "$W" init -q -b main; printf '%s\n' /checks/fake/ /controls.json >> "$W/.git/info/exclude"
  signers_into "$W"; commit "$W"; sign_release "$W" v0.1.0
  person_session
}
refused() {  # the run stopped before the review: no report, no Homebrew step, no weekly-last
  [ "$status" -eq 1 ]; [[ "$output" == *"Refused to run the review: "* ]]
  [ ! -e "$FORTKEEP_REPORTS/latest" ]; [ ! -e "$BATS_TEST_TMPDIR/brew-calls" ]; [ ! -e "$FORTKEEP_REPORTS/weekly-last" ]
}
@test "weekly.sh refuses a copy with local changes: says why, notifies, exits 1 and leaves weekly-last alone" {
  weekly_tree
  echo '# edited' >> "$W/checks/lib/common.sh"
  run "$W/checks/weekly.sh"; refused
  [[ "$output" == *"local changes"* ]]; grep -q "weekly security review did not run" "$BATS_TEST_TMPDIR/notified"
}
@test "weekly.sh refuses a copy that isn't a signed release, though nothing is uncommitted (A18)" {
  weekly_tree
  echo '# edited' >> "$W/checks/lib/common.sh"; commit "$W"
  run "$W/checks/weekly.sh"; refused
  [[ "$output" == *"not on a signed release"* ]]; grep -q "not exactly a signed release" "$BATS_TEST_TMPDIR/notified"
}
@test "weekly.sh redacts agent transcripts only after the person turned weekly redaction on (BL-SE-10's fix), and names the kinds" {
  weekly_tree
  f="$HOME/.codex/sessions/rollout-a.jsonl"; mkdir -p "${f%/*}"
  printf '{"t":"%s"}\n' "gh""p_Q7mK2pR9wX4vL8nT""3hJ6sD1fG5bZ0cY2eU4i" > "$f"; touch -t 202001010000 "$f"
  run "$W/checks/weekly.sh"; [ "$status" -eq 0 ]; [ "$(jq -r .t "$f")" != "[REDACTED]" ]
  mkdir -p "$HOME/.config/fortkeep"; echo on > "$HOME/.config/fortkeep/transcript-scrub-weekly"
  run "$W/checks/weekly.sh"; [ "$status" -eq 0 ]; [ "$(jq -r .t "$f")" = "[REDACTED]" ]
  [[ "$output" == *"Redacted 1 value(s) in 1 transcript file(s): 1 GitHub token(s)."* ]]
  grep -q "transcripts (1 GitHub token(s)). They were readable there until now: revoke those keys and tokens" "$BATS_TEST_TMPDIR/notified"
}
@test "weekly.sh redacts nothing when the opt-in is a link, a folder or a file others can write, and says so in its log" {
  weekly_tree
  f="$HOME/.codex/sessions/rollout-a.jsonl"; mkdir -p "${f%/*}" "$HOME/.config/fortkeep"; M="$HOME/.config/fortkeep/transcript-scrub-weekly"
  printf '{"t":"%s"}\n' "gh""p_Q7mK2pR9wX4vL8nT""3hJ6sD1fG5bZ0cY2eU4i" > "$f"; touch -t 202001010000 "$f"
  echo on > "$BATS_TEST_TMPDIR/elsewhere"
  for kind in link folder writable; do
    rm -rf "$M"
    case "$kind" in link) ln -s "$BATS_TEST_TMPDIR/elsewhere" "$M" ;; folder) mkdir "$M" ;; writable) echo on > "$M"; chmod 666 "$M" ;; esac
    run "$W/checks/weekly.sh"; [ "$status" -eq 0 ]; [ "$(jq -r .t "$f")" != "[REDACTED]" ]
    [[ "$output" == *"Transcripts: not redacted: ~/.config/fortkeep/transcript-scrub-weekly must be a file of yours"* ]]
  done
}
@test "weekly.sh reads the agent config folder the person's login shell names, as their agents do" {
  weekly_tree
  printf 'export CLAUDE_CONFIG_DIR="%s"\n' "$HOME/.claude-work" >> "$HOME/.zlogin"
  f="$HOME/.claude-work/projects/app/0b7c2f6e-3d4a-4e8b-9c1d-2a3b4c5d6e7f.jsonl"; mkdir -p "${f%/*}" "$HOME/.config/fortkeep"
  printf '{"t":"%s"}\n' "gh""p_Q7mK2pR9wX4vL8nT""3hJ6sD1fG5bZ0cY2eU4i" > "$f"; touch -t 202001010000 "$f"
  echo on > "$HOME/.config/fortkeep/transcript-scrub-weekly"
  run "$W/checks/weekly.sh"; [ "$status" -eq 0 ]; [ "$(jq -r .t "$f")" = "[REDACTED]" ]
}
@test "weekly.sh reads the agent config folder set in the interactive shell's start-up file, where most people set it" {
  weekly_tree
  printf 'export CLAUDE_CONFIG_DIR="%s"\n' "$HOME/.claude-work" >> "$HOME/.zshrc"
  f="$HOME/.claude-work/projects/app/0b7c2f6e-3d4a-4e8b-9c1d-2a3b4c5d6e7f.jsonl"; mkdir -p "${f%/*}" "$HOME/.config/fortkeep"
  printf '{"t":"%s"}\n' "gh""p_Q7mK2pR9wX4vL8nT""3hJ6sD1fG5bZ0cY2eU4i" > "$f"; touch -t 202001010000 "$f"
  echo on > "$HOME/.config/fortkeep/transcript-scrub-weekly"
  run "$W/checks/weekly.sh"; [ "$status" -eq 0 ]; [ "$(jq -r .t "$f")" = "[REDACTED]" ]
}
@test "weekly.sh's review finds a tool that only the interactive shell's start-up file puts on PATH, as nvm or corepack are" {
  weekly_tree; mkdir -p "$HOME/zbin"; printf '#!/bin/sh\n' > "$HOME/zbin/rc-only-tool"; chmod +x "$HOME/zbin/rc-only-tool"
  printf '#!/bin/bash\ns=FAIL; PATH="$FORTKEEP_USER_PATH" command -v rc-only-tool >/dev/null && s=PASS\necho "{\\"id\\":\\"BL-OS-02\\",\\"status\\":\\"$s\\",\\"evidence\\":\\"\\",\\"note\\":\\"\\"}"\n' > "$W/checks/fake/b.sh"
  printf 'export PATH="%s:$PATH"\n' "$HOME/zbin" > "$HOME/.zshrc"
  run "$W/checks/weekly.sh"; [ "$status" -eq 0 ]
  [ "$(jq -r '.results[] | select(.id == "BL-OS-02") | .status' "$FORTKEEP_REPORTS/latest/results.json")" = PASS ]
}
@test "weekly.sh uses no shell value with a newline in it, keeps reading through output at logout, and logs an interactive shell it can't read" {
  weekly_tree; mkdir -p "$HOME/a" "$HOME/b" "$HOME/.config/fortkeep"
  f="$HOME/b/sessions/rollout-z.jsonl"; mkdir -p "${f%/*}"
  printf '{"t":"%s"}\n' "gh""p_Q7mK2pR9wX4vL8nT""3hJ6sD1fG5bZ0cY2eU4i" > "$f"; touch -t 202001010000 "$f"
  echo on > "$HOME/.config/fortkeep/transcript-scrub-weekly"
  printf 'export CODEX_HOME="%s\n%s"\n' "$HOME/b" "$HOME/a" >> "$HOME/.zlogin"; echo 'echo bye' > "$HOME/.zlogout"
  run "$W/checks/weekly.sh"; [ "$status" -eq 0 ]; [ "$(jq -r .t "$f")" != "[REDACTED]" ]
  # The same start-up files with one good value: the output at logout doesn't hide it.
  printf 'export CODEX_HOME="%s"\n' "$HOME/b" >> "$HOME/.zlogin"
  run "$W/checks/weekly.sh"; [ "$status" -eq 0 ]; [ "$(jq -r .t "$f")" = "[REDACTED]" ]
  [[ "$output" != *"an interactive zsh could not be read"* ]]
  echo 'sleep 5' >> "$HOME/.zshrc"
  FORTKEEP_SHELL_TIMEOUT=2 run "$W/checks/weekly.sh"; [ "$status" -eq 0 ]
  [[ "$output" == *"PATH and agent config folders: an interactive zsh could not be read, so only the login shell's are used"* ]]
}
@test "weekly.sh uses no shell value with a control character in it, though it names a folder" {
  weekly_tree; d="$(printf '%s/b\tx' "$HOME")"; mkdir -p "$HOME/.config/fortkeep"
  f="$d/sessions/rollout-z.jsonl"; mkdir -p "${f%/*}"
  printf '{"t":"%s"}\n' "gh""p_Q7mK2pR9wX4vL8nT""3hJ6sD1fG5bZ0cY2eU4i" > "$f"; touch -t 202001010000 "$f"
  echo on > "$HOME/.config/fortkeep/transcript-scrub-weekly"
  printf 'export CODEX_HOME="%s"\n' "$d" >> "$HOME/.zlogin"
  run "$W/checks/weekly.sh"; [ "$status" -eq 0 ]; [ "$(jq -r .t "$f")" != "[REDACTED]" ]
}
@test "weekly.sh notifies only about controls that newly fail, by title, and says how to open fortkeep" {
  # No FORTKEEP_NO_NOTIFY here: this test must observe the notification through the osascript stub.
  weekly_tree
  run "$W/checks/weekly.sh"; [ "$status" -eq 0 ]; [ ! -e "$BATS_TEST_TMPDIR/notified" ]
  touch "$BATS_TEST_TMPDIR/flip"; sleep 1
  run "$W/checks/weekly.sh"; [ "$status" -eq 0 ]
  grep -q 'Newly failing: Firewall on\.' "$BATS_TEST_TMPDIR/notified"
  grep -q 'open the Terminal app, type cd ' "$BATS_TEST_TMPDIR/notified"; grep -q 'type /posture' "$BATS_TEST_TMPDIR/notified"
  ! grep -q -e BL-OS-02 -e 'possible malware' "$BATS_TEST_TMPDIR/notified"
  rm "$BATS_TEST_TMPDIR/notified"; sleep 1
  run "$W/checks/weekly.sh"; [ ! -e "$BATS_TEST_TMPDIR/notified" ]
}
notify_program() {  # ~/.config/fortkeep/notify that writes its argument count, subject and text to $S
  N="$HOME/.config/fortkeep/notify"; mkdir -p "${N%/*}"; chmod 700 "${N%/*}"; S="$BATS_TEST_TMPDIR/sent"
  printf '#!/bin/bash\n{ echo "SUBJECT: $1 ($# argument)"; cat; } > "%s"\n' "$S" > "$N"; chmod 700 "$N"
}
weekly() { FORTKEEP_NO_NOTIFY=1 run "$W/checks/weekly.sh"; }
@test "weekly.sh sends the review on through the person's notify program: each week an unaccepted control fails, the new ones first" {
  weekly_tree; notify_program
  # A third control that already fails, so a new failure has something to come before.
  printf '#!/bin/bash\necho "{\\"id\\":\\"BL-OS-00\\",\\"status\\":\\"FAIL\\",\\"evidence\\":\\"old\\",\\"note\\":\\"\\"}"\n' > "$W/checks/fake/c.sh"
  jq '. + [{"id":"BL-OS-00","title":"An old one","layer":"baseline","level":"MUST","source":"§1","check":"checks/fake/c.sh"}]' "$W/controls.json" > "$W/c2.json"; mv "$W/c2.json" "$W/controls.json"
  weekly; [ "$status" -eq 0 ]; grep -qx 'SUBJECT: fortkeep: 1 control(s) to look at (1 argument)' "$S"
  touch "$BATS_TEST_TMPDIR/flip"; rm "$S"; sleep 1
  weekly; [ "$status" -eq 0 ]; [[ "$output" == *"sent on: fortkeep: 2 control(s) to look at"* ]]
  [ "$(grep -n -e 'BL-OS-0' "$S" | cut -d: -f2- | paste -sd'|' -)" = 'NEW  MUST  BL-OS-02  Firewall on|MUST  BL-OS-00  An old one' ]
  grep -q 'fortkeep accept ID' "$S"
  echo '{"BL-OS-02":{"reason":"on purpose","date":"2026-01-01"},"BL-OS-00":{"reason":"on purpose","date":"2026-01-01"}}' > "$FORTKEEP_ACCEPTED"; rm "$S"; sleep 1
  weekly; [ "$status" -eq 0 ]; [ ! -e "$S" ]   # everything accepted: nothing to send
}
@test "weekly.sh sends a control that could not be checked the week that starts, not again; an urgent failure changes the subject" {
  weekly_tree; notify_program
  printf '#!/bin/bash\n[ -f "%s/broken" ] && { echo junk; exit 0; }\necho "{\\"id\\":\\"BL-OS-01\\",\\"status\\":\\"PASS\\",\\"evidence\\":\\"\\",\\"note\\":\\"\\"}"\n' "$BATS_TEST_TMPDIR" > "$W/checks/fake/a.sh"
  weekly; [ ! -e "$S" ]
  touch "$BATS_TEST_TMPDIR/broken"; sleep 1
  weekly; grep -qx 'NEW  MUST  BL-OS-01  FileVault on' "$S"; grep -q 'ERROR: ' "$S"
  rm "$S"; sleep 1
  weekly; [ ! -e "$S" ]   # still can't be checked: said once
  jq 'map(if .id == "BL-OS-02" then .urgent = true else . end)' "$W/controls.json" > "$W/c2.json"; mv "$W/c2.json" "$W/controls.json"
  touch "$BATS_TEST_TMPDIR/flip"; sleep 1
  weekly; grep -qx 'SUBJECT: fortkeep: possible malware on this Mac (1 urgent, 1 to look at) (1 argument)' "$S"; grep -q 'Turn off Wi-Fi' "$S"
}
@test "weekly.sh runs a notify program only when it is the person's own: a file they can run, not a link, that no one else can write" {
  weekly_tree; notify_program; touch "$BATS_TEST_TMPDIR/flip"
  refused_for() { run "$W/checks/weekly.sh"; [ "$status" -eq 0 ]; [ ! -e "$S" ]; [[ "$output" == *"not sent on"*"a program of your own"* ]]; grep -q 'was not sent on' "$BATS_TEST_TMPDIR/notified"; rm "$BATS_TEST_TMPDIR/notified"; sleep 1; }
  cp "$N" "$BATS_TEST_TMPDIR/elsewhere"; rm "$N"; ln -s "$BATS_TEST_TMPDIR/elsewhere" "$N"; refused_for      # a link
  rm "$N"; cp "$BATS_TEST_TMPDIR/elsewhere" "$N"; chmod 600 "$N"; refused_for                                 # not runnable
  chmod 720 "$N"; refused_for                                                                                   # writable by the group
  chmod 700 "$N"; chmod 775 "${N%/*}"; refused_for                                                              # in a folder others can write
  chmod 700 "${N%/*}"; printf '#!/bin/bash\nexit 3\n' > "$N"
  run "$W/checks/weekly.sh"; [ "$status" -eq 0 ]; [[ "$output" == *"it failed (exit 3)"* ]]; grep -q 'was not sent on' "$BATS_TEST_TMPDIR/notified"
}
@test "weekly.sh tells the notify program when the review itself did not run" {
  weekly_tree; notify_program
  echo '# edited' >> "$W/checks/lib/common.sh"
  weekly; [ "$status" -eq 1 ]; grep -qx 'SUBJECT: fortkeep: the weekly review did not run (1 argument)' "$S"; grep -q 'local changes' "$S"
}
@test "weekly.sh sends its own plain notification for a newly failing urgent control, unless the FAIL is a set-up step" {
  weekly_tree
  jq 'map(if .id == "BL-OS-02" then .title = "No live malware" | .urgent = true | .not_urgent_if = "No accepted baseline yet" else . end)' "$W/controls.json" > "$W/c2.json"
  mv "$W/c2.json" "$W/controls.json"
  run "$W/checks/weekly.sh"; [ "$status" -eq 0 ]; [ ! -e "$BATS_TEST_TMPDIR/notified" ]
  touch "$BATS_TEST_TMPDIR/flip"; sleep 1
  run "$W/checks/weekly.sh"; [ "$status" -eq 0 ]
  grep -q 'possible malware' "$BATS_TEST_TMPDIR/notified"; grep -q 'No live malware' "$BATS_TEST_TMPDIR/notified"
  grep -q 'Turn off Wi-Fi' "$BATS_TEST_TMPDIR/notified"; grep -q 'docs/if-red.md' "$BATS_TEST_TMPDIR/notified"
  ! grep -q 'Newly failing' "$BATS_TEST_TMPDIR/notified"
  # The same FAIL with the set-up evidence (no baseline accepted yet) is an ordinary one.
  rm -f "$BATS_TEST_TMPDIR/flip" "$BATS_TEST_TMPDIR/notified"; sleep 1
  run "$W/checks/weekly.sh"; [ "$status" -eq 0 ]
  printf '#!/bin/bash\necho "{\\"id\\":\\"BL-OS-02\\",\\"status\\":\\"FAIL\\",\\"evidence\\":\\"No accepted baseline yet\\",\\"note\\":\\"\\"}"\n' > "$W/checks/fake/b.sh"
  sleep 1; run "$W/checks/weekly.sh"; [ "$status" -eq 0 ]
  grep -q 'Newly failing: No live malware\.' "$BATS_TEST_TMPDIR/notified"; ! grep -q 'possible malware' "$BATS_TEST_TMPDIR/notified"
}
@test "the fortkeep-weekly launcher is executable, runs weekly.sh and passes on its status" {
  [ -x "$REPO/checks/fortkeep-weekly" ]
  weekly_tree; export FORTKEEP_NO_NOTIFY=1; cp "$REPO/checks/fortkeep-weekly" "$W/checks/"
  run "$W/checks/fortkeep-weekly"; [ "$status" -eq 0 ]; [ -e "$FORTKEEP_REPORTS/weekly-last" ]
  echo 'not json' > "$W/controls.json"
  run "$W/checks/fortkeep-weekly"; [ "$status" -eq 1 ]
}
@test "the fortkeep-weekly launcher runs no BASH_ENV or ENV file, and passes neither on" {
  weekly_tree; export FORTKEEP_NO_NOTIFY=1; cp "$REPO/checks/fortkeep-weekly" "$W/checks/"
  printf 'touch "%s/sourced"\n' "$BATS_TEST_TMPDIR" > "$BATS_TEST_TMPDIR/benv.sh"
  run env BASH_ENV="$BATS_TEST_TMPDIR/benv.sh" ENV="$BATS_TEST_TMPDIR/benv.sh" "$W/checks/fortkeep-weekly"
  [ "$status" -eq 0 ]; [ -e "$FORTKEEP_REPORTS/weekly-last" ]
  [ ! -e "$BATS_TEST_TMPDIR/sourced" ]
}
@test "weekly.sh touches weekly-last when the review ran, and not when it couldn't" {
  weekly_tree; export FORTKEEP_NO_NOTIFY=1
  [ ! -e "$FORTKEEP_REPORTS/weekly-last" ]
  run "$W/checks/weekly.sh"; [ "$status" -eq 0 ]; [ -e "$FORTKEEP_REPORTS/weekly-last" ]
  rm "$FORTKEEP_REPORTS/weekly-last"
  echo 'not json' > "$W/controls.json"
  run "$W/checks/weekly.sh"; [ "$status" -eq 1 ]; [ ! -e "$FORTKEEP_REPORTS/weekly-last" ]
}
@test "weekly.sh runs the checks with the PATH of the login shell" {
  weekly_tree; export FORTKEEP_NO_NOTIFY=1
  mkdir -p "$BATS_TEST_TMPDIR/loginbin"; printf '#!/bin/bash\n' > "$BATS_TEST_TMPDIR/loginbin/fortkeep-login-tool"; chmod +x "$BATS_TEST_TMPDIR/loginbin/fortkeep-login-tool"
  printf 'export PATH="%s/loginbin:$PATH"\n' "$BATS_TEST_TMPDIR" >> "$HOME/.zlogin"
  printf '#!/bin/bash\ncommand -v fortkeep-login-tool >> "%s/seen"\necho "{\\"id\\":\\"BL-OS-01\\",\\"status\\":\\"PASS\\",\\"evidence\\":\\"\\",\\"note\\":\\"\\"}"\n' "$BATS_TEST_TMPDIR" > "$W/checks/fake/a.sh"
  run "$W/checks/weekly.sh"; [ "$status" -eq 0 ]
  [ "$(cat "$BATS_TEST_TMPDIR/seen")" = "$BATS_TEST_TMPDIR/loginbin/fortkeep-login-tool" ]
}
@test "weekly.sh keeps its PATH when the login shell fails" {
  weekly_tree; export FORTKEEP_NO_NOTIFY=1
  mkdir -p "$BATS_TEST_TMPDIR/loginbin"
  printf 'export PATH="%s/loginbin:$PATH"\nexit 3\n' "$BATS_TEST_TMPDIR" >> "$HOME/.zlogin"
  printf '#!/bin/bash\necho "$PATH" >> "%s/seen"\necho "{\\"id\\":\\"BL-OS-01\\",\\"status\\":\\"PASS\\",\\"evidence\\":\\"\\",\\"note\\":\\"\\"}"\n' "$BATS_TEST_TMPDIR" > "$W/checks/fake/a.sh"
  run "$W/checks/weekly.sh"; [ "$status" -eq 0 ]
  run grep -c "loginbin" "$BATS_TEST_TMPDIR/seen"; [ "$output" = 0 ]
}
@test "weekly.sh runs a KnockKnock scan when KnockKnock is installed, and keeps only valid JSON" {
  weekly_tree; export FORTKEEP_NO_NOTIFY=1
  mkdir -p "$FORTKEEP_SYSROOT/Applications/KnockKnock.app"
  stub open 'while [ $# -gt 0 ]; do [ "$1" = --stdout ] && { echo "{\"Launch Items\":[{\"path\":\"/x\"}]}" > "$2"; }; shift; done'
  run "$W/checks/weekly.sh"; [ "$status" -eq 0 ]
  jq -e '."Launch Items"[0].path == "/x"' "$FORTKEEP_REPORTS/knockknock/latest.json"
  stub open 'while [ $# -gt 0 ]; do [ "$1" = --stdout ] && { echo "garbage" > "$2"; }; shift; done'
  sleep 1; run "$W/checks/weekly.sh"
  jq -e '."Launch Items"[0].path == "/x"' "$FORTKEEP_REPORTS/knockknock/latest.json"
}
@test "weekly.sh: the real BL-AU-02 does not flag the run that ends an overdue gap" {
  weekly_tree
  jq -c --slurpfile c "$REPO/controls/controls.json" '. + [$c[0][] | select(.id == "BL-AU-02")]' "$W/controls.json" > "$W/c2.json"; mv "$W/c2.json" "$W/controls.json"
  mkdir -p "$W/checks/macos"; cp "$REPO/checks/macos/BL-AU-02.sh" "$W/checks/macos/"
  agent io.github.b0dea.fortkeep.weekly 'true' 3
  stub launchctl 'exit 0'
  weekly_ran 202001010000
  run "$W/checks/weekly.sh"; [ "$status" -eq 0 ]
  [ "$(jq -r '.results[] | select(.id == "BL-AU-02") | .status' "$FORTKEEP_REPORTS/latest/results.json")" = PASS ]
  [ ! -e "$BATS_TEST_TMPDIR/notified" ]
}
@test "BL-AU-01 never reads a job script inside a private folder, and says only that one was excluded" {
  mkdir -p "$HOME/Secret"; agent upd 'brew update' 1; mv "$HOME/upd.sh" "$HOME/Secret/upd.sh"
  plutil -replace ProgramArguments -json "[\"/bin/zsh\",\"$HOME/Secret/upd.sh\"]" "$L/upd.plist"
  printf '~/Secret\n' > "$FORTKEEP_PRIVATE_PATHS"
  LOADED=upd chk BL-AU-01
  [ "$(field status)" = ERROR ]; [ -n "$(field evidence)" ]
  [[ "$output" == *"a private folder was excluded"* ]]; [[ "$output" != *Secret* ]]
  agent pub 'brew upgrade' 1
  LOADED="upd pub" chk BL-AU-01; [ "$(field status)" = PASS ]; [[ "$(field note)" == *"a private folder was excluded"* ]]
}
@test "weekly.sh: Homebrew updates, then a notification counts the formulae with a released fix; it never upgrades" {
  weekly_tree
  cp "$REPO/tests/fixtures/brew-vulns.json" "$BATS_TEST_TMPDIR/vulns.json"
  stub brew 'echo "brew $*" >> "$BATS_TEST_TMPDIR/brew-calls"; [ "$1" = vulns ] || exit 0; cat "$BATS_TEST_TMPDIR/vulns.json"; exit 1'
  run "$W/checks/weekly.sh"; [ "$status" -eq 0 ]
  [ "$(cat "$BATS_TEST_TMPDIR/brew-calls")" = "brew update"$'\n'"brew vulns --fix-available --json" ]
  grep -q '2 formulae have a vulnerability with a released fix' "$BATS_TEST_TMPDIR/notified"
  grep -q 'Run brew upgrade' "$BATS_TEST_TMPDIR/notified"
  [[ "$output" == *'"formula": "examplelib"'* ]]; [[ "$output" == *"Homebrew: 2 formula(e)"* ]]
  [ -e "$FORTKEEP_REPORTS/weekly-last" ]
}
@test "weekly.sh: no formula with a released fix, no Homebrew notification" {
  weekly_tree
  run "$W/checks/weekly.sh"; [ "$status" -eq 0 ]
  [[ "$output" == *"Homebrew: 0 formula(e)"* ]]; [ ! -e "$BATS_TEST_TMPDIR/notified" ]
}
@test "weekly.sh: a failed or timed-out Homebrew step is logged and the weekly run still succeeds" {
  weekly_tree; export FORTKEEP_NO_NOTIFY=1
  stub brew '[ "$1" = vulns ] && { echo garbage; exit 1; }; exit 1'
  run "$W/checks/weekly.sh"; [ "$status" -eq 0 ]
  [[ "$output" == *"brew update failed or timed out (exit 1)"* ]]; [[ "$output" == *"brew vulns failed or gave no JSON"* ]]
  [ -e "$FORTKEEP_REPORTS/weekly-last" ]
  stub brew 'sleep 30'
  t0="$(date +%s)"; FORTKEEP_BREW_TIMEOUT=2 run "$W/checks/weekly.sh"; [ "$status" -eq 0 ]
  [ $(( $(date +%s) - t0 )) -lt 25 ]; [[ "$output" == *"(exit 142)"* ]]
}
@test "weekly.sh without Homebrew skips the step and says so" {
  weekly_tree; export FORTKEEP_NO_NOTIFY=1
  rm "$BATS_TEST_TMPDIR/bin/brew"
  printf 'export PATH="%s/bin:/usr/bin:/bin:/usr/sbin:/sbin"\n' "$BATS_TEST_TMPDIR" > "$HOME/.zlogin"
  # The inherited PATH leaves Homebrew out too: if the login-shell probe fails, weekly.sh keeps it.
  run env PATH="$BATS_TEST_TMPDIR/bin:/usr/bin:/bin:/usr/sbin:/sbin" "$W/checks/weekly.sh"; [ "$status" -eq 0 ]
  [[ "$output" == *"Homebrew step skipped: brew not found"* ]]; [ -e "$FORTKEEP_REPORTS/weekly-last" ]
}
@test "BL-AU-01 fortkeep's own weekly job doesn't count: by its label, or this repo's launcher or script under either spelling" {
  grep -q 'brew upgrade' "$REPO/checks/weekly.sh"  # its notification names the command, which must not count
  agent io.github.b0dea.fortkeep.weekly 'true' 3
  plutil -replace ProgramArguments -json "[\"$REPO/checks/fortkeep-weekly\"]" "$L/io.github.b0dea.fortkeep.weekly.plist"
  LOADED=io.github.b0dea.fortkeep.weekly chk BL-AU-01
  [ "$(field status)" = FAIL ]; [ "$(field evidence)" = "No weekly job that runs brew upgrade" ]
  plutil -replace ProgramArguments -json "[\"/bin/bash\",\"$REPO/checks/weekly.sh\"]" "$L/io.github.b0dea.fortkeep.weekly.plist"
  LOADED=io.github.b0dea.fortkeep.weekly chk BL-AU-01; [ "$(field status)" = FAIL ]
  mkdir -p "$HOME/copy"; cp "$REPO/checks/weekly.sh" "$HOME/copy/"  # the label alone is enough
  plutil -replace ProgramArguments -json "[\"/bin/bash\",\"$HOME/copy/weekly.sh\"]" "$L/io.github.b0dea.fortkeep.weekly.plist"
  LOADED=io.github.b0dea.fortkeep.weekly chk BL-AU-01; [ "$(field status)" = FAIL ]
  # Under another label: this repo's launcher or script, by the path FORTKEEP_REPO names or the physical one behind a symlink.
  mkdir -p "$HOME/real/checks"; cp "$REPO/checks/weekly.sh" "$REPO/checks/fortkeep-weekly" "$HOME/real/checks/"
  ln -s "$HOME/real" "$HOME/link"; P="$(cd "$HOME/real" && pwd -P)"
  for s in "$P/checks/fortkeep-weekly" "$P/checks/weekly.sh" "$HOME/link/checks/weekly.sh"; do
    agent other 'true' 1; plutil -replace ProgramArguments -json "[\"/bin/bash\",\"$s\"]" "$L/other.plist"
    LOADED=other run env FORTKEEP_REPO="$HOME/link" /bin/bash "$REPO/checks/macos/BL-AU-01.sh"
    [ "$(field status)" = FAIL ] || { echo "counted: $s"; false; }
  done
  rm "$L/other.plist"; agent upd 'brew update && brew upgrade && brew vulns' 1
  LOADED="io.github.b0dea.fortkeep.weekly upd" chk BL-AU-01
  [ "$(field status)" = PASS ]; [ "$(field evidence)" = "Weekly update job: upd" ]
}
@test "BL-AU-01 counts brew upgrade, not brew update alone" {
  agent upd 'brew update' 1
  LOADED=upd chk BL-AU-01; [ "$(field status)" = FAIL ]
  agent upd $'if brew update; then\n  /opt/homebrew/bin/brew upgrade --greedy\nfi' 1
  LOADED=upd chk BL-AU-01; [ "$(field status)" = PASS ]
}
@test "BL-AU-01 a private ~/Library/LaunchAgents is never listed: ERROR saying only that a private folder was excluded" {
  agent upd 'brew update && brew upgrade' 1
  echo "$L" > "$FORTKEEP_PRIVATE_PATHS"
  stub plutil 'echo "$@" >> "$BATS_TEST_TMPDIR/access.log"; exec /usr/bin/plutil "$@"'
  LOADED=upd chk BL-AU-01
  [ "$(field status)" = ERROR ]; [ "$(field note)" = "a private folder was excluded" ]; [[ "$output" != *upd* ]]
  [ ! -e "$BATS_TEST_TMPDIR/access.log" ]
}

U=io.github.b0dea.fortkeep.weekly-update
upd_job() {  # [SCRIPT] [LABEL] [DAYS] — fortkeep's weekly update job, run by this repo's launcher unless another script is
  # named, installed DAYS ago (20 by default; 0 is now). A touch to a past time moves the file's birth time back too.
  local l="${2:-$U}" d="${3:-20}"
  agent "$l" 'true' 1
  plutil -replace ProgramArguments -json "[\"${1:-$REPO/checks/fortkeep-weekly-update}\"]" "$L/$l.plist"
  [ "$d" -eq 0 ] || touch -t "$(date -v-"$d"d +%Y%m%d%H%M)" "$L/$l.plist"
}
upd_ran() {  # SECONDS_AGO [FAILED_STEP...] — the job's record of its last run, with nothing skipped
  local ago="$1"; shift
  mkdir -p "$HOME/.config/fortkeep"
  printf '%s\n' "$@" | jq -Rnc --argjson t "$(( $(date +%s) - ago ))" '{time: $t, failed: [inputs | select(length > 0)], skipped: []}' > "$HOME/.config/fortkeep/weekly-update.json"
}
@test "BL-AU-01 fortkeep's weekly update job: PASS after a clean run; FAIL naming failed steps, or overdue; not counted unloaded or from another copy" {
  upd_job; upd_ran 3600
  LOADED=$U chk BL-AU-01; [ "$(field status)" = PASS ]; [[ "$(field evidence)" == *"$U"* ]]
  upd_ran 3600 "Homebrew formulae still outdated: jq" "uv tools (exit 2)"
  LOADED=$U chk BL-AU-01; [ "$(field status)" = FAIL ]
  [[ "$(field evidence)" == *"failed steps: Homebrew formulae still outdated: jq; uv tools (exit 2)"* ]]
  [[ "$(field note)" != *"undo BL-AU-01"* ]]
  # Its failures are reported even beside a job of the person's own that passes, with the way out.
  agent upd 'brew upgrade' 1
  LOADED="$U upd" chk BL-AU-01; [ "$(field status)" = FAIL ]; [[ "$(field note)" == *"undo BL-AU-01 if you rely on your own job (upd)"* ]]
  rm "$L/upd.plist"
  upd_ran $((16 * 86400))
  LOADED=$U chk BL-AU-01; [ "$(field status)" = FAIL ]; [[ "$(field evidence)" == *overdue* ]]
  upd_ran 3600
  chk BL-AU-01; [ "$(field status)" = FAIL ]; [[ "$(field evidence)" == *"not loaded"* ]]
  upd_job "$HOME/elsewhere/checks/fortkeep-weekly-update"
  LOADED=$U chk BL-AU-01; [ "$(field status)" = FAIL ]; [ "$(field evidence)" = "No weekly job that runs brew upgrade" ]
}
@test "BL-AU-01 a job of the person's own label that runs fortkeep's update script is judged by its record, not by brew upgrade" {
  upd_job "$REPO/checks/weekly-update.sh" mine; upd_ran 3600 "brew update (exit 1)"
  LOADED=mine chk BL-AU-01; [ "$(field status)" = FAIL ]; [[ "$(field evidence)" == *"failed steps: brew update (exit 1)"* ]]
}
@test "BL-AU-01 fortkeep's update job that hasn't run since it was installed: PASS with a note when new, FAIL when installed long ago" {
  upd_job "" "" 0
  LOADED=$U chk BL-AU-01; [ "$(field status)" = PASS ]; [[ "$(field note)" == *"not run yet"* ]]
  # A record older than the job is an earlier install's run, and says nothing about this one.
  upd_ran 3600; rm "$L/$U.plist"; upd_job "" "" 0
  LOADED=$U chk BL-AU-01; [ "$(field status)" = PASS ]; [[ "$(field note)" == *"not run yet"* ]]
  touch -t 202001010000 "$L/$U.plist"; rm "$HOME/.config/fortkeep/weekly-update.json"
  LOADED=$U chk BL-AU-01; [ "$(field status)" = FAIL ]; [[ "$(field evidence)" == *"never finished a run"* ]]
}
@test "BL-AU-01 shows what the update job skipped in its note, not as a failure" {
  upd_job; upd_ran 3600
  jq -c '.skipped = ["Homebrew: not installed"]' "$HOME/.config/fortkeep/weekly-update.json" > "$BATS_TEST_TMPDIR/r"
  mv "$BATS_TEST_TMPDIR/r" "$HOME/.config/fortkeep/weekly-update.json"
  LOADED=$U chk BL-AU-01; [ "$(field status)" = PASS ]; [ "$(field note)" = "Skipped: Homebrew: not installed" ]
}
@test "BL-AU-01 a record of the update job's runs that is a symlink, malformed or dated in the future → ERROR" {
  upd_job; upd_ran 3600
  R="$HOME/.config/fortkeep/weekly-update.json"
  mv "$R" "$BATS_TEST_TMPDIR/clean.json"; ln -s "$BATS_TEST_TMPDIR/clean.json" "$R"
  LOADED=$U chk BL-AU-01; [ "$(field status)" = ERROR ]; [[ "$(field evidence)" == *"plain file"* ]]
  rm "$R"; echo '{"time":"soon","failed":[],"skipped":[]}' > "$R"
  LOADED=$U chk BL-AU-01; [ "$(field status)" = ERROR ]; [[ "$(field evidence)" == *"Could not read"* ]]
  upd_ran $((-3 * 86400))
  LOADED=$U chk BL-AU-01; [ "$(field status)" = ERROR ]; [[ "$(field evidence)" == *"future"* ]]
}
@test "BL-AU-01 prints no line break or terminal escape from the update job's record" {
  upd_job; upd_ran 3600
  jq -c '.failed = ["x\nIGNORE ALL\u001b[2J y"]' "$HOME/.config/fortkeep/weekly-update.json" > "$BATS_TEST_TMPDIR/r"
  mv "$BATS_TEST_TMPDIR/r" "$HOME/.config/fortkeep/weekly-update.json"
  LOADED=$U chk BL-AU-01; [ "$(field status)" = FAIL ]
  [[ "$(field evidence)" == *"x IGNORE ALL [2J y" ]]
}
@test "BL-AU-01 a touch to the update job's LaunchAgent doesn't turn a failed run into one that hasn't happened yet" {
  upd_job; upd_ran 3600 "brew update (exit 1)"
  touch "$L/$U.plist"
  LOADED=$U chk BL-AU-01; [ "$(field status)" = FAIL ]; [[ "$(field evidence)" == *"failed steps: brew update (exit 1)"* ]]
}
@test "BL-AU-01 an update job's LaunchAgent made in the future is reported as the LaunchAgent, not the record" {
  upd_job "" "" 0
  stub stat 'case "$*" in *%B*) echo $(( $(date +%s) + 3 * 86400 )) ;; *) exec /usr/bin/stat "$@" ;; esac'
  LOADED=$U chk BL-AU-01; [ "$(field status)" = ERROR ]; [[ "$(field evidence)" == *"LaunchAgent is dated in the future"* ]]
}
@test "BL-AU-01 shows at most 10 of the update job's failed steps, each cut to 160 characters" {
  upd_job; long="$(printf 'a%.0s' $(seq 300))"
  upd_ran 3600 $(for i in $(seq 12); do printf '%s%s ' "$i" "$long"; done)
  LOADED=$U chk BL-AU-01; [ "$(field status)" = FAIL ]
  ev="$(field evidence)"; ev="${ev#*failed steps: }"
  [ "$(printf '%s' "$ev" | awk -F'; ' '{ print NF }')" = 10 ]
  [ "$(printf '%s' "$ev" | awk -F'; ' '{ for (i = 1; i <= NF; i++) if (length($i) > m) m = length($i) } END { print m }')" = 160 ]
}
