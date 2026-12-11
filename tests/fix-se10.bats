load helpers

# The token is joined from pieces here, so no file in the repo holds a whole one (make scan runs gitleaks).
setup() {
  setup_env; fix_tree
  GH="gh""p_Q7mK2pR9wX4vL8nT""3hJ6sD1fG5bZ0cY2eU4i"
  S="$HOME/.claude/projects/app/0b7c2f6e-3d4a-4e8b-9c1d-2a3b4c5d6e7f.jsonl"; mkdir -p "${S%/*}"
  jq -cn --arg t "$GH" '{content: ("GITHUB_TOKEN=" + $t)}' > "$S"; touch -t 202001010000 "$S"
  M="$HOME/.config/fortkeep/transcript-scrub-weekly"
}
fix() { run /bin/bash "$T/fixes/macos/BL-SE-10.sh" "$1"; }
approve() { date +%s > "$FORTKEEP_REPORTS/.approvals/BL-SE-10.$1"; }

@test "refuses without approval, changing nothing" {
  fix apply; [ "$status" -eq 4 ]; grep -qF "$GH" "$S"; [ ! -e "$M" ]
}
@test "apply redacts, turns weekly redaction on, and says it keeps no backup and the secret needs revoking" {
  mkdir -p "$HOME/.config/fortkeep"; echo '{}' > "$HOME/.config/fortkeep/transcript-scan.json"
  approve apply; fix apply; [ "$status" -eq 0 ]
  ! grep -qF "$GH" "$S"; [ "$(jq -r .content "$S")" = "GITHUB_TOKEN=[REDACTED]" ]; [ -f "$M" ]
  [[ "$output" == *"Redacted 1 value(s) in 1 transcript file(s): 1 GitHub token(s)."* ]]; [[ "$output" == *"Weekly redaction is on"* ]]
  [[ "$output" == *"redaction can't be undone"* ]]; [[ "$output" == *"revoke it and make a new one"* ]]
  [ ! -e "$HOME/.config/fortkeep/transcript-scan.json" ]  # the stored count is stale: the next review counts again
  grep -q '| BL-SE-10 | apply |' "$FORTKEEP_REPORTS/change-log.md"
  [ "$(FORTKEEP_LONG_RUN=1 /bin/bash "$REPO/checks/macos/BL-SE-10.sh" | jq -r .status)" = PASS ]
}
@test "undo removes only the weekly marker: redacted values stay redacted, and uninstall needn't wait for it" {
  approve apply; fix apply; [ "$status" -eq 0 ]
  [ "$(/bin/bash -c '. "$1/fixes/lib/applied.sh"; fx_applied' _ "$T" | cut -f1,2)" = "BL-SE-10	stays" ]
  approve undo; fix undo; [ "$status" -eq 0 ]
  [ ! -e "$M" ]; [ "$(jq -r .content "$S")" = "GITHUB_TOKEN=[REDACTED]" ]; [[ "$output" == *"stay redacted"* ]]
  approve undo; fix undo; [ "$status" -eq 5 ]
}
@test "its Apply and Undo questions say the redaction can't be undone, instead of promising an undo" {
  for a in apply undo; do
    q="$("$REPO/checks/ask.sh" BL-SE-10 "$a" | jq -r .question)"
    [[ "$q" == *"redaction can't be undone"* ]]; [[ "$q" != *"which you can undo"* ]]; [[ "$q" != *"puts back what the fix changed"* ]]
  done
}
@test "a weekly-redaction marker removed by hand: apply turns it on again, and undo still finishes" {
  approve apply; fix apply; [ "$status" -eq 0 ]; rm "$M"
  approve apply; fix apply; [ "$status" -eq 0 ]; [ -f "$M" ]; [[ "$output" != *"already on"* ]]
  rm "$M"
  approve undo; fix undo; [ "$status" -eq 0 ]; [ ! -e "$M" ]
}
@test "undo turns weekly redaction off even after the fix's backups are gone" {
  approve apply; fix apply; [ "$status" -eq 0 ]; rm -rf "$FORTKEEP_BACKUPS"
  approve undo; fix undo; [ "$status" -eq 0 ]; [ ! -e "$M" ]
  approve undo; fix undo; [ "$status" -eq 5 ]
}
