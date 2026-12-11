load helpers

# Secret-shaped values are joined from pieces here, so no file in the repo holds a whole one (make scan runs gitleaks).
setup() {
  setup_env
  B36="Q7mK2pR9wX4vL8nT""3hJ6sD1fG5bZ0cY2eU4i"; GH="gh""p_$B36"; KV="Zq8Lr2Vm9K""x4Tw7Pn3Hs"
  P="$HOME/.claude/projects"; mkdir -p "$P/app"
}
# A long run always scans; a short one may report the stored result (the last test).
chk() { FORTKEEP_LONG_RUN=1 short; }
short() { run env PATH="$BATS_TEST_TMPDIR/bin:/usr/bin:/bin:/usr/sbin:/sbin" /bin/bash "$REPO/checks/macos/BL-SE-10.sh"; }
scrub() { run "$REPO/fixes/files/transcript-scrub.sh" "$@"; }
old() { touch -t 202001010000 "$@"; }  # a session closed long ago
line() {  # FILE — a JSONL transcript line holding a token in an env line, a quoted KEY="value" and a bare token
  jq -cn --arg t "$GH" --arg v "$KV" '{type: "tool_result", content: ("GITHUB_TOKEN=" + $t + "\nAPI_KEY=\"" + $v + "\"\n" + $t + " end")}' >> "$1"
}

