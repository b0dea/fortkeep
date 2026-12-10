# GD-RT-04 · Wallet apps keep their maker's signature

**Why:** Crypto wallet apps hold or sign for your funds, so stealers replace or patch them. A patched or swapped app no longer matches what its maker signed, and macOS can tell.

**Real attack:** The Odyssey stealer replaces `/Applications/Ledger Live.app` with a modified, unsigned copy ([source](https://www.jamf.com/blog/signed-and-stealing-uncovering-new-insights-on-odyssey-infostealer/)). DigitStealer rebuilds Ledger Live's `app.asar` with its own code ([source](https://www.jamf.com/blog/jtl-digitstealer-macos-infostealer-analysis/)). AMOS swaps in a fake Ledger Live that asks for your recovery phrase ([source](https://moonlock.com/anti-ledger-malware)).

**Check it yourself:** for each wallet app, `codesign --verify --deep --strict "/Applications/Ledger Live.app"` (no output means it passes), `spctl -a -t exec "/Applications/Ledger Live.app"` (it should say accepted), and `codesign -dv "/Applications/Ledger Live.app" 2>&1 | grep TeamIdentifier` (a real ID, not `not set`).

**How to fix:** don't open the app. Delete it and reinstall from the maker's own site. If you ever typed your seed phrase into it, assume it is stolen: move the funds to a new wallet with a new seed phrase, from a clean device. Type `/if-red` and follow it.

**What the agent is doing:** looking for Ledger Live, Ledger Wallet, Trezor Suite, Exodus and Atomic Wallet in `/Applications` and `~/Applications`, and running `codesign` and `spctl` on each one it finds. It reads signatures only and never opens an app. Nothing changes.
