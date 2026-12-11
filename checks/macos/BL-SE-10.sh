#!/bin/bash
. "$(dirname "$0")/../lib/common.sh"
. "$(dirname "$0")/../lib/baselines.sh"
ID=BL-SE-10
# Counts values that look like secrets in coding agents' transcripts, by the rules the fix redacts with
# (fixes/files/transcript-scrub.sh). Transcripts reach several GB, which take minutes to read: the weekly job and a check
# typed in the Terminal app read them all, other runs report the last stored result with its age, and a run with
# nothing usable stored reads them itself, within its time.
# Kept beside the accepted baselines, where every agent guard refuses writes: a stored PASS mustn't be forgeable.
STORE="$HOME/.config/fortkeep/transcript-scan.json"
# Never read or write it through a symlink: a link could point the check at a PASS kept anywhere.
safe() { fortkeep_plain_store "${STORE%/*}" transcript-scan.json transcript-scan.json.tmp; }
SCAN="$FORTKEEP_REPO/fixes/files/transcript-scrub.sh"
# A stored result counts only for the rules and the private folders it was made with: one that named a folder made
# private since must not be shown again.
rules="$({ cat "$SCAN" "${SCAN%.sh}.pl"; fortkeep_private_list; } 2>/dev/null | /usr/bin/shasum -a 256 | cut -d' ' -f1)"
long="${FORTKEEP_WEEKLY_RUN:-}${FORTKEEP_LONG_RUN:-}"
if [ -z "$long" ] && { [ -e "$STORE" ] || [ -L "$STORE" ]; }; then
  safe || { fortkeep_result "$ID" ERROR "The stored transcript scan isn't a plain file in a plain folder" "$(fortkeep_tilde "$STORE") or its folder is a symlink or not a file: look at it, then delete it so the next review scans again"; exit 0; }
  r="$(jq -ce --arg r "$rules" 'select((.status | IN("PASS", "FAIL", "NA", "ERROR")) and (.evidence | type == "string")
    and (.note | type == "string") and (.time | type == "number" and . == floor) and .rules == $r)' "$STORE" 2>/dev/null)" || r=""
  if [ -n "$r" ]; then
    age=$(( $(date +%s) - $(jq -r '.time' <<<"$r") ))
    # Older than the weekly job's interval, or dated ahead of this Mac's clock: scan again.
    if [ "$age" -ge -86400 ] && [ "$age" -le $((8 * 86400)) ]; then
      days=$(( age > 0 ? age / 86400 : 0 ))
      fortkeep_result "$ID" "$(jq -r '.status' <<<"$r")" "$(jq -r '.evidence' <<<"$r") (scanned $days day(s) ago)" "$(jq -r '.note' <<<"$r")"
      exit 0
    fi
  fi
fi

finish() {  # STATUS EVIDENCE [NOTE] — report the scan's result and keep it for the runs until the next long one
  local out note="${3:-}"
  out="$(fortkeep_result "$ID" "$1" "$2" "$note")" || exit 1
  if ! { safe && (umask 077; mkdir -p "${STORE%/*}") && jq -c --argjson t "$(date +%s)" --arg r "$rules" '{status, evidence, note, time: $t, rules: $r}' <<<"$out" > "$STORE.tmp" \
    && mv -f "$STORE.tmp" "$STORE"; } 2>/dev/null; then
    rm -f "$STORE.tmp" 2>/dev/null
    out="$(fortkeep_result "$ID" "$1" "$2" "${note:+$note }Could not store this result in $(fortkeep_tilde "$STORE"), so the next review scans again.")"
  fi
  printf '%s\n' "$out"
  exit 0
}

# The time to read in: the control's timeout less a margin for listing the files. A run that the weekly job or a
# person at a keyboard started gets three times as long, as run.sh gives it.
budget=150; [ -z "$long" ] || budget=540
out="$(fortkeep_timeout $((budget + 40)) "$SCAN" count "$budget" 2>/dev/null)"; rc=$?
done_line="$(printf '%s\n' "$out" | grep '^DONE	' | tail -n 1)"
[ "$rc" -ne 142 ] || { fortkeep_result "$ID" ERROR "The transcript scan timed out after $((budget + 40))s" "Run the check again when the Mac is less busy"; exit 0; }
if [ "$rc" -ne 0 ] || [ -z "$done_line" ]; then
  fortkeep_result "$ID" ERROR "The transcript scan failed (exit $rc)" "fixes/files/transcript-scrub.sh count gave no summary"; exit 0
fi
skipped=""; printf '%s\n' "$out" | grep -qx PRIVATE && skipped="a private folder was excluded"
stores="$(printf '%s\n' "$out" | grep '^STORE	')"
read_n="$(printf '%s' "$done_line" | cut -f2)"; total="$(printf '%s' "$done_line" | cut -f3)"
sum() { printf '%s\n' "$stores" | awk -F'\t' -v c="$1" '{ s += $c } END { print s + 0 }'; }  # COLUMN
found="$(sum 3)"; with="$(sum 4)"; unread="$(sum 6)"; zst="$(sum 8)"
where="$(printf '%s\n' "$stores" | awk -F'\t' '$3 > 0 { printf "%s%s: %d in %d file(s)", (n++ ? "; " : ""), $2, $3, $4 }')"
blocked="$(printf '%s\n' "$stores" | awk -F'\t' '$6 > 0 { printf "%s%s", (n++ ? ", " : ""), $2 }')"
# What the scan doesn't cover, in every note: a PASS says nothing about these.
gaps="Not covered: Codex's and OpenCode's SQLite databases"
[ "$zst" -eq 0 ] || gaps="$gaps, and $zst compressed Codex session(s)"
partly=""
if [ "$read_n" -lt "$total" ]; then
  partly="The time ran out after $read_n of $total file(s)"
  [ -n "$long" ] || partly="$partly: type fortkeep check in the Terminal app, or let the weekly security check (BL-AU-02) read them all"
  partly="$partly."
fi
note() {  # PARTS... — the non-empty parts as one note
  local n="" p
  for p in "$@"; do [ -z "$p" ] || n="$n${n:+ }$p"; done
  printf '%s' "$n"
}
if [ -z "$stores" ]; then
  [ -z "$skipped" ] || finish ERROR "Could not check every agent transcript folder" "$skipped"
  finish NA "No AI-agent transcripts on this Mac"
fi
unr=""; [ "$unread" -eq 0 ] || unr="Could not read $unread file(s) or folder(s) in: $blocked."
skp=""; [ -z "$skipped" ] || skp="($skipped)"
if [ "$found" -gt 0 ]; then
  finish FAIL "$found value(s) that look like secrets in $with transcript file(s)" "$(note "$where." "$partly" "$unr" "$gaps." "$skp")"
elif [ -n "$partly" ] || [ "$unread" -gt 0 ]; then
  what="Could not read every transcript file"; [ -z "$partly" ] || what="Read $read_n of $total transcript file(s)"
  finish ERROR "$what, none holds a secret so far" "$(note "$partly" "$unr" "$gaps." "$skp")"
else
  finish PASS "$read_n transcript file(s) read, no secrets in the clear" "$(note "$gaps." "$skp")"
fi
