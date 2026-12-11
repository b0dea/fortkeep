load helpers

# checks/change.sh, the person's way to change a file the guards keep the agent from editing. Each test runs a copy of
# checks/ whose change.sh asks the fake ps (a Terminal above this shell), on a pseudo-terminal where the person types.
setup() {
  setup_env
  fake_ps
  stub sudo 'echo "sudo was run" >> "$BATS_TEST_TMPDIR/sudo-ran"; exit 1'
  mkdir -p "$BATS_TEST_TMPDIR/tree" "$BATS_TEST_TMPDIR/work" "$BATS_TEST_TMPDIR/tmp"
  cp -R "$REPO/checks" "$BATS_TEST_TMPDIR/tree/"
  CH="$BATS_TEST_TMPDIR/tree/checks/change.sh"
  # The real script hard-codes /bin/ps; only this test copy of it points at the fake.
  sed -i '' "s#fortkeep_require_person /bin/ps#fortkeep_require_person $BATS_TEST_TMPDIR/bin/fakeps#" "$CH"
  grep -q fakeps "$CH"
  export TMPDIR="$BATS_TEST_TMPDIR/tmp"
  B="$FORTKEEP_BACKUPS/change"
  NEW="$BATS_TEST_TMPDIR/work/new"
}
teardown() { chmod -R u+w "$BATS_TEST_TMPDIR" 2>/dev/null || :; }  # the read-only folder of the last test

# change TARGET PROPOSED [FEEDER] — runs change.sh on a pseudo-terminal. FEEDER is a script whose output is what the
# person types (default: apply). script ends the session at the end of its input, so the feeder stays until it's done.
change() {
  local done="$BATS_TEST_TMPDIR/done"
  rm -f "$done"
  printf '#!/bin/bash\n/bin/bash %q %q %q; rc=$?; : > %q; exit $rc\n' "$CH" "$1" "$2" "$done" > "$BATS_TEST_TMPDIR/cmd"
  chmod +x "$BATS_TEST_TMPDIR/cmd"
  run bash -c "{ ${3:-echo apply}; n=0; until [ -e '$done' ] || [ \$n -ge 300 ]; do sleep 0.05; n=\$((n + 1)); done; } \
    | script -q /dev/null '$BATS_TEST_TMPDIR/cmd'"
}

@test "it refuses inside an agent or without a terminal, and changes nothing" {
  printf 'old\n' > "$HOME/.zshrc"; printf 'new\n' > "$NEW"
  run /bin/bash "$REPO/checks/change.sh" "$HOME/.zshrc" "$NEW" </dev/null
  [ "$status" -eq 4 ]; [[ "$output" == *"run this yourself"* ]]
  CLAUDECODE=1 change "$HOME/.zshrc" "$NEW"; [ "$status" -eq 4 ]
  for a in claude /opt/homebrew/bin/codex opencode; do
    FAKE_COMM="$a" change "$HOME/.zshrc" "$NEW"; [ "$status" -eq 4 ]; [[ "$output" == *refused* ]]
  done
  [ "$(cat "$HOME/.zshrc")" = old ]; [ ! -e "$B" ]
}

