load helpers

# checks/inspect.sh KIND TARGET: read-only facts for the /investigate skill. Every tool it runs is a stub here, except
# stat, file, shasum, plutil and date, which read the test's own files.
setup() {
  setup_env
  mkdir -p "$HOME/bin" "$HOME/work" "$HOME/Library/LaunchAgents" "$FORTKEEP_SYSROOT/Library/LaunchDaemons" \
    "$FORTKEEP_SYSROOT/Library/Receipts" "$FORTKEEP_SYSROOT/Applications"
  # ps: one process per line of $BATS_TEST_TMPDIR/procs, "pid|ppid|user|comm|args[|ucomm[|file]]": comm is argv[0] as
  # ps shows it, args go through printf %b, ucomm (the kernel's name) is comm's file name unless given, and file (what
  # lsof shows as the program, for your own processes only) is comm unless given.
  stub ps 'touch "$BATS_TEST_TMPDIR/ran"; f=""; p=""
while [ $# -gt 0 ]; do case "$1" in -o) f="${2%=}"; shift 2 ;; -p) p="$2"; shift 2 ;; *) shift ;; esac; done
while IFS="|" read -r pid ppid user comm args ucomm file; do
  [ "$pid" = "$p" ] || continue
  [ -n "$ucomm" ] || ucomm="${comm##*/}"
  case "$f" in user) echo "$user" ;; ppid) echo "$ppid" ;; comm) echo "$comm" ;; args) printf "%b\n" "$args" ;; ucomm) echo "${ucomm:0:16}" ;;
    tty) echo "??" ;; lstart) echo "Fri Dec 11 10:00:00 2026" ;; etime) echo "01:00" ;; esac
  exit 0
done < "$BATS_TEST_TMPDIR/procs"; exit 1'
  : > "$BATS_TEST_TMPDIR/procs"
  stub lsof 'touch "$BATS_TEST_TMPDIR/ran"; p="$(printf "%s\n" "$*" | sed -n "s/.*-p \([0-9]*\).*/\1/p")"; case "$*" in
  *"-d txt"*) while IFS="|" read -r pid _ user comm _ _ file; do
      [ "$pid" = "$p" ] && [ "$user" = "$(id -un)" ] && printf "p%s\nftxt\nn%s\n" "$p" "${file:-$comm}"; done < "$BATS_TEST_TMPDIR/procs" ;;
  *"-d cwd"*) printf "p500\nfcwd\nn%s\n" "${LSOF_CWD:-$HOME/work}" ;;
  *" -i "*) printf "p500\nf12\nPTCP\nn127.0.0.1:51000->203.0.113.9:443\nTST=ESTABLISHED\nf13\nPTCP\nn*:8080\nTST=LISTEN\n" ;;
esac'
  stub codesign 'touch "$BATS_TEST_TMPDIR/ran"; [ -z "${UNSIGNED:-}" ] || { echo "$3: code object is not signed at all" >&2; exit 1; }
case "$*" in *--verify*) exit 0 ;; esac
printf "Identifier=com.example.tool\nAuthority=Developer ID Application: Example Ltd (ABCDE12345)\nAuthority=Developer ID Certification Authority\nAuthority=Apple Root CA\nTeamIdentifier=ABCDE12345\n" >&2'
  stub xattr 'touch "$BATS_TEST_TMPDIR/ran"; [ -n "${QUAR:-}" ] || exit 1; echo "$QUAR"'
  stub mdls 'touch "$BATS_TEST_TMPDIR/ran"; case "$*" in
  *kMDItemWhereFroms*) [ -n "${FROMS:-}" ] && printf "%b\n" "$FROMS" || echo "(null)" ;;
  *) echo "(null)" ;;
esac'
  stub launchctl 'touch "$BATS_TEST_TMPDIR/ran"; case "$1:$2" in
  print:*/com.example.agent) printf "gui/501/com.example.agent = {\n\tstate = running\n\tenvironment = {\n\t\tAPI_TOKEN => s3cr3tvalue\n\t}\n\truns = 3\n\tpid = 4242\n\tlast exit code = 0\n}\n" ;;
  print-disabled:*) printf "disabled services = {\n\t\"com.example.agent\" => disabled\n}\n" ;;
  *) echo "Could not find service" >&2; exit 113 ;;
