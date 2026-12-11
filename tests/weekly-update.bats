load helpers

# The weekly update job (checks/weekly-update.sh) with every tool it runs stubbed: nothing is upgraded, nothing is
# fetched. Each stub logs its call to $C.
setup() {
  setup_env
  C="$BATS_TEST_TMPDIR/calls"
  W="$BATS_TEST_TMPDIR/w"; mkdir -p "$W/checks"
  cp -R "$REPO/checks/lib" "$W/checks/"; cp "$REPO/checks/weekly-update.sh" "$REPO/checks/fortkeep-weekly-update" "$W/checks/"
  export FORTKEEP_REPO="$W"
  stub osascript 'printf "%s\n" "$*" >> "$BATS_TEST_TMPDIR/notified"'
  stub softwareupdate 'echo "softwareupdate $*" >> "$BATS_TEST_TMPDIR/calls"; echo "* Label: macOS Example Update"'
  stub nuclei 'echo "nuclei $*" >> "$BATS_TEST_TMPDIR/calls"; echo "templates are up to date"'
  # Homebrew: pinnedtool is pinned and held back; a tap's formula, owner/tap/stuck, is still outdated after the upgrade.
  stub brew 'echo "brew $*" >> "$BATS_TEST_TMPDIR/calls"
case "$1" in list) echo pinnedtool ;; outdated) echo homebrew/core/pinnedtool; [ -f "$BATS_TEST_TMPDIR/stuck" ] && echo owner/tap/stuck ;; esac; exit 0'
  # The real uv and npm, which the job must never run itself, and Safe Chain's shims for them.
  stub uv 'echo "real uv $*" >> "$BATS_TEST_TMPDIR/calls"'; stub npm 'echo "real npm $*" >> "$BATS_TEST_TMPDIR/calls"'
  S="$HOME/.safe-chain/shims"; mkdir -p "$S"
  printf '#!/bin/bash\necho "shim uv $*" >> "%s"\n[ ! -f "%s/uv-fails" ] || exit 2\n' "$C" "$BATS_TEST_TMPDIR" > "$S/uv"
  printf '#!/bin/bash\necho "shim npm $*" >> "%s"\n' "$C" > "$S/npm"
  chmod +x "$S/uv" "$S/npm"
  login_path "$S:$BATS_TEST_TMPDIR/bin"
  # It runs only a copy that is exactly a signed release, as on a person's Mac.
  git -C "$W" init -q -b main; signers_into "$W"; commit "$W"; sign_release "$W" v0.1.0
  person_session
}
login_path() { printf 'export PATH="%s:$PATH"\n' "$1" > "$HOME/.zlogin"; }  # DIRS — put first on the login shell's PATH
record() { jq -c .failed "$HOME/.config/fortkeep/weekly-update.json"; }

@test "the launcher runs every step; a failed step is recorded and notified and the rest still run; pinned is not a failure" {
  [ -x "$REPO/checks/fortkeep-weekly-update" ]
  touch "$BATS_TEST_TMPDIR/stuck" "$BATS_TEST_TMPDIR/uv-fails"
  run "$W/checks/fortkeep-weekly-update"; [ "$status" -eq 1 ]
  [ "$(cat "$C")" = "brew update
brew upgrade
brew list --pinned
brew outdated --quiet
shim uv tool upgrade --all
shim npm update -g
nuclei -update-templates
softwareupdate -l" ]
  [[ "$output" == *"Pinned, not upgraded: pinnedtool"* ]]
  [ "$(record)" = '["Homebrew still outdated: stuck","uv tools (exit 2)"]' ]
  grep -q 'could not finish 2 step(s): Homebrew still outdated: stuck, uv tools (exit 2)' "$BATS_TEST_TMPDIR/notified"
  rm "$BATS_TEST_TMPDIR/stuck" "$BATS_TEST_TMPDIR/uv-fails" "$BATS_TEST_TMPDIR/notified"
  run "$W/checks/fortkeep-weekly-update"; [ "$status" -eq 0 ]
  [ "$(record)" = '[]' ]; [ ! -e "$BATS_TEST_TMPDIR/notified" ]
}
@test "uv and npm are upgraded only through Safe Chain's shims: skipped, with the reason, without them" {
  export FORTKEEP_NO_NOTIFY=1
  login_path "$BATS_TEST_TMPDIR/bin:$S"
  run "$W/checks/weekly-update.sh"; [ "$status" -eq 0 ]
  [[ "$output" == *"Skipped: uv on your PATH is $BATS_TEST_TMPDIR/bin/uv, not Safe Chain's shim"* ]]
  [[ "$output" == *"Skipped: npm on your PATH is"*"not Safe Chain's shim"* ]]
  rm -rf "$HOME/.safe-chain"
  run "$W/checks/weekly-update.sh"; [ "$status" -eq 0 ]
  [ "$(grep -c "Skipped: Safe Chain isn't installed" <<<"$output")" = 2 ]
  ! grep -q -e uv -e npm "$C"
  [ "$(record)" = '[]' ]
}
@test "refuses a copy that isn't exactly a signed release: runs nothing, records no run, notifies" {
  echo '# edited' >> "$W/checks/lib/common.sh"
  run "$W/checks/weekly-update.sh"; [ "$status" -eq 1 ]
  [[ "$output" == *"Refused to run the update: "*"local changes"* ]]
  [ ! -e "$C" ]; [ ! -e "$HOME/.config/fortkeep/weekly-update.json" ]
  grep -q "weekly update did not run" "$BATS_TEST_TMPDIR/notified"
}