@test "the person's apply makes the file the proposed bytes, keeps its mode and backs up the old one; any other answer changes nothing" {
  printf 'export A=1\n' > "$HOME/.zshrc"; chmod 640 "$HOME/.zshrc"
  printf 'export A=1\nexport B=2\n' > "$NEW"
  change "$HOME/.zshrc" "$NEW" 'echo yes'
  [ "$status" -eq 1 ]; [[ "$output" == *"Not applied"* ]]
  [ "$(cat "$HOME/.zshrc")" = 'export A=1' ]; [ ! -e "$B" ]
  change "$HOME/.zshrc" "$NEW"
  [ "$status" -eq 0 ]
  [[ "$output" == *"+export B=2"* ]]; [[ "$output" == *"1 line(s) added, 0 removed."* ]]
  cmp "$NEW" "$HOME/.zshrc"; [ "$(stat -f %Lp "$HOME/.zshrc")" = 640 ]
  old="$(echo "$B"/*/.zshrc)"
  [ "$(cat "$old")" = 'export A=1' ]; [ "$(stat -f %Lp "$old")" = 600 ]; [ "$(stat -f %Lp "${old%/*}")" = 700 ]
  [ "$(cut -f2,3 "$B/manifest.tsv")" = "$HOME/.zshrc"$'\t'640 ]
  [[ "$output" == *"fortkeep change '$HOME/.zshrc' '$old'"* ]]
  [[ "$output" == *"fortkeep baseline accept"* ]]
}

@test "the difference shown hides control characters, and what is applied is what was shown even if the file is swapped" {
  printf 'a\n' > "$HOME/.zshrc"
  # Escape sequences, a direction mark, a C1 control that only forms once the byte inside it is removed, and a tag character.
  printf 'a\nb\033[2K\033]0;x\007c\xe2\x80\xaed\xc2\001\x9be\xf3\xa0\x81\x81f\n' > "$NEW"; cp "$NEW" "$BATS_TEST_TMPDIR/shown"
  # The swap waits until change.sh's private copy holds what it will show, then lands before apply is typed.
  cat > "$BATS_TEST_TMPDIR/feed" <<EOF
for i in \$(seq 300); do for f in "$TMPDIR"/fortkeep-change.*/proposed; do cmp -s "\$f" "$BATS_TEST_TMPDIR/shown" && break 2; done; sleep 0.05; done
printf 'swapped in\n' > "$NEW"
echo apply
EOF
  change "$HOME/.zshrc" "$NEW" "bash '$BATS_TEST_TMPDIR/feed'"
  [ "$status" -eq 0 ]
  [[ "$output" != *$'\033'* ]]; [[ "$output" != *$'\007'* ]]; [[ "$output" != *$'\xc2\x9b'* ]]
  [[ "$output" == *"+b[2K]0;xc<U+202E>de<U+E0041>f"* ]]; [[ "$output" == *"WARNING"*"2 invisible character"* ]]
  [[ "$output" != *"swapped in"* ]]
  cmp "$BATS_TEST_TMPDIR/shown" "$HOME/.zshrc"
  [ -z "$(ls "$TMPDIR")" ]  # the private copy is gone
}

@test "a JSON file is refused a version that isn't valid JSON, any file one that isn't text, and identical files change nothing" {
  mkdir -p "$HOME/.claude"; printf '{"hooks":{}}\n' > "$HOME/.claude/settings.json"
  printf '{"hooks":{' > "$NEW"
  change "$HOME/.claude/settings.json" "$NEW"
  [ "$status" -eq 1 ]; [[ "$output" == *"not valid JSON: nothing changed"* ]]
  [ "$(cat "$HOME/.claude/settings.json")" = '{"hooks":{}}' ]
  printf 'export A=1\n' > "$HOME/.zshrc"; printf 'export A=1\n\0export B=2\n' > "$NEW"
  change "$HOME/.zshrc" "$NEW"
  [ "$status" -eq 2 ]; [[ "$output" == *"not text"* ]]; [[ "$output" != *"Type apply"* ]]
  [ "$(cat "$HOME/.zshrc")" = 'export A=1' ]
  cp "$HOME/.claude/settings.json" "$NEW"; touch -t 202001010000 "$HOME/.claude/settings.json"
  change "$HOME/.claude/settings.json" "$NEW"
  [ "$status" -eq 0 ]; [[ "$output" == *"nothing to change"* ]]; [[ "$output" != *"Type apply"* ]]
  [ "$(stat -f %Sm -t %Y "$HOME/.claude/settings.json")" = 2020 ]; [ ! -e "$B" ]
}

@test "a file the person can't write is left alone, and the sudo command to install the checked copy is printed" {
  mkdir -p "$BATS_TEST_TMPDIR/locked"; F="$(cd "$BATS_TEST_TMPDIR" && pwd -P)/locked/managed-settings.json"  # named physically, as it is shown
  printf '{"a":1}\n' > "$F"; chmod 444 "$F"; chmod 555 "$BATS_TEST_TMPDIR/locked"
  printf '{"a":2}\n' > "$NEW"
  change "$F" "$NEW"
  [ "$status" -eq 3 ]
  [ "$(cat "$F")" = '{"a":1}' ]
  # The checked copy waits in the config folder the agent guards protect, not in the backups folder.
  copy="$(echo "$HOME"/.config/fortkeep/change/*/proposed)"; cmp "$NEW" "$copy"; [ "$(stat -f %Lp "$copy")" = 600 ]
  [[ "$output" == *"sudo install -o $(id -un) -g $(stat -f %Sg "$F") -m 444 '$copy' '$F'"* ]]
  [ ! -e "$BATS_TEST_TMPDIR/sudo-ran" ]
}