@test "BL-SE-10 no transcripts → NA; a clean one → PASS; secrets → FAIL counted per folder, never a value, line or file name" {
  rm -rf "$HOME/.claude"
  chk; [ "$(field status)" = NA ]
  mkdir -p "$P/app"; echo '{"type":"user","content":"hello"}' > "$P/app/s.jsonl"
  chk; [ "$(field status)" = PASS ]; [[ "$(field note)" == *"Not covered: Codex's and OpenCode's SQLite databases"* ]]
  # A project folder named after a secret: the folder isn't named in the result either.
  mkdir -p "$P/x-$KV"; line "$P/x-$KV/run-$B36.jsonl"; mkdir -p "$HOME/.codex/sessions"; line "$HOME/.codex/sessions/r.jsonl"
  chk; [ "$(field status)" = FAIL ]
  [ "$(field evidence)" = "6 value(s) that look like secrets in 2 transcript file(s)" ]
  [[ "$(field note)" == *"~/.claude/projects: 3 in 1 file(s); ~/.codex/sessions: 3 in 1 file(s)."* ]]
  [[ "$output" != *"$B36"* ]]; [[ "$output" != *"$KV"* ]]; [[ "$output" != *GITHUB_TOKEN* ]]; [[ "$output" != *run-* ]]
}
@test "BL-SE-10 placeholders, redacted values, names, URLs and documentation examples don't count" {
  f="$P/app/s.txt"
  { printf 'gh%s_%s\n' p "$(printf 'x%.0s' $(seq 36))"
    printf 'AKIA%s%s\n' IOSFODNN7 EXAMPLE
    printf 'API_KEY=%s\n' '[REDACTED]' '${API_KEY}' "your_api_key""_here_1234"; printf 'token: %s\n' '<token>'
    printf 'TOKEN_URL: https://login.microsoftonline.com/common/oauth2/v2.0/token\n'
    printf 'token: process.env.GH_TOKEN2\ntokenizer: openai/clip-vit-base-patch32\ntoken_expires_at: 2026-11-03T12:00:00Z\n'
    printf 'sk_%s_%s\n' test 4eC39HqLyjWDarjtT1zdp7dc
    printf 'password: correcthorsebatterystaple\nxgh%s\n' "p_$B36"; } > "$f"
  chk; [ "$(field status)" = PASS ]
  printf 'gh%s\n' "p_$B36" >> "$f"
  chk; [ "$(field status)" = FAIL ]; [[ "$(field evidence)" == "1 value(s) "* ]]
}
@test "BL-SE-10 a transcript or folder that can't be read → ERROR naming the folder; a secret elsewhere still FAILs" {
  [ "$(id -u)" -ne 0 ] || skip "root reads everything"
  echo '{}' > "$P/app/s.jsonl"; chmod 000 "$P/app/s.jsonl"
  chk; chmod 600 "$P/app/s.jsonl"
  [ "$(field status)" = ERROR ]; [[ "$(field note)" == *"Could not read 1 file(s) or folder(s) in: ~/.claude/projects."* ]]
  mkdir -p "$P/locked"; chmod 000 "$P/locked"; line "$P/app/s.jsonl"
  chk; chmod 700 "$P/locked"
  [ "$(field status)" = FAIL ]; [[ "$(field note)" == *"Could not read 1 file(s) or folder(s) in: ~/.claude/projects."* ]]
}
@test "BL-SE-10 never reads a private transcript folder: a note says one was excluded, and ERROR when it was the only one" {
  line "$P/app/s.jsonl"; printf '%s\n' "$HOME/.claude" > "$FORTKEEP_PRIVATE_PATHS"
  chk; [ "$(field status)" = ERROR ]; [ "$(field note)" = "a private folder was excluded" ]; [[ "$output" != *.claude* ]]
  mkdir -p "$HOME/.codex/sessions"; echo '{}' > "$HOME/.codex/sessions/r.jsonl"
  chk; [ "$(field status)" = PASS ]; [[ "$(field note)" == *"(a private folder was excluded)"* ]]; [[ "$output" != *.claude* ]]
  # A private folder inside a transcript folder, listed as the home folder is spelled, while the folder is walked by
  # its physical path.
  rm "$P/app/s.jsonl"; mkdir -p "$P/hidden"; line "$P/hidden/s.jsonl"; line "$P/app/s.jsonl"; printf '%s\n' "$P/hidden" > "$FORTKEEP_PRIVATE_PATHS"
  chk; [ "$(field status)" = FAIL ]; [[ "$(field evidence)" == "3 value(s) "* ]]; [[ "$(field note)" == *"(a private folder was excluded)"* ]]
  [[ "$output" != *hidden* ]]
}
@test "BL-SE-10 a run reuses the stored scan with its age; a weekly run, or a change to the rules or private folders, scans again" {
  echo '{}' > "$P/app/s.jsonl"; S="$HOME/.config/fortkeep/transcript-scan.json"
  short; [ "$(field status)" = PASS ]; [ "$(jq -r .status "$S")" = PASS ]
  line "$P/app/s.jsonl"
  short; [ "$(field status)" = PASS ]; [[ "$(field evidence)" == *"(scanned 0 day(s) ago)" ]]
  jq '.rules = "older rules"' "$S" > "$BATS_TEST_TMPDIR/s"; mv "$BATS_TEST_TMPDIR/s" "$S"
  short; [ "$(field status)" = FAIL ]
  echo '{}' > "$P/app/s.jsonl"
  FORTKEEP_WEEKLY_RUN=1 short; [ "$(field status)" = PASS ]; [[ "$(field evidence)" != *"ago)" ]]
  # A folder made private since is never named again by a stored result.
  line "$P/app/s.jsonl"; FORTKEEP_WEEKLY_RUN=1 short; [ "$(field status)" = FAIL ]
  printf '%s\n' "$HOME/.claude" > "$FORTKEEP_PRIVATE_PATHS"
  short; [ "$(field status)" = ERROR ]; [[ "$output" != *.claude* ]]
}

