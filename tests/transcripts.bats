load helpers
bats_require_minimum_version 1.5.0

# Secret-shaped values are joined from pieces here, so no file in the repo holds a whole one (make scan runs gitleaks).
setup() {
  setup_env
  B36="Q7mK2pR9wX4vL8nT""3hJ6sD1fG5bZ0cY2eU4i"; GH="gh""p_$B36"; KV="Zq8Lr2Vm9K""x4Tw7Pn3Hs"
  U1="0b7c2f6e-3d4a-4e8b-9c1d-2a3b4c5d6e7f"; U2="5e6f7a8b-9c0d-4e1f-8a2b-3c4d5e6f7a8b"
  P="$HOME/.claude/projects"; mkdir -p "$P/app"; T1="$P/app/$U1.jsonl"
}
# A long run always scans unless a fresh result is stored; a short one may report the stored result.
chk() { FORTKEEP_LONG_RUN=1 short; }
short() { run env PATH="$BATS_TEST_TMPDIR/bin:/usr/bin:/bin:/usr/sbin:/sbin" /bin/bash "$REPO/checks/macos/BL-SE-10.sh"; }
fresh() { rm -f "$HOME/.config/fortkeep/transcript-scan.json"; chk; }  # a scan now, not the stored result
scrub() { run "$REPO/fixes/files/transcript-scrub.sh" "$@"; }
old() { touch -t 202001010000 "$@"; }  # a session closed long ago
line() {  # FILE — a JSONL transcript line holding a token in an env line, a quoted KEY="value" and a bare token
  mkdir -p "${1%/*}"
  jq -cn --arg t "$GH" --arg v "$KV" '{type: "tool_result", content: ("GITHUB_TOKEN=" + $t + "\nAPI_KEY=\"" + $v + "\"\n" + $t + " end")}' >> "$1"
}

