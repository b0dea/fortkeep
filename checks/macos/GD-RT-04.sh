#!/bin/bash
. "$(dirname "$0")/../lib/common.sh"
ID=GD-RT-04
# Sources (checked 2026-12-10): Odyssey replaces /Applications/Ledger Live.app with an unsigned copy —
#   https://www.jamf.com/blog/signed-and-stealing-uncovering-new-insights-on-odyssey-infostealer/;
# DigitStealer swaps Ledger Live's app.asar, and says the app is now called Ledger Wallet —
#   https://www.jamf.com/blog/jtl-digitstealer-macos-infostealer-analysis/;
# AMOS replaces Ledger Live — https://moonlock.com/anti-ledger-malware, and Trezor Suite —
#   https://community.hpe.com/t5/hpe-threat-labs/decrypting-amos-atomic-macos-stealer/ba-p/7271795.
# Exodus.app and Atomic Wallet.app are wallets the same stealers target for data (Jamf, Odyssey post); they are only
# tested for a valid signature, not named as replaced.
# Editors (VS Code, Cursor, iTerm) are left out: Electron apps that update themselves can fail --strict, and a false FAIL costs more than the gap.
apps=("Ledger Live.app" "Ledger Wallet.app" "Trezor Suite.app" "Exodus.app" "Atomic Wallet.app")
folders=("$(fortkeep_path /Applications)" "$HOME/Applications")
# One command's limit; a large Electron wallet verifies in a few seconds.
LIMIT=25

bad=""; err=""; found=0; skipped=""
for dir in "${folders[@]}"; do
  for name in "${apps[@]}"; do
    app="$dir/$name"
    [ -d "$app" ] || continue
    if fortkeep_is_private "$app"; then skipped=" (a private folder was excluded)"; continue; fi
    found=$((found + 1)); failed=""

    fortkeep_timeout $LIMIT codesign --verify --deep --strict "$app" >/dev/null 2>&1; rc=$?
    case "$rc" in
      0) ;;
      1) failed="its signature no longer verifies" ;;
      142) err="$name: the signature check timed out after ${LIMIT}s"; continue ;;
      *) err="$name: codesign stopped with exit $rc"; continue ;;
    esac

    fortkeep_timeout $LIMIT spctl -a -t exec "$app" >/dev/null 2>&1; rc=$?
    case "$rc" in
      0) ;;
      3) failed="${failed:+$failed, }Gatekeeper rejects it" ;;
      142) err="$name: the Gatekeeper check timed out after ${LIMIT}s"; continue ;;
      *) err="$name: spctl stopped with exit $rc"; continue ;;
    esac

    # -dv prints on stderr; an ad-hoc or unsigned app shows no Team ID, or "not set".
    info="$(fortkeep_timeout $LIMIT codesign -dv "$app" 2>&1)"
    team="$(printf '%s\n' "$info" | sed -n 's/^TeamIdentifier=//p' | head -1)"
    case "$team" in ''|"not set") failed="${failed:+$failed, }it has no maker's Team ID" ;; esac
    case "$info" in *"Signature=adhoc"*) failed="${failed:+$failed, }it is only ad-hoc signed" ;; esac

    [ -z "$failed" ] || bad="$bad$name: $failed"$'\n'
  done
done

bad="$(printf '%s' "$bad" | sed '/^$/d')"
if [ -n "$bad" ]; then
  fortkeep_result "$ID" FAIL "$(fortkeep_count "$bad") wallet app(s) are not as their maker signed them" "$(fortkeep_join "$bad" '; '). Don't open it or type a seed phrase into it; type /if-red.$skipped"
elif [ -n "$err" ]; then
  fortkeep_result "$ID" ERROR "$err" ""
elif [ "$found" -eq 0 ]; then
  fortkeep_result "$ID" NA "No desktop wallet app installed" "${skipped# }"
else
  fortkeep_result "$ID" PASS "$found wallet app(s) keep their maker's signature" "${skipped# }"
fi
