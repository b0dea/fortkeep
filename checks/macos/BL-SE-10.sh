#!/bin/bash
. "$(dirname "$0")/../lib/common.sh"
. "$(dirname "$0")/../lib/baselines.sh"
ID=BL-SE-10
# Counts values that look like secrets in coding agents' transcripts, by the rules the fix redacts with
# (fixes/files/transcript-scrub.sh). Transcripts reach several GB, which take minutes to read: the weekly job reads
# them all, other runs report its last stored result with its age, and a run with nothing usable stored reads them
# itself, within its time (three times as long when typed in the Terminal app).
# Kept beside the accepted baselines, where every agent guard refuses writes: a stored PASS mustn't be forgeable.
STORE="$HOME/.config/fortkeep/transcript-scan.json"
# Never read or write it through a symlink: a link could point the check at a PASS kept anywhere.
safe() { fortkeep_plain_store "${STORE%/*}" transcript-scan.json transcript-scan.json.tmp; }
SCAN="$FORTKEEP_REPO/fixes/files/transcript-scrub.sh"
weekly="${FORTKEEP_WEEKLY_RUN:-}"; long="${FORTKEEP_WEEKLY_RUN:-}${FORTKEEP_LONG_RUN:-}"
# A stored result answers only for the rules, the private folders and the transcript folders it was made with: the
# weekly job may see other config folders than an agent's session, and a folder made private since is never named again.
roots="$("$SCAN" roots 2>/dev/null)" || { fortkeep_result "$ID" ERROR "Could not list the agent transcript folders" "fixes/files/transcript-scrub.sh roots failed"; exit 0; }
key="$({ cat "$SCAN" "${SCAN%.sh}.pl"; fortkeep_private_list; printf '%s\n' "$roots"; } 2>/dev/null | /usr/bin/shasum -a 256 | cut -d' ' -f1)"
if [ -z "$weekly" ] && { [ -e "$STORE" ] || [ -L "$STORE" ]; }; then
  safe || { fortkeep_result "$ID" ERROR "The stored transcript scan isn't a plain file in a plain folder" "$(fortkeep_tilde "$STORE") or its folder is a symlink or not a file: look at it, then delete it so the next review scans again"; exit 0; }
  # One JSON document, its time a plain whole number, before any arithmetic on it.
  r="$(jq -cse --arg k "$key" 'select(length == 1) | .[0] | select(type == "object" and (.status | IN("PASS", "FAIL", "NA", "ERROR"))
    and (.evidence | type == "string") and (.note | type == "string") and (.time | (type == "number") and (tostring | test("^[0-9]{1,11}$")))
    and .rules == $k)' "$STORE" 2>/dev/null)" || r=""
  # A check typed in the Terminal app finishes a scan that ran out of time before.
  [ -z "$r" ] || [ -z "$long" ] || [ "$(jq -r '.status' <<<"$r")" != ERROR ] || r=""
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

finish() {  # STATUS EVIDENCE [NOTE] — report the scan's result and keep it for the runs until the next weekly one
  local out note="${3:-}"
  out="$(fortkeep_result "$ID" "$1" "$2" "$note")" || exit 1
  if ! { safe && (umask 077; mkdir -p "${STORE%/*}" && jq -c --argjson t "$(date +%s)" --arg k "$key" '{status, evidence, note, time: $t, rules: $k}' <<<"$out" > "$STORE.tmp") \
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
found="$(sum 3)"; with="$(sum 4)"; unread="$(sum 6)"; zst="$(sum 7)"
where="$(printf '%s\n' "$stores" | awk -F'\t' '$3 > 0 { printf "%s%s: %d in %d file(s)", (n++ ? "; " : ""), $2, $3, $4 }')"
kinds="$(printf '%s\n' "$out" | awk -F'\t' '$1 == "KIND" { printf "%s%d %s", (n++ ? ", " : ""), $3, $2 ($2 ~ /^value/ ? "" : "(s)") }' | sed 's/\([0-9]\) value named/\1 value(s) named/g')"
blocked="$(printf '%s\n' "$stores" | awk -F'\t' '$6 > 0 { printf "%s%s", (n++ ? ", " : ""), $2 }')"
# What isn't looked for or can't be read, in every note: a PASS says nothing about these.
gaps="Not looked for: passwords inside URLs, \"password\" pairs in JSON, command-line --password values, and private keys spread over several lines of saved tool output. Not read: Codex's and OpenCode's SQLite databases"
zstw=""; [ "$zst" -eq 0 ] || zstw="$zst compressed Codex session(s), which macOS's own tools can't open"
[ -z "$zstw" ] || gaps="$gaps, and $zstw"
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
unr=""; [ "$unread" -eq 0 ] || unr="Could not read $unread file(s) or folder(s) in: $blocked."
skp=""; [ -z "$skipped" ] || skp="($skipped)"
if [ -z "$stores" ]; then
  [ -z "$skipped" ] || finish ERROR "Could not check every agent transcript folder" "$skipped"
  finish NA "No AI-agent transcripts on this Mac"
fi
if [ "$found" -gt 0 ]; then
  finish FAIL "$found value(s) that look like secrets in $with transcript file(s)" "$(note "Kinds: $kinds." "Where: $where." "$partly" "$unr" "$gaps." "$skp")"
elif [ -n "$partly" ] || [ "$unread" -gt 0 ]; then
  what="Could not read every transcript file"; [ -z "$partly" ] || what="Read $read_n of $total transcript file(s)"
  finish ERROR "$what, none holds a secret so far" "$(note "$partly" "$unr" "$gaps." "$skp")"
elif [ "$read_n" -eq 0 ]; then
  # Nothing it could read: no answer, rather than a PASS for files it never opened.
  finish NA "No AI-agent transcripts this check can read" "$(note "${zstw:+Left unread: $zstw.}" "$skp")"
else
  finish PASS "$read_n transcript file(s) read: none holds a value of the kinds fortkeep looks for" "$(note "$gaps." "$skp")"
fi