@test "BL-SE-10 no transcripts → NA; a clean one → PASS; secrets → FAIL counted per folder and kind, never a value, line or file name" {
  rm -rf "$HOME/.claude"
  chk; [ "$(field status)" = NA ]
  mkdir -p "$P/app"; echo '{"type":"user","content":"hello"}' > "$T1"
  fresh; [ "$(field status)" = PASS ]; [ "$(field evidence)" = "1 transcript file(s) read: none holds a value of the kinds fortkeep looks for" ]
  [[ "$(field note)" == *"Not looked for: passwords inside URLs"* ]]; [[ "$(field note)" == *"Not read: Codex's and OpenCode's SQLite databases"* ]]
  # A project folder named after a secret: the folder isn't named in the result either.
  line "$P/x-$KV/$U2.jsonl"; line "$HOME/.codex/sessions/2026/11/03/rollout-2026-11-03T10-00-00-$U1.jsonl"
  fresh; [ "$(field status)" = FAIL ]
  [ "$(field evidence)" = "6 value(s) that look like secrets in 2 transcript file(s)" ]
  [[ "$(field note)" == "Kinds: 4 GitHub token(s), 2 value(s) named like API_KEY. Where: ~/.claude/projects: 3 in 1 file(s); ~/.codex/sessions: 3 in 1 file(s)."* ]]
  [[ "$output" != *"$B36"* ]]; [[ "$output" != *"$KV"* ]]; [[ "$output" != *GITHUB_TOKEN* ]]; [[ "$output" != *"$U2"* ]]
}
@test "BL-SE-10 only the files that are transcripts are read or rewritten, never the files beside them" {
  # A Claude Desktop local agent mode session: its own Claude Code folder, plugins and the person's output files.
  S="$HOME/Library/Application Support/Claude/local-agent-mode-sessions/a1/b2/local_c3"
  real="$S/.claude/projects/-sessions-x/$U1.jsonl"; line "$real"
  others=("$S/audit.jsonl" "$S/.claude/settings.json" "$S/.claude/.claude.json" "$S/.claude/settings.local.json"
    "$S/.claude/todos/$U1-agent-$U1.json" "$S/.claude/tasks/$U1/1.json" "$S/.claude/mcp-needs-auth-cache.json"
    "$S/../scheduled-tasks.json" "$S/../cowork_plugins/p/.mcp.json" "$S/../cowork_plugins/p/hooks/hooks.json"
    "$S/../cowork_plugins/p/.claude-plugin/plugin.json" "$S/../cowork_plugins/p/manifest.json" "$S/outputs/data.json"
    "$S/outputs/app/node_modules/x/package.json" "$S/outputs/report.txt"
    "$P/app/$U1/subagents/agent-a1.meta.json" "$P/app/sessions-index.json" "$P/vercel-plugin/skill-injections.jsonl"
    "$P/app/memory/notes.txt" "$HOME/.codex/sessions/2026/11/03/notes.jsonl" "$HOME/.codex/session_index.jsonl")
  for f in "${others[@]}"; do line "$f"; done
  line "$P/app/$U1/subagents/agent-a1.jsonl"; line "$P/app/$U1/tool-results/toolu_1.txt"
  line "$HOME/.claude/history.jsonl"  # Claude Code's own prompt history: what the person typed or pasted
  find "$HOME" -type f -exec touch -t 202001010000 {} +
  for f in "${others[@]}"; do cp "$f" "$f.orig"; done
  chk; [ "$(field status)" = FAIL ]; [ "$(field evidence)" = "12 value(s) that look like secrets in 4 transcript file(s)" ]
  scrub apply; [ "$status" -eq 0 ]; [[ "${lines[${#lines[@]}-1]}" == "Redacted 12 value(s) in 4 transcript file(s): "* ]]
  ! grep -qF "$GH" "$real"
  for f in "${others[@]}"; do cmp -s "$f" "$f.orig"; done
}
@test "BL-SE-10 placeholders, redacted values, names, URLs, public keys and documentation examples don't count" {
  f="$T1"
  { printf 'gh%s_%s\n' p "$(printf 'x%.0s' $(seq 36))"
    printf 'AKIA%s%s\n' IOSFODNN7 EXAMPLE
    printf 'API_KEY=%s\n' '[REDACTED]' '${API_KEY}' "your_api_key""_here_1234"; printf 'token: %s\n' '<token>'
    printf 'TOKEN_URL: https://login.microsoftonline.com/common/oauth2/v2.0/token\n'
    printf 'token: process.env.GH_TOKEN2\ntokenizer: openai/clip-vit-base-patch32\ntoken_expires_at: 2026-11-03T12:00:00Z\n'
    printf 'sk_%s_%s\n' test 4eC39HqLyjWDarjtT1zdp7dc
    printf 'password: correcthorsebatterystaple\nxgh%s\n' "p_$B36"
    # Names that describe a secret, values that are public or a digest, list positions and form tokens.
    printf 'TOKEN_ADDRESS=0x%s\nTOKEN_CONTRACT: 0x%s\n' 5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed 5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed
    printf 'TOKEN_ID=%s\napi_key_id: key_%s\nresumeToken: %s\n' "$U1" "Ab12Cd34Ef56""Gh78Ij90" "Q2x8Vm4Lp9""Kz7Rt3Ws6Y"
    printf 'secret_hash: %s\nToken: %s\n' 9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08 4f9c2a1e8b7d6c5f4e3d2c1b0a9f8e7d6c5b4a39
    printf 'app_secret_sha256: %s\nsecret_checksum: %s\n' 9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08 9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08
    printf 'API_KEY=AI%s\nMAPBOX_TOKEN=pk.%s\ncsrf_token: %s\n' "zaSyB1x2C3d4E5f6G7h8""I9j0K1l2M3n4O5p6Q" "eyJ1IjoibWFw""Ym94In0.Ab12Cd34Ef56Gh78" "Q2x8Vm4Lp9""Kz7Rt3Ws6Yh1Nj5Bf0"
    printf -- '-----BEGIN PUBLIC KEY-----\\nMIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAu1SU1LfVLPHCozMxH2Mo1234567890\\n-----END PUBLIC KEY-----\n'
    printf 'Authorization: Bearer $TOKEN\nAuthorization: Bearer <token>\ntoken_type: Bearer\n'
    # The reviewer's corpus of everyday transcript text; "|" splits long values so the file holds none whole.
    tr -d '|' <<'EOF'
commit 4f9c2a1e8b7d6c5f4e3d2c1b0a9f8e7d6c5b4a39
"integrity": "sha512-Q8jF1rKp|X3mVhL9n|T2wR6yB0|cZ4sD7gE|5aU1iO3p|H8jK2lM4|nN6oP9qR|1sT3uV5w|X7yZ9aB2|cD4eF6gH|8iJ0kL==",
checksum: 10c0/4f9c2a1e8b7d6c5f4e3d2c1b0a9f8e7d6c5b4a394f9c2a1e8b7d6c5f4e3d2c1b0a9f8e7d6c5b4a39
"uuid":"3f2b9c1e-8d7a-4b6c-9e5f-1a2b3c4d5e6f","parentUuid":"7a8b9c0d-1e2f-4a3b-8c5d-6e7f8a9b0c1d"
API_KEY=
API_KEY=sk-your-key-here
OPENAI_API_KEY=<your key>
DATABASE_URL=postgres://user:pass@localhost:5432/app
SECRET_KEY_BASE=test_secret_key_base_for_ci_only_2024
JWT_SECRET=dev-jwt-secret-change-me
token: ${{ secrets.GITHUB_TOKEN }}
password: ${DB_PASSWORD}
const token = await getToken(req, secret2);
max_tokens: 4096
input_tokens: 1234, output_tokens: 567, cache_read_input_tokens: 89012
npm_config_cache=/Users/u/.npm npm_package_version=1.2.3 npm_lifecycle_event=test
MSG.payloadTypeForFrontendRendering123456789012345678
STRIPE_KEY=sk_live_...   # docs say use sk_live_ in production
use xoxb- tokens for bots and xoxp- for users
arn:aws:iam::123456789012:role/MyRoleNameAKIAWHATEVER
SomethingAKIAIOSFODNN7EXAMPLEX
cursor: eyJwYWdl|IjoyLCJs|aW1pdCI6|NTB9abc1|23
nextPageToken: CiAKGjBp|NDd2Nmp2|Zml2cXRw|YjBpOXA2|MDJiMjEy|MDAQAA
pageToken=CiAKGjBp|NDd2Nmp2|Zml2cXRw|YjBpOXA2|MDJiMjEy|MDAQAA
sync_token: s1234567|890abcde|fghijk
continuationToken: a1b2c3d4|e5f6g7h8|i9j0k1l2
secretName: tls-secret-prod
const ACCESS_TOKEN_EXPIRY_SECONDS=3600
tokenizer: meta-llama/Llama-3.1-8B-Instruct
TOKEN_LIMIT_PER_REQUEST_2024=8192
image: ghcr.io/org/app@sha256:9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08
TOKEN_IMAGE=ghcr.io/org/app@sha256:9f86d0818|84c7d659a|2feaa0c55|ad015a3bf|4f1b2b0b8|22cd15d6c|15b0f00a08
api_key: process.env.OPENAI_API_KEY
private_key: "-----BEGIN PRIVATE| KEY-----\nMIIEvQIB|ADANBgkq|hkiG9w0B|AQEFAASC|BKcwggSj|AgEAAoIB|AQC7\n-----END PRIVATE KEY-----"
SECRET_FILE=/run/secrets/db_password_v2
"session_id":"019a2b3c-4d5e-7f60-8192-a3b4c5d6e7f8"
toolu_01AbCdEfGhIjKlMnOpQrStUv
EOF
  } > "$f"
  chk; [ "$(field status)" = PASS ]
  # What must count: a token, and a secret `openssl rand -hex 32` made (64 hex digits under a secret's name).
  printf 'gh%s\n' "p_$B36" >> "$f"; printf 'secret_key_base = "%s%s"\n' 3c9e1f7a5b2d8e4c6a0f9b3d7e1c5a8f 2b6d0e4a9c3f7b1d5e8a2c6f0b4d9e3a >> "$f"
  fresh; [ "$(field status)" = FAIL ]; [[ "$(field evidence)" == "2 value(s) "* ]]
}
@test "BL-SE-10 only compressed sessions, which macOS can't open → NA saying so, never a PASS for files it never read" {
  rm -rf "$HOME/.claude"; d="$HOME/.codex/sessions/2026/11/03"; mkdir -p "$d"; echo x > "$d/rollout-a.jsonl.zst"
  chk; [ "$(field status)" = NA ]; [[ "$(field note)" == *"1 compressed Codex session(s), which macOS's own tools can't open"* ]]
}
@test "BL-SE-10 a transcript or folder that can't be read → ERROR naming the folder; a secret elsewhere still FAILs" {
  [ "$(id -u)" -ne 0 ] || skip "root reads everything"
  echo '{}' > "$T1"; chmod 000 "$T1"
  chk; chmod 600 "$T1"
  [ "$(field status)" = ERROR ]; [[ "$(field note)" == *"Could not read 1 file(s) or folder(s) in: ~/.claude/projects."* ]]
  mkdir -p "$P/locked"; chmod 000 "$P/locked"; line "$T1"
  fresh; chmod 700 "$P/locked"
  [ "$(field status)" = FAIL ]; [[ "$(field note)" == *"Could not read 1 file(s) or folder(s) in: ~/.claude/projects."* ]]
}
@test "BL-SE-10 never reads a private transcript folder, in any spelling: a note says one was excluded, and ERROR when it was the only one" {
  line "$T1"; printf '%s\n' "$HOME/.claude" > "$FORTKEEP_PRIVATE_PATHS"
  chk; [ "$(field status)" = ERROR ]; [ "$(field note)" = "a private folder was excluded" ]; [[ "$output" != *.claude* ]]
  line "$HOME/.codex/sessions/rollout-a.jsonl"; : > "$HOME/.codex/sessions/rollout-a.jsonl"
  fresh; [ "$(field status)" = PASS ]; [[ "$(field note)" == *"(a private folder was excluded)"* ]]; [[ "$output" != *.claude* ]]
  # Inside a transcript folder: listed as the home folder is spelled (the folder is walked by its physical path), in
  # capitals, or with its accent decomposed (NFD) on disk while the list holds it composed (NFC).
  nfc="$(printf 'caf\303\251')"; nfd="$(printf 'cafe\314\201')"
  for hidden in hidden "$nfd"; do
    rm -rf "$P"; line "$P/$hidden/$U2.jsonl"; line "$T1"
    for entry in "$P/hidden" "$(printf '%s' "$P/HIDDEN")" "$P/$nfc"; do
      printf '%s\n' "$entry" > "$FORTKEEP_PRIVATE_PATHS"
      case "$hidden:$entry" in hidden:*"$nfc"|"$nfd":*idden|"$nfd":*IDDEN) continue ;; esac
      fresh; [ "$(field status)" = FAIL ]; [[ "$(field evidence)" == "3 value(s) "* ]]; [[ "$(field note)" == *"(a private folder was excluded)"* ]]
      [[ "$output" != *idden* ]]
      old "$P/$hidden/$U2.jsonl" "$T1"; cp "$P/$hidden/$U2.jsonl" "$BATS_TEST_TMPDIR/kept"
      scrub apply; cmp -s "$P/$hidden/$U2.jsonl" "$BATS_TEST_TMPDIR/kept"
      rm "$T1"; line "$T1"
    done
  done
  # A clean store beside a private folder that only the per-file check catches (NFD on disk): PASS, saying one was
  # excluded, never that the time ran out.
  rm -rf "$P"; line "$P/$nfd/$U2.jsonl"; mkdir -p "$P/app"; echo '{}' > "$T1"; printf '%s\n' "$P/$nfc" > "$FORTKEEP_PRIVATE_PATHS"
  fresh; [ "$(field status)" = PASS ]; [[ "$(field note)" == *"(a private folder was excluded)"* ]]; [[ "$output" != *"time ran out"* ]]
  old "$P/$nfd/$U2.jsonl"; scrub apply; [[ "$output" != *"not reached in time"* ]]
}
@test "BL-SE-10 a stored scan is reused with its age; new rules, private folders or transcript folders, or a weekly run, scan again" {
  echo '{}' > "$T1"; S="$HOME/.config/fortkeep/transcript-scan.json"
  short; [ "$(field status)" = PASS ]; [ "$(jq -r .status "$S")" = PASS ]; [ "$(stat -f %Lp "$S")" = 600 ]
  line "$T1"
  short; [ "$(field status)" = PASS ]; [[ "$(field evidence)" == *"(scanned 0 day(s) ago)" ]]
  chk; [[ "$(field evidence)" == *"(scanned 0 day(s) ago)" ]]  # a check typed in the Terminal app reuses it too
  jq '.rules = "older rules"' "$S" > "$BATS_TEST_TMPDIR/s"; mv "$BATS_TEST_TMPDIR/s" "$S"
  short; [ "$(field status)" = FAIL ]
  echo '{}' > "$T1"
  FORTKEEP_WEEKLY_RUN=1 short; [ "$(field status)" = PASS ]; [[ "$(field evidence)" != *"ago)" ]]
  # Another config folder the person's agent uses, which the weekly job didn't see.
  line "$HOME/.claude-work/projects/app/$U2.jsonl"
  CLAUDE_CONFIG_DIR="$HOME/.claude-work" short; [ "$(field status)" = FAIL ]
  # A new Claude Desktop task adds a session folder: not a reason to read everything again.
  mkdir -p "$HOME/Library/Application Support/Claude/local-agent-mode-sessions/a1/b2/local_c3/.claude/projects"
  CLAUDE_CONFIG_DIR="$HOME/.claude-work" short; [ "$(field status)" = FAIL ]  # Claude Desktop itself is new here
  mkdir -p "$HOME/Library/Application Support/Claude/local-agent-mode-sessions/a1/b2/local_c4/.claude/projects"
  CLAUDE_CONFIG_DIR="$HOME/.claude-work" short; [[ "$(field evidence)" == *"(scanned 0 day(s) ago)" ]]
  # A folder made private since is never named again by a stored result.
  printf '%s\n' "$HOME/.claude-work" > "$FORTKEEP_PRIVATE_PATHS"
  CLAUDE_CONFIG_DIR="$HOME/.claude-work" short; [ "$(field status)" = PASS ]; [[ "$output" != *claude-work* ]]
  # A stored time that isn't a plain whole number, or two results in one file: scanned again, nothing on stderr.
  for bad in '{"status":"FAIL","evidence":"x","note":"","time":1e300,"rules":"k"}' '{"status":"PASS"} {"status":"PASS"}'; do
    k="$(jq -r .rules "$S")"; printf '%s\n' "$bad" | sed "s/\"k\"/\"$k\"/" > "$S"
    run --separate-stderr env PATH="/usr/bin:/bin:/usr/sbin:/sbin" CLAUDE_CONFIG_DIR="$HOME/.claude-work" /bin/bash "$REPO/checks/macos/BL-SE-10.sh"
    [ "$(field status)" = PASS ]; [ -z "$stderr" ]; [[ "$(field evidence)" != *"ago)" ]]
  done
}
@test "BL-SE-10 a scan the time cut short → ERROR; a scanner that timed out → ERROR; a stored ERROR is finished by a Terminal run" {
  X="$BATS_TEST_TMPDIR/x"; mkdir -p "$X/fixes/files"; cp -R "$REPO/checks" "$X/"; : > "$X/fixes/files/transcript-scrub.pl"
  scanner() { printf '#!/bin/bash\n[ "$1" = roots ] && { echo "~/.claude/projects"; exit 0; }\n%s\n' "$1" > "$X/fixes/files/transcript-scrub.sh"; chmod +x "$X/fixes/files/transcript-scrub.sh"; }
  run_x() { run env FORTKEEP_REPO="$X" PATH="/usr/bin:/bin:/usr/sbin:/sbin" "$@" /bin/bash "$X/checks/macos/BL-SE-10.sh"; }
  # Reads 3 of 10 files until the time allows all of them (the file "all").
  scanner 'n=3; [ ! -e "$BATS_TEST_TMPDIR/all" ] || n=10; printf "STORE\t~/.claude/projects\t0\t0\t%d\t0\t0\nDONE\t%d\t10\n" $n $n'
  run_x; [ "$(field status)" = ERROR ]; [ "$(field evidence)" = "Read 3 of 10 transcript file(s), none holds a secret so far" ]
  [[ "$(field note)" == *"type fortkeep check in the Terminal app"* ]]
  touch "$BATS_TEST_TMPDIR/all"
  run_x; [[ "$(field evidence)" == *"(scanned 0 day(s) ago)" ]]
  run_x FORTKEEP_LONG_RUN=1; [ "$(field status)" = PASS ]
  scanner 'exit 142'
  run_x FORTKEEP_WEEKLY_RUN=1; [ "$(field status)" = ERROR ]; [[ "$(field evidence)" == "The transcript scan timed out"* ]]
}

