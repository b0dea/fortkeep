load helpers

setup() {
  setup_env
  mkdir -p "$FORTKEEP_SYSROOT/Applications" "$HOME/Applications"
  # codesign: $VERIFY is the exit code of --verify, $INFO what -dv prints (on stderr), $DV its exit code.
  stub codesign 'case "$*" in
  *--verify*) exit "${VERIFY:-0}" ;;
  *-dv*) printf "%s\n" "${INFO-Signature size=9000
TeamIdentifier=ABCDE12345}" >&2; exit "${DV:-0}" ;;
esac'
}
chk() { run env PATH="$BATS_TEST_TMPDIR/bin:/usr/bin:/bin:/usr/sbin:/sbin" /bin/bash "$REPO/checks/macos/GD-RT-04.sh"; }
app() { mkdir -p "$1"; }

@test "GD-RT-04 no wallet app installed → NA" {
  chk; [ "$(field status)" = NA ]
}
@test "GD-RT-04 wallet apps signed by their maker, in /Applications and ~/Applications → PASS" {
  app "$FORTKEEP_SYSROOT/Applications/Ledger Live.app"; app "$HOME/Applications/Trezor Suite.app"
  chk; [ "$(field status)" = PASS ]; [[ "$(field evidence)" == "2 wallet app(s)"* ]]
}
@test "GD-RT-04 an app whose signature no longer verifies → FAIL naming the app and the test" {
  app "$FORTKEEP_SYSROOT/Applications/Exodus.app"
  VERIFY=1 chk; [ "$(field status)" = FAIL ]; [[ "$(field note)" == "Exodus.app: its signature no longer verifies"* ]]
}
@test "GD-RT-04 an ad-hoc or Team-ID-less signature → FAIL; one app failing is enough" {
  app "$FORTKEEP_SYSROOT/Applications/Ledger Wallet.app"; app "$FORTKEEP_SYSROOT/Applications/Exodus.app"
  INFO='Signature=adhoc
TeamIdentifier=not set' chk
  [ "$(field status)" = FAIL ]; [[ "$(field note)" == *"Ledger Wallet.app: it has no maker's Team ID, it is only ad-hoc signed"* ]]
  [[ "$(field evidence)" == "2 wallet app(s)"* ]]
  INFO='Signature size=9000' chk; [ "$(field status)" = FAIL ]; [[ "$(field note)" == *"no maker's Team ID"* ]]
}
@test "GD-RT-04 a failing app is never hidden by an app that can't be checked" {
  app "$FORTKEEP_SYSROOT/Applications/Exodus.app"; app "$FORTKEEP_SYSROOT/Applications/Trezor Suite.app"
  stub codesign 'case "$*" in *Trezor*) exit 7 ;; *--verify*) exit 1 ;; esac'
  chk; [ "$(field status)" = FAIL ]; [[ "$(field note)" == "Exodus.app:"* ]]
}
@test "GD-RT-04 codesign --verify failing in some other way → ERROR with evidence, never PASS" {
  app "$FORTKEEP_SYSROOT/Applications/Exodus.app"
  VERIFY=2 chk; [ "$(field status)" = ERROR ]; [[ "$(field evidence)" == "Exodus.app: codesign stopped"* ]]
}
@test "GD-RT-04 codesign -dv failing (not a missing Team ID) → ERROR, never a FAIL" {
  app "$FORTKEEP_SYSROOT/Applications/Exodus.app"
  DV=137 chk; [ "$(field status)" = ERROR ]; [[ "$(field evidence)" == "Exodus.app: codesign -dv stopped with exit 137" ]]
}
@test "GD-RT-04 a failed signature check is kept when -dv then errors → FAIL" {
  app "$FORTKEEP_SYSROOT/Applications/Exodus.app"
  VERIFY=1 DV=137 chk; [ "$(field status)" = FAIL ]; [[ "$(field note)" == "Exodus.app: its signature no longer verifies"* ]]
}
@test "GD-RT-04 a command overrunning its limit → ERROR naming the timeout" {
  app "$FORTKEEP_SYSROOT/Applications/Exodus.app"
  stub codesign 'sleep 5'
  sed 's/^LIMIT=20/LIMIT=1/' "$REPO/checks/macos/GD-RT-04.sh" > "$BATS_TEST_TMPDIR/quick.sh"
  run env PATH="$BATS_TEST_TMPDIR/bin:/usr/bin:/bin:/usr/sbin:/sbin" FORTKEEP_REPO="$REPO" /bin/bash -c ". '$REPO/checks/lib/common.sh'; ID=GD-RT-04; . /dev/stdin" < <(sed -n '/^apps=/,$p' "$BATS_TEST_TMPDIR/quick.sh")
  [ "$(field status)" = ERROR ]; [[ "$(field evidence)" == *"timed out"* ]]
}
@test "GD-RT-04 an app in a private folder isn't read" {
  app "$HOME/Applications/Exodus.app"; echo '~/Applications' > "$FORTKEEP_PRIVATE_PATHS"
  VERIFY=1 chk; [ "$(field status)" = NA ]; [[ "$(field note)" == *private* ]]
}