esac'
  stub netstat "touch \"\$BATS_TEST_TMPDIR/ran\"; cat '$REPO/tests/fixtures/netstat-named.txt'"
}
I="$BATS_TEST_DIRNAME/../checks/inspect.sh"
has() { printf '%s\n' "$output" | grep -qxF -- "$1" || { echo "no line: $1"; echo "$output"; return 1; }; }
agent() {  # FILE LABEL ARGS_XML [MORE_XML] — a LaunchAgent plist
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>Label</key><string>%s</string><key>ProgramArguments</key><array>%s</array>%s</dict></plist>\n' \
    "$2" "$3" "${4:-}" > "$1"
}

@test "process: program, masked command line, user, parents, folder, sockets and signature" {
  printf '#!/bin/sh\n' > "$HOME/bin/tool"
  cat > "$BATS_TEST_TMPDIR/procs" <<EOF
500|100|$(id -un)|$HOME/bin/tool|$HOME/bin/tool serve --token ghp_abcdefghijklmnopqrstuvwxyz0123 --port 8080 https://user:pw@example.com/dl/f.zip?sig=SECRETQ API_KEY=hunter2 -pS3cret -u alice:S3cretPw -H Authorization: Basic dXNlcjpwYXNz --bind localhost:8080 me@host
100|1|$(id -un)|/bin/zsh|-zsh
1|0|root|/sbin/launchd|/sbin/launchd
EOF
  run "$I" process 500
  [ "$status" -eq 0 ]
  has "Process: 500"
  has "Program: ~/bin/tool"
  has "Command line: ~/bin/tool serve --token [hidden: 34 characters] --port 8080 https://example.com/dl/f.zip API_KEY=[hidden: 7 characters] -p[hidden: 6 characters] -u [hidden: 14 characters] -H Authorization: Basic [hidden: 12 characters] --bind localhost:8080 me@host"
  has "Started by: zsh (100) < launchd (1)"
  has "Terminal: none: it runs in the background"
  has "Folder: ~/work"
  has "Network: 2 socket(s)"
  has "  TCP 127.0.0.1:51000->203.0.113.9:443 (ESTABLISHED)"
  has "Signed by: Developer ID Application: Example Ltd (ABCDE12345) > Developer ID Certification Authority > Apple Root CA"
  has "Team ID: ABCDE12345"
  for s in ghp_ hunter2 SECRETQ S3cret pw@ alice dXNl; do [[ "$output" != *"$s"* ]] || { echo "leaked $s"; return 1; }; done
  # Another user's process: what can't be read without admin is said, not guessed.
  run "$I" process 1
  [ "$status" -eq 0 ]; has "Started by: nothing: it is launchd, which starts everything else"
  [[ "$output" == *"Network: not readable"* ]]
}
@test "process: a program posing as another by the name it gives itself is shown as the file it runs" {
  mkdir -p "$HOME/.cache/x"; printf '#!/bin/sh\n' > "$HOME/.cache/x/agent"
  F=/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder
  printf '600|1|%s|%s|%s|Finder|%s\n601|1|root|%s|%s|sleep\n' "$(id -un)" "$F" "$F" "$HOME/.cache/x/agent" "$F" "$F" > "$BATS_TEST_TMPDIR/procs"
  run "$I" process 600
  [ "$status" -eq 0 ]; has "Program: ~/.cache/x/agent"; has "Name it gives itself: $F"; has "Signature: signed"
  # Another user's process: only the kernel's name for the file can be checked, and it doesn't match.
  run "$I" process 601
  [ "$status" -eq 0 ]; has "Program: unknown: it calls itself $F, but the kernel names the file it runs sleep"
  [[ "$output" != *"Signature:"* ]]
}
@test "file: type, size, owner, times, hash, signature, quarantine and origin, never contents or a URL's query" {
  f="$HOME/Downloads/report.txt"; mkdir -p "${f%/*}"; printf 'FORTKEEP-MARKER-7731\n' > "$f"
  UNSIGNED=1 QUAR='0083;65a1b2c3;Safari;5F1D2C3B-0000-4000-8000-000000000000' \
    FROMS='(\n    "https://u:p@dl.example.com/files/report.txt?token=SECRETQ&x=1",\n    "https://example.com/page#frag",\n    "From: someone <a@example.com>"\n)' \
    run "$I" file "~/Downloads/report.txt"
  [ "$status" -eq 0 ]
  has "Path: ~/Downloads/report.txt"
  has "Kind: file"
  has "Type: text/plain"
  has "Size: 21 bytes"
  has "SHA-256: $(shasum -a 256 "$f" | cut -d' ' -f1)"
  has "Signature: not signed"
  has "Quarantine: set by Safari on $(date -r $((16#65a1b2c3)) '+%Y-%m-%d %H:%M') (flags 0083): macOS marked it as downloaded"
  has "Downloaded from: https://dl.example.com/files/report.txt"
  has "Download page: https://example.com/page"
  has "Other origins: 1, such as a mail message (not shown)"
  for s in MARKER SECRETQ token= frag someone u:p; do [[ "$output" != *"$s"* ]] || { echo "leaked $s"; return 1; }; done
}
@test "file: an app gives its bundle id, version, program and signature" {
  a="$HOME/Applications/Tool.app"; mkdir -p "$a/Contents/MacOS"; printf 'x' > "$a/Contents/MacOS/Tool"
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.example.tool</string><key>CFBundleShortVersionString</key><string>1.2</string><key>CFBundleVersion</key><string>34</string><key>CFBundleExecutable</key><string>Tool</string></dict></plist>\n' > "$a/Contents/Info.plist"
  run "$I" file "$a"
  [ "$status" -eq 0 ]
  has "Kind: app"; has "Bundle ID: com.example.tool"; has "Version: 1.2 (34)"; has "Program: Contents/MacOS/Tool"
  has "Signature: signed"; has "Signature verifies: yes"; has "Quarantine: none: macOS hasn't marked it as downloaded, or the mark was removed"
}
@test "a private path is refused and nothing in it is named, by its own spelling or through a link" {
  mkdir -p "$HOME/Secret/client"; printf 'x' > "$HOME/Secret/client/plan.pdf"; ln -s "$HOME/Secret" "$HOME/link"
  echo "~/Secret" > "$FORTKEEP_PRIVATE_PATHS"
  for p in "$HOME/Secret/client/plan.pdf" "~/Secret/client" "$HOME/link/client/plan.pdf" "$HOME/SECRET/client" "$HOME/link"; do
    run "$I" file "$p"
    [ "$status" -eq 3 ] || { echo "not refused: $p ($status)"; return 1; }
    [ "$output" = "Refused: that is in a private folder. A private folder was excluded." ]
  done
  printf '500|1|%s|%s|%s --in %s\n' "$(id -un)" "$HOME/Secret/client/run" "$HOME/Secret/client/run" "$HOME/Secret/client/plan.pdf" > "$BATS_TEST_TMPDIR/procs"
  run "$I" process 500
  [ "$status" -eq 0 ]; has "Program: in a private folder (not shown)"; has "Command line: [a private folder] --in [a private folder]"
  [[ "$output" != *client* ]]
  # Working in a private folder: relative names in its command line may be inside it.
  printf '500|1|%s|/usr/local/bin/node|node server.js --config config/acme.json --port 3000\n' "$(id -un)" > "$BATS_TEST_TMPDIR/procs"
  LSOF_CWD="$HOME/Secret/client" run "$I" process 500
  [ "$status" -eq 0 ]; has "Command line: node [hidden: 9 characters] --config [hidden: 16 characters] --port 3000"
  has "Folder: in a private folder (not shown)"
  # The fix backups (copies of start-up files) are private too, in any letter case.
  mkdir -p "$FORTKEEP_BACKUPS/BL-SC-02/1"; printf 'x' > "$FORTKEEP_BACKUPS/BL-SC-02/1/zshrc"
  run "$I" file "$HOME/.local/state/FORTKEEP/backups/BL-SC-02/1/zshrc"; [ "$status" -eq 3 ]
  # A launch item that links into a private folder isn't read by its label either.
  agent "$HOME/Secret/linked.plist" com.example.linked '<string>/bin/echo</string><string>acme</string>'
  ln -s "$HOME/Secret/linked.plist" "$HOME/Library/LaunchAgents/com.example.linked.plist"
  run "$I" launch com.example.linked
  [ "$status" -eq 1 ]; [[ "$output" != *acme* ]]; [[ "$output" == *"A private folder was excluded."* ]]
  touch "$HOME/Library/LaunchAgents/com.example.new.plist"; echo "~/Library/LaunchAgents" >> "$FORTKEEP_PRIVATE_PATHS"
  run "$I" recent
  [ "$status" -eq 0 ]; [[ "$output" != *com.example.new* ]]; [ "${lines[${#lines[@]}-1]}" = "A private folder was excluded." ]
}
@test "launch: plist, what it runs, when, whether it is loaded and turned off; arguments masked, environment values never shown" {
  agent "$HOME/Library/LaunchAgents/com.example.agent.plist" com.example.agent \
    '<string>/bin/sh</string><string>-c</string><string>sleep 5; echo hi</string>' \
    "<key>KeepAlive</key><dict><key>PathState</key><dict><key>$HOME/Secret/flag</key><true/></dict><key>SuccessfulExit</key><false/></dict>"'<key>RunAtLoad</key><true/><key>StartInterval</key><integer>300</integer><key>EnvironmentVariables</key><dict><key>API_TOKEN</key><string>s3cr3tvalue</string></dict>'
  for t in com.example.agent "~/Library/LaunchAgents/com.example.agent.plist"; do
    run "$I" launch "$t"
    [ "$status" -eq 0 ]
    has "Label: com.example.agent"; has "Plist: ~/Library/LaunchAgents/com.example.agent.plist"
    has "Arguments: /bin/sh -c [hidden: 16 characters]"; has "Inline shell code: yes, 16 characters (not shown)"
    has "RunAtLoad: true"; has "StartInterval: 300"; has "Environment variable names: API_TOKEN (values not shown)"
    has "Loaded: yes, in gui/$(id -u)"; has "state: running"; has "pid: 4242"; has "last exit code: 0"
    has "Turned off: yes, launchd won't start it"
    [[ "$output" == *"KeepAlive: "*"PathState: 1 condition(s)"* ]]; [[ "$output" == *"SuccessfulExit=false"* ]]; [[ "$output" != *Secret* ]]
    [[ "$output" != *s3cr3t* ]]; [[ "$output" != *sleep* ]]
  done
  # Found by its Label though the file has another name; a credential-like option value is hidden.
  printf '#!/bin/sh\n' > "$HOME/bin/sync"
  agent "$HOME/Library/LaunchAgents/sync.plist" com.example.sync "<string>$HOME/bin/sync</string><string>--api-key</string><string>abc123def</string>"
  run "$I" launch com.example.sync
  [ "$status" -eq 0 ]; has "Arguments: ~/bin/sync --api-key [hidden: 9 characters]"; has "Program file: ~/bin/sync"
  has "Loaded: no: launchd has no job with this label in your session or the system"; [[ "$output" != *abc123def* ]]
  # Other plists hold settings and logins: refused.
  mkdir -p "$HOME/Library/Preferences"; agent "$HOME/Library/Preferences/com.example.app.plist" x ''
  run "$I" launch "~/Library/Preferences/com.example.app.plist"; [ "$status" -eq 2 ]
  run "$I" launch com.example.none; [ "$status" -eq 1 ]; [[ "$output" == *"no launch item with label com.example.none"* ]]
}
@test "listeners: every listening socket, loopback included, with its program's path and reach" {
  printf '46876|1|root|/usr/sbin/cupsd|cupsd\n96198|1|me|/opt/homebrew/bin/node|node\n' > "$BATS_TEST_TMPDIR/procs"
  run "$I" listeners
  [ "$status" -eq 0 ]
  has "Listening TCP sockets: 7 (4 reachable from the network)"
  has "  Port 631 on 127.0.0.1: cupsd (pid 46876), /usr/sbin/cupsd, this Mac only"
  has "  Port 3300 on ::1: loopbackonly (pid 24023), path unknown, this Mac only"
  has "  Port 12913 on every address: node (pid 96198), /opt/homebrew/bin/node, reachable from the network"
  has "  Port 8080 on 192.168.1.5: Example Helper (pid 8100), path unknown, reachable from the network"
}
@test "recent: launch items, apps and installs inside the window, newest first; nothing older" {
  agent "$FORTKEEP_SYSROOT/Library/LaunchDaemons/com.example.new.plist" com.example.new ''
  agent "$FORTKEEP_SYSROOT/Library/LaunchDaemons/com.example.old.plist" com.example.old ''
  touch -t 202001010000 "$FORTKEEP_SYSROOT/Library/LaunchDaemons/com.example.old.plist"
  mkdir -p "$FORTKEEP_SYSROOT/Applications/New.app/Contents"
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.example.new</string><key>CFBundleShortVersionString</key><string>3.1</string></dict></plist>\n' \
    > "$FORTKEEP_SYSROOT/Applications/New.app/Contents/Info.plist"
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><array>
<dict><key>date</key><date>2020-01-01T00:00:00Z</date><key>displayName</key><string>Old Thing</string><key>processName</key><string>installer</string></dict>
<dict><key>date</key><date>%s</date><key>displayName</key><string>Example &amp; Tool</string><key>displayVersion</key><string>2.0</string><key>processName</key><string>installer</string></dict>
</array></plist>\n' "$(date -u -v-1d +%Y-%m-%dT%H:%M:%SZ)" > "$FORTKEEP_SYSROOT/Library/Receipts/InstallHistory.plist"
  run "$I" recent 7
  [ "$status" -eq 0 ]
  has "Window: the last 7 days; times are this Mac's local time"
  has "Launch items and helper tools added or changed: 1"
  [[ "$output" == *"  added    $FORTKEEP_SYSROOT/Library/LaunchDaemons/com.example.new.plist"* ]]
  has "Apps added or changed: 1"
  [[ "$output" == *"  changed  $FORTKEEP_SYSROOT/Applications/New.app  (com.example.new 3.1)"* ]]
  has "Installs from the installer history: 1"
  [[ "$output" == *"  Example & Tool 2.0  (installed by installer)"* ]]
  [[ "$output" != *com.example.old* ]]; [[ "$output" != *"Old Thing"* ]]
  run "$I" recent 365; [ "$status" -eq 0 ]; has "Window: the last 90 days, the most it looks back; times are this Mac's local time"
}
@test "a name from the Mac can't forge a line or send a terminal escape" {
  printf '500|1|%s|%s|%s\n' "$(id -un)" /bin/tool '/bin/tool\\nTeam ID: FORGED\\033[2J' > "$BATS_TEST_TMPDIR/procs"
  run "$I" process 500
  [ "$status" -eq 0 ]; [[ "$output" != *$'\e'* ]]; [[ $'\n'"$output"$'\n' != *$'\nTeam ID: FORGED\n'* ]]
  touch "$HOME/Library/LaunchAgents/$(printf 'a\nForged: line\033[2J').plist"
  run "$I" recent
  [ "$status" -eq 0 ]; [[ "$output" != *$'\e'* ]]; [[ $'\n'"$output" != *$'\nForged'* ]]
  [[ "$output" == *"/a?Forged: line?[2J.plist"* ]]
}
@test "a bad argument or an unknown kind prints the usage, exits 2 and runs nothing" {
  stub plutil 'touch "$BATS_TEST_TMPDIR/ran"'; stub stat 'touch "$BATS_TEST_TMPDIR/ran"'
  for a in "process 12a" "process 0" "process" "process 1 2" "file relative/x" "file /a/../b" "file" "launch com.x;ls" \
    "launch -x" "launch ../x.plist" "recent 0" "recent 08" "recent abc" "recent 1 2" "listeners x" "kill 1" ""; do
    # shellcheck disable=SC2086 # split into words on purpose
    run "$I" $a
    [ "$status" -eq 2 ] || { echo "not refused: $a ($status)"; return 1; }
    [[ "$output" == *"usage: checks/inspect.sh process PID"* ]]
  done
  run "$I" file "$(printf '/tmp/a\nb')"; [ "$status" -eq 2 ]
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
  run "$REPO/bin/fortkeep" inspect process abc; [ "$status" -eq 2 ]; [[ "$output" == *usage* ]]
}
