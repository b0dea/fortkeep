load helpers

# The weekly update job (checks/weekly-update.sh) with every tool it runs stubbed: nothing is upgraded, nothing is
# fetched. Each stub logs its call to $C; a file named in $BATS_TEST_TMPDIR changes what a stub does.
setup() {
  setup_env
  C="$BATS_TEST_TMPDIR/calls"; F="$BATS_TEST_TMPDIR"
  W="$BATS_TEST_TMPDIR/w"; mkdir -p "$W/checks"
  cp -R "$REPO/checks/lib" "$W/checks/"; cp "$REPO/checks/weekly-update.sh" "$REPO/checks/fortkeep-weekly-update" "$W/checks/"
  export FORTKEEP_REPO="$W"
  stub osascript 'printf "%s\n" "$*" >> "$BATS_TEST_TMPDIR/notified"'
  stub sleep 'echo "sleep $*" >> "$BATS_TEST_TMPDIR/calls"'
  stub softwareupdate 'echo "softwareupdate $*" >> "$BATS_TEST_TMPDIR/calls"; echo "* Label: macOS Example Update"'
  stub nuclei 'echo "nuclei $*" >> "$BATS_TEST_TMPDIR/calls"; [ ! -f "$BATS_TEST_TMPDIR/nuclei-fails" ]'
  # Homebrew where it installs itself: pinnedtool is pinned and held back; owner/tap/stuck, a formula, and somecask stay
  # outdated when their files exist.
  B="$FORTKEEP_SYSROOT/opt/homebrew/bin"; mkdir -p "$B"
  printf '#!/bin/bash\necho "brew $*" >> "%s/calls"\ncase "$1 $2" in
  "upgrade ") [ ! -f "%s/upgrade-fails" ] ;;
  "list --pinned") echo pinnedtool ;;
  "outdated --formula") echo homebrew/core/pinnedtool; [ ! -f "%s/stuck" ] || echo owner/tap/stuck ;;
  "outdated --cask") [ ! -f "%s/cask" ] || echo somecask ;;
esac\n' "$F" "$F" "$F" "$F" > "$B/brew"; chmod +x "$B/brew"
  # The real uv and npm, and Safe Chain's shims for them: the job runs none of these itself, only safe-chain.
  stub uv 'echo "real uv $*" >> "$BATS_TEST_TMPDIR/calls"'; stub npm 'echo "real npm $*" >> "$BATS_TEST_TMPDIR/calls"'
  S="$HOME/.safe-chain/shims"; mkdir -p "$S" "$HOME/.safe-chain/bin"
  printf '#!/bin/bash\necho "shim $*" >> "%s"\n' "$C" > "$S/uv"; cp "$S/uv" "$S/npm"
  # safe-chain logs the tool, its arguments, the age gate it got and whether the shims were off its PATH. It prints
  # "timed out" and fails while the file timeouts holds a number above 0, counting it down.
  printf '#!/bin/bash\n[ "$1" = --version ] && { echo "safe-chain 1.5.20"; exit 0; }
case ":$PATH:" in *":%s:"*) s=shims-on ;; *) s=shims-off ;; esac
echo "safe-chain $* age=${%s:-unset} $s" >> "%s"
n="$(cat "%s/timeouts" 2>/dev/null || echo 0)"
if [ "$n" -gt 0 ]; then echo $((n - 1)) > "%s/timeouts"; echo "request timed out"; exit 1; fi\n' \
    "$S" "SAFE_CHAIN_MINIMUM_PACKAGE_AGE_HOURS" "$C" "$F" "$F" > "$HOME/.safe-chain/bin/safe-chain"
  chmod +x "$S/uv" "$S/npm" "$HOME/.safe-chain/bin/safe-chain"
  login 48
  # It runs only a copy that is exactly a signed release, as on a person's Mac.
  git -C "$W" init -q -b main; signers_into "$W"; commit "$W"; sign_release "$W" v0.1.0
  person_session
}
login() {  # [AGE] — the login shell: the shims and the stubs first on PATH, and the package-age gate when given
  printf 'export PATH="%s:%s/bin:$PATH"\n' "$S" "$BATS_TEST_TMPDIR" > "$HOME/.zlogin"
  [ -z "${1:-}" ] || printf 'export %s=%s\n' SAFE_CHAIN_MINIMUM_PACKAGE_AGE_HOURS "$1" >> "$HOME/.zlogin"
}
also() { printf '%s\n' "$1" > "$HOME/.config/fortkeep/weekly-update-also"; }  # WORDS — the opt-in file
record() { jq -c ".${1:-failed}" "$HOME/.config/fortkeep/weekly-update.json"; }  # [FIELD]