@test "transcript-scrub apply redacts both rule families, keeps the rest of each line and valid JSON, and a count then finds 0" {
  f="$P/app/s.jsonl"; line "$f"; echo '{"type":"user","content":"nothing here"}' >> "$f"; chmod 640 "$f"; old "$f"
  before="$(stat -f '%Lp %m' "$f")"
  scrub apply; [ "$status" -eq 0 ]
  [[ "${lines[${#lines[@]}-1]}" == "Redacted 3 value(s) in 1 transcript file(s)." ]]
  [ "$(jq -r 'select(.type == "tool_result") | .content' "$f")" = $'GITHUB_TOKEN=[REDACTED]\nAPI_KEY="[REDACTED]"\n[REDACTED] end' ]
  [ "$(jq -r 'select(.type == "user") | .content' "$f")" = "nothing here" ]
  [ "$(stat -f '%Lp %m' "$f")" = "$before" ]
  [ -z "$(find "$P" -name '.*fortkeep-*')" ]
  scrub count; [[ "$output" == *$'STORE\t~/.claude/projects\t0\t0\t1\t'* ]]
}
@test "transcript-scrub apply leaves a file a session is using, written to in the last 10 minutes or held open, and says how many" {
  line "$P/app/new.jsonl"; line "$P/app/open.jsonl"; old "$P/app/open.jsonl"
  exec 5>>"$P/app/open.jsonl"  # an idle session keeps its transcript open (bats keeps 3 and 4)
  scrub apply; exec 5>&-
  [ "$status" -eq 0 ]; grep -qF "$GH" "$P/app/new.jsonl"; grep -qF "$GH" "$P/app/open.jsonl"
  [[ "$output" == *"Redacted 0 value(s) in 0 transcript file(s); left 2 file(s) a session is using (written to in the last 10 minutes, or held open) for the next run."* ]]
}
@test "transcript-scrub never touches the credential stores beside the transcripts" {
  mkdir -p "$HOME/.codex/sessions"; line "$HOME/.codex/sessions/r.jsonl"
  for c in "$HOME/.codex/auth.json" "$HOME/.claude/.credentials.json" "$HOME/.codex/sessions/auth.json"; do
    printf '{"token":"%s"}\n' "$GH" > "$c"; old "$c"
  done
  old "$HOME/.codex/sessions/r.jsonl"
  scrub apply; [ "$status" -eq 0 ]; ! grep -qF "$GH" "$HOME/.codex/sessions/r.jsonl"
  for c in "$HOME/.codex/auth.json" "$HOME/.claude/.credentials.json" "$HOME/.codex/sessions/auth.json"; do grep -qF "$GH" "$c"; done
}
@test "transcript-scrub.pl reads a line of hundreds of KB in linear time" {
  # Runs of names, separators and token prefixes: a pattern that backtracks over a run took minutes on such a line.
  /usr/bin/perl -e 'print "TOKEN_A=" x 30000, "q" x 200000, " ", "Token" x 40000, " ", "Xglpat-" x 30000, " ", ("Xxo" . "xb-5820193746-5820193746") x 10000, " ", "sk-" x 30000, "token= " x 30000, "AKIA" x 20000, " $ARGV[0]\n"' "$GH" > "$P/app/long.jsonl"
  printf '\001F\0%s\0' "$P/app/long.jsonl" > "$BATS_TEST_TMPDIR/in"
  start=$(date +%s)
  run /usr/bin/perl -e 'alarm 30; exec @ARGV' /usr/bin/perl "$REPO/fixes/files/transcript-scrub.pl" count 0 < "$BATS_TEST_TMPDIR/in"
  [ $(( $(date +%s) - start )) -lt 10 ]
  [ "${lines[0]}" = $'STORE\tF\t1\t1\t1\t0\t0\t0\t0' ]
}
@test "transcript-scrub.pl doesn't count a transcript gone by the time it is read as one it ran out of time for" {
  printf '\001F\0%s\0' "$P/app/gone.jsonl" > "$BATS_TEST_TMPDIR/in"
  run /usr/bin/perl "$REPO/fixes/files/transcript-scrub.pl" apply 0 < "$BATS_TEST_TMPDIR/in"
  [ "${lines[1]}" = $'DONE\t0\t0' ]; [[ "$output" != *"time ran out"* ]]
}