@test "transcript-scrub apply redacts every kind, keeps the rest of each line and valid JSON, and a count then finds 0" {
  f="$T1"; line "$f"; echo '{"type":"user","content":"nothing here"}' >> "$f"
  body="$(printf 'MIIEvQIBADANBgkqhkiG9w0BAQEFAASCBKcwggSjAgEAAoIBAQC7%.0s' 1 2 3)"
  jq -cn --arg b "$body" --arg t "$KV.$KV" --arg v "$KV" '{type: "assistant", content: ("-----BEGIN " + "PRIVATE KEY-----\n" + $b + "\n-----END PRIVATE KEY-----"),
    headers: {Authorization: ("Bearer " + $t)}, nested: ({inner: ("SECRET=\"" + $v + "\"")} | tojson)}' >> "$f"
  chmod 640 "$f"; old "$f"; before="$(stat -f '%Lp %m' "$f")"
  scrub apply; [ "$status" -eq 0 ]
  [ "${lines[${#lines[@]}-1]}" = "Redacted 6 value(s) in 1 transcript file(s): 2 GitHub token(s), 1 bearer token(s), 1 private key(s), 1 value(s) named like API_KEY, 1 value(s) named like SECRET." ]
  [ "$(jq -r 'select(.type == "tool_result") | .content' "$f")" = $'GITHUB_TOKEN=[REDACTED]\nAPI_KEY="[REDACTED]"\n[REDACTED] end' ]
  [ "$(jq -r 'select(.type == "assistant") | .content' "$f")" = "-----BEGIN ""PRIVATE KEY-----[REDACTED]-----END ""PRIVATE KEY-----" ]
  [ "$(jq -r 'select(.type == "assistant") | .headers.Authorization' "$f")" = "Bearer [REDACTED]" ]
  [ "$(jq -r 'select(.type == "assistant") | .nested | fromjson | .inner' "$f")" = 'SECRET="[REDACTED]"' ]
  [ "$(jq -r 'select(.type == "user") | .content' "$f")" = "nothing here" ]
  [ "$(stat -f '%Lp %m' "$f")" = "$before" ]
  [ -z "$(find "$P" -name '.*fortkeep-*')" ]
  scrub count; [[ "$output" == *$'STORE\t~/.claude/projects\t0\t0\t1\t'* ]]
}
@test "transcript-scrub apply leaves a file a session may be using, written to in the last 10 minutes or held open, and says how many" {
  line "$P/app/$U2.jsonl"; line "$T1"; old "$T1"
  exec 5>>"$T1"  # an idle session keeps its transcript open (bats keeps 3 and 4)
  scrub apply; exec 5>&-
  [ "$status" -eq 0 ]; grep -qF "$GH" "$P/app/$U2.jsonl"; grep -qF "$GH" "$T1"
  [[ "$output" == *"Redacted 0 value(s) in 0 transcript file(s); left 2 file(s) a session may be using."* ]]
}
@test "transcript-scrub apply keeps a transcript a session replaced while it was being rewritten" {
  line "$T1"; /usr/bin/perl -e 'print qq({"type":"user","content":"filler $_ ) . ("z" x 200) . qq("}\n) for 1 .. 150000' >> "$T1"; old "$T1"
  echo '{"type":"user","content":"written meanwhile"}' > "$BATS_TEST_TMPDIR/new"
  # Replaces it once the rewrite has begun; the leading dot hides the temporary file from a plain ls.
  ( until ls -a "$P/app/" | grep -q fortkeep-; do sleep 0.01; done; mv "$BATS_TEST_TMPDIR/new" "$T1" ) & w=$!
  scrub apply; wait "$w"
  [ "$(jq -r .content "$T1")" = "written meanwhile" ]; [[ "$output" == *"left 1 file(s) a session may be using"* ]]
}
@test "transcript-scrub apply never touches a file with other hard links, the credential stores, or anything past a symlink" {
  line "$T1"; ln "$T1" "$BATS_TEST_TMPDIR/second-link"
  mkdir -p "$HOME/.codex/sessions"; line "$HOME/.codex/sessions/rollout-a.jsonl"
  for c in "$HOME/.codex/auth.json" "$HOME/.claude/.credentials.json" "$HOME/.codex/sessions/auth.json"; do printf '{"token":"%s"}\n' "$GH" > "$c"; done
  mkdir -p "$BATS_TEST_TMPDIR/elsewhere"; line "$BATS_TEST_TMPDIR/elsewhere/$U2.jsonl"; ln -s "$BATS_TEST_TMPDIR/elsewhere" "$P/linked"
  find "$HOME" "$BATS_TEST_TMPDIR/elsewhere" -type f -exec touch -t 202001010000 {} +
  scrub apply; [ "$status" -eq 0 ]
  grep -qF "$GH" "$T1"; [[ "$output" == *"left 1 file(s) with other hard links, which would keep the secrets"* ]]
  ! grep -qF "$GH" "$HOME/.codex/sessions/rollout-a.jsonl"
  for c in "$HOME/.codex/auth.json" "$HOME/.claude/.credentials.json" "$HOME/.codex/sessions/auth.json" "$BATS_TEST_TMPDIR/elsewhere/$U2.jsonl"; do grep -qF "$GH" "$c"; done
}
@test "transcript-scrub apply removes the temporary files of a run that was killed, and only those; a count removes nothing" {
  dead="$(/bin/sh -c 'echo $$')"  # a process that has ended
  t="$P/app/.$U1.jsonl.fortkeep-$dead"; live="$P/app/.$U2.jsonl.fortkeep-$$"; other="$P/app/.notes.fortkeep-x"; mkdir -p "$P/app/docs"; alike="$P/app/docs/.plan.md.fortkeep-$dead"
  echo '{}' > "$t"; echo '{}' > "$live"; echo '{}' > "$other"; echo '{}' > "$alike"
  scrub count; [ -e "$t" ]
  scrub apply; [ ! -e "$t" ]; [ -e "$live" ]; [ -e "$other" ]; [ -e "$alike" ]
}
@test "transcript-scrub reads bytes as they are, whatever perl's environment says" {
  printf '{"b":"x\377 %s"}\n' "$GH" > "$T1"; old "$T1"
  printf '{"b":"x\377 [REDACTED]"}\n' > "$BATS_TEST_TMPDIR/want"
  printf '\001claude\0F\0%s\0%s\0' "$P" "$T1" > "$BATS_TEST_TMPDIR/in"
  PERL5OPT='-Mopen=IO,:encoding(UTF-8)' /usr/bin/perl "$REPO/fixes/files/transcript-scrub.pl" apply 0 < "$BATS_TEST_TMPDIR/in" > /dev/null 2>&1
  cmp "$T1" "$BATS_TEST_TMPDIR/want"
}
@test "transcript-scrub.pl reads a line of hundreds of KB in linear time" {
  # Runs of names, separators and token prefixes: a pattern that backtracks over a run took minutes on such a line.
  /usr/bin/perl -e 'print "TOKEN_A=" x 30000, "q" x 200000, " ", "Token" x 40000, " ", "Xglpat-" x 30000, " ", ("Xxo" . "xb-5820193746-5820193746") x 10000, " ", "sk-" x 30000, "token= " x 30000, "AKIA" x 20000, " ", "-----BEGIN PRIVATE KEY-----" x 10000, "Authorization: Bearer " x 10000, " $ARGV[0]\n"' "$GH" > "$T1"
  printf '\001claude\0F\0%s\0%s\0' "$P" "$T1" > "$BATS_TEST_TMPDIR/in"
  start=$(date +%s)
  run /usr/bin/perl -e 'alarm 30; exec @ARGV' /usr/bin/perl "$REPO/fixes/files/transcript-scrub.pl" count 0 < "$BATS_TEST_TMPDIR/in"
  [ $(( $(date +%s) - start )) -lt 10 ]
  [ "${lines[0]}" = $'STORE\tF\t1\t1\t1\t0\t0' ]
}
@test "transcript-scrub.pl doesn't count a transcript gone by the time it is read as one it ran out of time for" {
  printf '\001claude\0F\0%s\0%s\0' "$P" "$T1" > "$BATS_TEST_TMPDIR/in"
  run /usr/bin/perl "$REPO/fixes/files/transcript-scrub.pl" apply 0 < "$BATS_TEST_TMPDIR/in"
  [[ "$output" == *$'DONE\t0\t0'* ]]; [[ "$output" != *"not reached in time"* ]]
}