@test "by default, run by its launcher: Homebrew, nuclei templates and the macOS list, never uv or npm" {
  [ -x "$REPO/checks/fortkeep-weekly-update" ]
  run "$W/checks/fortkeep-weekly-update"; [ "$status" -eq 0 ]
  [ "$(cat "$C")" = "brew update
brew upgrade
brew outdated --cask --quiet
brew list --pinned
brew outdated --formula --quiet
nuclei -update-templates
softwareupdate -l" ]
  [[ "$output" == *"Pinned, not upgraded: pinnedtool"* ]]; [[ "$output" == *"Installed: 1.5.20"* ]]
  [ "$(record)" = '[]' ]; [ "$(record skipped)" = '[]' ]; [ ! -e "$F/notified" ]
}
@test "a failed step is recorded and notified and the rest still run; a formula left outdated fails, a pinned one doesn't" {
  touch "$F/stuck" "$F/nuclei-fails"
  run "$W/checks/weekly-update.sh"; [ "$status" -eq 1 ]
  [ "$(tail -n 1 "$C")" = "softwareupdate -l" ]
  [ "$(record)" = '["Homebrew formulae still outdated: stuck","nuclei templates (exit 1)"]' ]
  grep -q 'could not finish 2 step(s): Homebrew formulae still outdated: stuck, nuclei templates (exit 1)' "$F/notified"
}
@test "an outdated cask is named as skipped, not failed; brew upgrade failing with nothing left outdated is a failure" {
  export FORTKEEP_NO_NOTIFY=1
  touch "$F/cask" "$F/upgrade-fails"
  run "$W/checks/weekly-update.sh"; [ "$status" -eq 0 ]
  [ "$(record)" = '[]' ]; [[ "$(record skipped)" == *"Homebrew casks not upgraded"*"somecask"* ]]
  rm "$F/cask"
  run "$W/checks/weekly-update.sh"; [ "$status" -eq 1 ]
  [ "$(record)" = '["brew upgrade (exit 1)"]' ]
}
@test "brew is taken only from where Homebrew installs it, not from the PATH" {
  export FORTKEEP_NO_NOTIFY=1
  mv "$B/brew" "$BATS_TEST_TMPDIR/bin/brew"
  run "$W/checks/weekly-update.sh"; [ "$status" -eq 0 ]
  ! grep -q '^brew' "$C"; [ "$(record skipped)" = '["Homebrew: not installed"]' ]
}
@test "opted in, uv and npm run through safe-chain itself with the person's age gate, never a shim or the real tool" {
  export FORTKEEP_NO_NOTIFY=1
  also 'npm  uv
bogus'
  run "$W/checks/weekly-update.sh"; [ "$status" -eq 0 ]
  grep -qx 'safe-chain uv tool upgrade --all age=48 shims-off' "$C"
  grep -qx 'safe-chain npm update -g age=48 shims-off' "$C"
  ! grep -q -e '^shim' -e '^real' "$C"
  [[ "$output" == *"Ignored in ~/.config/fortkeep/weekly-update-also: bogus"* ]]
}
@test "opted in, uv and npm don't run without Safe Chain or a pinned age gate of 48 hours or more: failed steps" {
  export FORTKEEP_NO_NOTIFY=1
  also npm
  login; run "$W/checks/weekly-update.sh"; [ "$status" -eq 1 ]
  [ "$(record)" = '["npm global packages: not run, as the package-age gate is not pinned at 48 hours or more: see BL-SC-04"]' ]
  login 24; run "$W/checks/weekly-update.sh"; [ "$status" -eq 1 ]
  [[ "$(record)" == *"not pinned at 48 hours"* ]]
  login 48; rm "$HOME/.safe-chain/bin/safe-chain"; run "$W/checks/weekly-update.sh"; [ "$status" -eq 1 ]
  [[ "$(record)" == *"Safe Chain isn't installed"* ]]
  ! grep -q -e '^safe-chain' -e '^shim' -e '^real' "$C"
}
@test "an opt-in file that isn't a plain file is not read: a failed step" {
  export FORTKEEP_NO_NOTIFY=1
  printf 'npm\n' > "$F/elsewhere"; ln -s "$F/elsewhere" "$HOME/.config/fortkeep/weekly-update-also"
  run "$W/checks/weekly-update.sh"; [ "$status" -eq 1 ]
  [[ "$(record)" == *"isn't a plain file"* ]]; ! grep -q '^safe-chain' "$C"
}
@test "Safe Chain timing out gets one retry after a pause" {
  export FORTKEEP_NO_NOTIFY=1
  also npm; echo 1 > "$F/timeouts"
  run "$W/checks/weekly-update.sh"; [ "$status" -eq 0 ]
  [ "$(grep -c '^safe-chain npm' "$C")" = 2 ]; grep -qx 'sleep 120' "$C"
  [ "$(record)" = '[]' ]
}
@test "a login shell that can't be read is a failed step, and no tool step runs on a bare PATH" {
  export FORTKEEP_NO_NOTIFY=1
  also npm; printf 'exit 3\n' > "$HOME/.zlogin"
  run "$W/checks/weekly-update.sh"; [ "$status" -eq 1 ]
  [[ "$(record)" == *"could not read your login shell's PATH"* ]]; [[ "$(record skipped)" == *"not run without your login shell's PATH"* ]]
  [ "$(cat "$C")" = "softwareupdate -l" ]
}
@test "a run it can't record: says so, notifies and exits 1" {
  chmod 500 "$HOME/.config/fortkeep"
  run "$W/checks/weekly-update.sh"; chmod 700 "$HOME/.config/fortkeep"
  [ "$status" -eq 1 ]; [[ "$output" == *"Could not record this run"* ]]
  [ ! -e "$HOME/.config/fortkeep/weekly-update.json" ]; grep -q 'could not record it' "$F/notified"
}
@test "refuses a copy that isn't exactly a signed release: runs nothing, records no run, notifies" {
  echo '# edited' >> "$W/checks/lib/common.sh"
  run "$W/checks/weekly-update.sh"; [ "$status" -eq 1 ]
  [[ "$output" == *"Refused to run the update: "*"local changes"* ]]
  [ ! -e "$C" ]; [ ! -e "$HOME/.config/fortkeep/weekly-update.json" ]
  grep -q "weekly update did not run" "$F/notified"
}
