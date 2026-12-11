load helpers

# checks/inspect.sh KIND TARGET: read-only facts for the /investigate skill. Every tool it runs is a stub here, except
# stat, file, plutil and date, which read the test's own files.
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
  # lsof: the program file (with its inode, or $LSOF_INODE) of your own processes, the folder, and the sockets, numeric
  # only when asked with -nP.
  stub lsof 'touch "$BATS_TEST_TMPDIR/ran"; p="$(printf "%s\n" "$*" | sed -n "s/.*-p \([0-9]*\).*/\1/p")"; case "$*" in
  *"-d txt"*) while IFS="|" read -r pid _ user comm _ _ file; do
      [ "$pid" = "$p" ] && [ "$user" = "$(id -un)" ] || continue
      f="${file:-$comm}"; printf "p%s\nftxt\ni%s\nn%s\n" "$p" "${LSOF_INODE:-$(/usr/bin/stat -f %i "$f" 2>/dev/null || echo 0)}" "$f"
    done < "$BATS_TEST_TMPDIR/procs" ;;
  *"-d cwd"*) printf "p500\nfcwd\nn%s\n" "${LSOF_CWD:-$HOME/work}" ;;
  *" -nP "*) printf "p500\nf12\nPTCP\nn127.0.0.1:51000->203.0.113.9:443\nTST=ESTABLISHED\nf13\nPTCP\nn*:8080\nTST=LISTEN\n" ;;
  *" -i "*) printf "p500\nf12\nPTCP\nnlocalhost:51000->example.net:https\nTST=ESTABLISHED\n" ;;
esac'
  # codesign: a Developer ID signature, none with $UNSIGNED, slow with $SLOW; each run leaves codesign-ran.
  stub codesign 'touch "$BATS_TEST_TMPDIR/ran" "$BATS_TEST_TMPDIR/codesign-ran"; [ -z "${SLOW:-}" ] || sleep 5
[ -z "${UNSIGNED:-}" ] || { echo "$3: code object is not signed at all" >&2; exit 1; }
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
REFUSED="Refused: that path is private (a private folder, or a fortkeep file the agent may not read)."
has() { printf '%s\n' "$output" | grep -qxF -- "$1" || { echo "no line: $1"; echo "$output"; return 1; }; }
hasnt() { local s; for s in "$@"; do [[ "$output" != *"$s"* ]] || { echo "shown: $s"; echo "$output"; return 1; }; done; }
agent() {  # FILE LABEL ARGS_XML [MORE_XML] — a LaunchAgent plist
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>Label</key><string>%s</string><key>ProgramArguments</key><array>%s</array>%s</dict></plist>\n' \
    "$2" "$3" "${4:-}" > "$1"
}
app() {  # BUNDLE EXECUTABLE — an app bundle with an Info.plist naming its program
  mkdir -p "$1/Contents/MacOS"
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.example.tool</string><key>CFBundleShortVersionString</key><string>1.2</string><key>CFBundleVersion</key><string>34</string><key>CFBundleExecutable</key><string>%s</string></dict></plist>\n' "$2" > "$1/Contents/Info.plist"
}
me() { id -un; }

@test "process: program, masked command line, user, parents, folder, sockets and signature" {
  printf '#!/bin/sh\n' > "$HOME/bin/tool"
  cat > "$BATS_TEST_TMPDIR/procs" <<EOF
500|100|$(me)|$HOME/bin/tool|$HOME/bin/tool serve --token ghp_abcdefghijklmnopqrstuvwxyz0123 --port 8080 https://user:pw@example.com/dl/f.zip?sig=SECRETQ API_KEY=hunter2 -pS3cret -u alice:S3cretPw -H Authorization: Basic dXNlcjpwYXNz --bind localhost:8080 me@host
100|1|$(me)|/bin/zsh|-zsh
1|0|root|/sbin/launchd|/sbin/launchd
EOF
  run "$I" process 500
  [ "$status" -eq 0 ]
  has "Process: 500"
  has "Program: ~/bin/tool"
  has "Command line: ~/bin/tool serve --token [hidden: 34 characters] --port 8080 https://example.com/dl/f.zip API_KEY=[hidden: 7 characters] -p[hidden: 6 characters] -u [hidden: 14 characters] -H Authorization: Basic [hidden: 12 characters] --bind localhost:8080 [hidden: 7 characters]"
  has "Started by: zsh (100) < launchd (1)"
  has "Terminal: none: it runs in the background"
  has "Folder: ~/work"
  has "Network: 2 socket(s)"
  has "  TCP 127.0.0.1:51000->203.0.113.9:443 (ESTABLISHED)"
  has "Signed by: Developer ID Application: Example Ltd (ABCDE12345) > Developer ID Certification Authority > Apple Root CA"
  has "Team ID: ABCDE12345"
  hasnt ghp_ hunter2 SECRETQ S3cret pw@ alice dXNl
  # Another account's process: what can't be read without admin is said, not guessed.
  run "$I" process 1
  [ "$status" -eq 0 ]; has "Started by: nothing: it is launchd, which starts everything else"
  [[ "$output" == *"Network: not readable"* ]]
}
@test "process: the program is the file it runs, confirmed only for your own processes, and signed only when confirmed" {
  mkdir -p "$HOME/.cache/x"; printf '#!/bin/sh\n' > "$HOME/.cache/x/agent"
  F=/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder
  printf '600|1|%s|%s|%s||%s\n601|1|root|%s|%s|Finder\n' "$(me)" "$F" "$F" "$HOME/.cache/x/agent" "$F" "$F" > "$BATS_TEST_TMPDIR/procs"
  run "$I" process 600
  [ "$status" -eq 0 ]; has "Program: ~/.cache/x/agent"; has "Name it gives itself: $F"; has "Signature: signed"
  # Another account's process naming itself after Finder, with a kernel name that matches: still not confirmed.
  run "$I" process 601
  [ "$status" -eq 0 ]
  has "Program: not confirmed: it runs as root, and without admin macOS's own tools can't show which file another account's process runs. It calls itself $F; the kernel names its file Finder (first 16 letters)"
  hasnt "Signature:" "Signed by"
  # The file at the path now isn't the one running: no signature is given for it.
  LSOF_INODE=1 run "$I" process 600
  [ "$status" -eq 0 ]; has "Program file: the file at that path now is not the one running (replaced or deleted since it started), so no signature is given for it"
  hasnt "Signature:"
}
@test "process: a shell or interpreter is named, its inline code hidden as one block, its script file given" {
  printf '700|1|%s|/bin/sh|/bin/sh -c sleep 120; echo fakepassphrase > /dev/null; MYSQL_ROOT=hunter true\n701|1|%s|/usr/bin/env|/usr/bin/env FOO=1 python3 -u %s/bin/job.py --fast\n' "$(me)" "$(me)" "$HOME" > "$BATS_TEST_TMPDIR/procs"
  run "$I" process 700
  [ "$status" -eq 0 ]
  has "Command line: /bin/sh -c [inline code: 8 words, not shown]"
  has "Interpreter: sh: its signature only says the interpreter is genuine, not what it runs"
  has "Inline code: 1 argument(s) (not shown): code the shell or interpreter runs"
  hasnt sleep fakepassphrase hunter
  run "$I" process 701
  [ "$status" -eq 0 ]
  has "Command line: /usr/bin/env FOO=1 python3 -u ~/bin/job.py --fast"
  has "Wrapper: env runs python3; its signature says nothing about that program"
  has "Interpreter: python3: its signature only says the interpreter is genuine, not what it runs"
  has "Script file: ~/bin/job.py; inspect it next"
}
@test "process: inline code is hidden whatever its spelling or wrapper; another program's -c is left alone" {
  cat > "$BATS_TEST_TMPDIR/procs" <<P
801|1|$(me)|/usr/bin/python3|/usr/bin/python3 -uc import os; os.system(fakesecretword)
802|1|$(me)|/opt/homebrew/bin/node|/opt/homebrew/bin/node -pe require(child_process).execSync(fakesecretword)
803|1|$(me)|/usr/bin/xargs|/usr/bin/xargs -n1 sh -c echo fakesecretword
804|1|$(me)|/bin/bash|/bin/bash --rcfile /tmp/rc -c echo fakesecretword
805|1|$(me)|/usr/bin/xargs|/usr/bin/xargs --weird sh -c echo fakesecretword
806|1|$(me)|/usr/bin/gcc|/usr/bin/gcc -c x.c
807|1|$(me)|/usr/bin/tar|/usr/bin/tar -c -f out.tar src
808|1|$(me)|/usr/bin/curl|/usr/bin/curl -c jar https://x.example/
809|1|$(me)|/bin/bash|/bin/bash --rcfile /tmp/rc /opt/x/job.sh
810|1|$(me)|/usr/bin/python3|/usr/bin/python3 -W -c fakesecretword
P
  run "$I" process 801; hasnt fakesecretword "Script file"; has "Command line: /usr/bin/python3 -uc [inline code: 3 words, not shown]"
  run "$I" process 802; hasnt fakesecretword "Script file"; has "Command line: /opt/homebrew/bin/node -pe [inline code: 1 words, not shown]"
  run "$I" process 803; hasnt fakesecretword; has "Command line: /usr/bin/xargs -n1 sh -c [inline code: 2 words, not shown]"
  has "Wrapper: xargs runs sh; its signature says nothing about that program"; has "Interpreter: sh: its signature only says the interpreter is genuine, not what it runs"
  run "$I" process 804; hasnt fakesecretword "Script file"; has "Command line: /bin/bash --rcfile /tmp/rc -c [inline code: 2 words, not shown]"
  run "$I" process 805; hasnt fakesecretword; has "Command line: /usr/bin/xargs --weird sh -c [inline code: 2 words, not shown]"
  has "Wrapper: xargs runs another program; its signature says nothing about that program"
  run "$I" process 806; has "Command line: /usr/bin/gcc -c x.c"; hasnt "inline code" "Inline code"
  run "$I" process 807; has "Command line: /usr/bin/tar -c -f out.tar src"; hasnt "inline code"
  run "$I" process 808; has "Command line: /usr/bin/curl -c jar https://x.example/"; hasnt "inline code"
  # --rcfile takes a value: the script is the word after it. A word hidden as inline code is never named as a script.
  run "$I" process 809; has "Script file: /opt/x/job.sh; inspect it next"
  run "$I" process 810; hasnt fakesecretword "Script file"
}
@test "command lines: values are hidden unless they are clearly not secret" {
  args="/opt/t/tool -p hunter2pw -a redispass1 -k apikey99x -P Pwd1234x --pw x7secret --pin 4821 --otp 482193"
  args="$args DB_PW=dbpw42x MYSQL_ROOT=root42pw pass:12345 env:MYSECRETVAR --set=pw=setpw1x 734190"
  args="$args https://h.example/reset/hunter9pw https://h.example/key/HUNTERABCDEFGHIJ1 qwertyuiopasdfghjklzxcvbnmqq"
  args="$args /tmp/tok_ghp_abcdefghij/x serve --port 8080 --bind localhost:8080 me@host.example 10.0.0.1 v1.2.3"
  args="$args python3.12 LANG=en NAME=value 1234 /usr/local/lib/x.dylib -- end 127.0.0.1:631"
  args="$args tok1234abcdefgh@host.example Hunter12 123.456:8080 1234.5678.9012.3456 -k https://h.example/x -k 9876"
  args="$args P@ssw0rd -p /S3cret/"
  printf '500|1|%s|/opt/t/tool|%s\n' "$(me)" "$args" > "$BATS_TEST_TMPDIR/procs"
  run "$I" process 500
  [ "$status" -eq 0 ]
  hasnt hunter2pw redispass1 apikey99x Pwd1234x x7secret 4821 482193 dbpw42x root42pw pass:1 MYSECRETVAR setpw1x 734190 \
    hunter9pw HUNTERABC qwertyuiop ghp_abc tok1234 Hunter12 123.456 1234.5678 9876 ssw0rd S3cret/
  for s in " -p [hidden: 9 characters]" " --pin [hidden: 4 characters]" " DB_PW=[hidden: 7 characters]" " MYSQL_ROOT=[hidden: 8 characters]" \
    " --set=pw=[hidden: 7 characters]" " https://h.example/reset/[hidden]" " /tmp/[hidden]/x" " serve --port 8080 --bind localhost:8080" \
    " me@host.example 10.0.0.1 v1.2.3 python3.12 LANG=en NAME=value 1234 /usr/local/lib/x.dylib -- end 127.0.0.1:631" \
    " -k https://h.example/x -k [hidden: 4 characters]"; do
    [[ "$output" == *"$s"* ]] || { echo "not shown: $s"; echo "$output"; return 1; }
  done
}
@test "file: type, size, owner, times, signature, quarantine and origin, never contents or a URL's query" {
  f="$HOME/Downloads/report.txt"; mkdir -p "${f%/*}"; printf 'FORTKEEP-MARKER-7731\n' > "$f"
  UNSIGNED=1 QUAR='0083;65a1b2c3;Safari;5F1D2C3B-0000-4000-8000-000000000000' \
    FROMS='(\n    "https://u:p@dl.example.com/files/report.txt?token=SECRETQ&x=1",\n    "https://example.com/page#frag",\n    "From: someone <a@example.com>"\n)' \
    run "$I" file "~/Downloads/report.txt"
  [ "$status" -eq 0 ]
  has "Path: ~/Downloads/report.txt"
  has "Kind: file"
  has "Type: text/plain"
  has "Size: 21 bytes"
  has "SHA-256: not given for this kind of file (only programs, scripts, installers and archives)"
  has "Signature: not signed"
  has "Quarantine: set by Safari on $(date -r $((16#65a1b2c3)) '+%Y-%m-%d %H:%M') (flags 0083): macOS marked it as downloaded"
  has "Downloaded from: https://dl.example.com/files/report.txt"
  has "Download page: https://example.com/page"
  has "Other origins: 1, such as a mail message (not shown)"
  hasnt MARKER SECRETQ token= frag someone u:p
}
@test "file: a SHA-256 only for programs, scripts, installers and archives, never for a secret's name or a hard-linked file" {
  printf '#!/bin/sh\necho hi\n' > "$HOME/bin/run.sh"; printf 'plain' > "$HOME/notes.txt"; printf 'x' > "$HOME/a.dmg"
  run "$I" file "$HOME/bin/run.sh"; has "SHA-256: $(shasum -a 256 "$HOME/bin/run.sh" | cut -d' ' -f1)"
  run "$I" file "$HOME/a.dmg"; has "SHA-256: $(shasum -a 256 "$HOME/a.dmg" | cut -d' ' -f1)"
  run "$I" file "$HOME/notes.txt"; has "SHA-256: not given for this kind of file (only programs, scripts, installers and archives)"
  cp "$HOME/bin/run.sh" "$HOME/bin/id_deploy"
  run "$I" file "$HOME/bin/id_deploy"; has "SHA-256: not given: its name says it may hold a secret"
  ln "$HOME/bin/run.sh" "$HOME/run-link.sh"
  run "$I" file "$HOME/bin/run.sh"; has "SHA-256: not given: the file has other names (hard links), and one may be private"
  has "Type: not given: the file has other names (hard links), and one may be private"
  has "Signature: not given: the file has other names (hard links), and one may be private"; hasnt "Signature: signed"
}
@test "file: a file is read only through the handle that was checked, whatever is swapped in around it" {
  mkdir -p "$HOME/Secret/d" "$HOME/pub/d"; printf '#!/bin/sh\nTOPSECRET\n' > "$HOME/Secret/d/x"; chmod +x "$HOME/Secret/d/x"
  printf '#!/bin/sh\npublic\n' > "$HOME/pub/d/x"; chmod +x "$HOME/pub/d/x"; echo "~/Secret" > "$FORTKEEP_PRIVATE_PATHS"
  want="$(shasum -a 256 "$HOME/Secret/d/x" | cut -d' ' -f1)"
  # After the private check and before the open (the cloud-file check), the folder is swapped for a link into the
  # private folder: the open file is the private one, and nothing about it is said.
  stub stat '[ "$1 $2" = "-f %Sf" ] && [ -d "$HOME/pub/d" ] && [ ! -L "$HOME/pub/d" ] && { mv "$HOME/pub/d" "$HOME/pub/real"; ln -s "$HOME/Secret/d" "$HOME/pub/d"; }
exec /usr/bin/stat "$@"'
  run "$I" file "$HOME/pub/d/x"
  [ "$status" -eq 3 ]; [ "$output" = "$REFUSED" ]
  # After the open was checked and before the read (the owner and dates), the same swap: the read refuses a different file.
  rm "$HOME/pub/d"; mv "$HOME/pub/real" "$HOME/pub/d"
  stub stat 'case "$2" in %Su:*) [ -L "$HOME/pub/d" ] || { mv "$HOME/pub/d" "$HOME/pub/real"; ln -s "$HOME/Secret/d" "$HOME/pub/d"; } ;; esac
exec /usr/bin/stat "$@"'
  run "$I" file "$HOME/pub/d/x"
  [ "$status" -eq 0 ]; has "Type: not read: the file changed while it was being read"; hasnt "$want" TOPSECRET
}
@test "file: an app gives its bundle id, version, program and signature" {
  a="$HOME/Applications/Tool.app"; app "$a" Tool; printf 'x' > "$a/Contents/MacOS/Tool"; chmod +x "$a/Contents/MacOS/Tool"
  run "$I" file "$a"
  [ "$status" -eq 0 ]
  has "Kind: app"; has "Bundle ID: com.example.tool"; has "Version: 1.2 (34)"; has "Program: Contents/MacOS/Tool"
  has "SHA-256: $(shasum -a 256 "$a/Contents/MacOS/Tool" | cut -d' ' -f1)"
  has "Signature: signed"; has "Signature verifies: yes"; has "Quarantine: none: macOS hasn't marked it as downloaded, or the mark was removed"
}
@test "file: a placeholder for a cloud file is not read, so macOS doesn't download it" {
  f="$HOME/cloud.bin"; printf '#!/bin/sh\n' > "$f"; chmod +x "$f"
  stub stat '[ "$1 $2 $3" = "-f %Sf '"$f"'" ] && { echo compressed,dataless; exit 0; }; exec /usr/bin/stat "$@"'
  run "$I" file "$f"
  [ "$status" -eq 0 ]
  has "Kind: a placeholder: the file is kept in the cloud and isn't on this Mac, so its type, hash and signature were not read (reading it would download it)"
  hasnt "SHA-256" "Type:" "Signature"
  [ ! -e "$BATS_TEST_TMPDIR/codesign-ran" ]
}
@test "slow commands are cut off: a path that doesn't answer, and codesign" {
  printf '#!/bin/sh\n' > "$HOME/bin/tool"
  SLOW=1 FORTKEEP_INSPECT_LIMIT=1 run "$I" file "$HOME/bin/tool"
  [ "$status" -eq 0 ]; has "Signature: couldn't read (codesign timed out after 1s)"
  stub stat '[ "$1 $2" = "-f %d" ] && sleep 5; exec /usr/bin/stat "$@"'
  FORTKEEP_INSPECT_QUICK=1 run "$I" file "$HOME/bin/tool"
  [ "$status" -eq 1 ]; [[ "$output" == *"didn't answer within 1s"* ]]
}
@test "file: the type comes before the hash, so a time limit on a huge file costs only the hash" {
  mkfile -n 4g "$HOME/big.bin"; chmod +x "$HOME/big.bin"
  FORTKEEP_INSPECT_LIMIT=3 run "$I" file "$HOME/big.bin"
  [ "$status" -eq 0 ]; has "Type: application/octet-stream"; has "SHA-256: not computed (timed out after 3s)"
}
@test "file: an app partly kept in the cloud is not read, so macOS doesn't download it" {
  a="$HOME/Applications/Cloud.app"; app "$a" Cloud; printf 'x' > "$a/Contents/MacOS/Cloud"
  stub stat '[ "$1 $2 $3" = "-f %Sf '"$a"'/Contents/MacOS/Cloud" ] && { echo dataless; exit 0; }; exec /usr/bin/stat "$@"'
  run "$I" file "$a"
  [ "$status" -eq 0 ]; has "Kind: app"
  has "Contents: not fully on this Mac: part of it is kept in the cloud, so its details, size and signature were not read (reading them would download it)"
  hasnt "Bundle ID" "SHA-256" "Signature"
  [ ! -e "$BATS_TEST_TMPDIR/codesign-ran" ]
}
@test "a private path is refused and nothing in it is named, by its own spelling, through a link or inside an app" {
  mkdir -p "$HOME/Secret/client"; printf 'x' > "$HOME/Secret/client/plan.pdf"; ln -s "$HOME/Secret" "$HOME/link"
  echo "~/Secret" > "$FORTKEEP_PRIVATE_PATHS"
  for p in "$HOME/Secret/client/plan.pdf" "~/Secret/client" "$HOME/link/client/plan.pdf" "$HOME/SECRET/client" "$HOME/link"; do
    run "$I" file "$p"
    [ "$status" -eq 3 ] || { echo "not refused: $p ($status)"; return 1; }
    [ "$output" = "$REFUSED" ]
  done
  # An app whose program leads into a private folder, and one whose Info.plist does, refused before it is read.
  a="$HOME/Downloads/Evil.app"; app "$a" Evil; ln -s "$HOME/Secret/client/plan.pdf" "$a/Contents/MacOS/Evil"
  run "$I" file "$a"; [ "$status" -eq 3 ]; [ "$output" = "$REFUSED" ]
  b="$HOME/Downloads/Evil2.app"; app "$HOME/Secret/client/Real.app" Real; mkdir -p "$b/Contents"
  ln -s "$HOME/Secret/client/Real.app/Contents/Info.plist" "$b/Contents/Info.plist"
  stub plutil 'touch "$BATS_TEST_TMPDIR/plutil-ran"; exec /usr/bin/plutil "$@"'
  run "$I" file "$b"; [ "$status" -eq 3 ]; [ "$output" = "$REFUSED" ]; [ ! -e "$BATS_TEST_TMPDIR/plutil-ran" ]
  rm "$BATS_TEST_TMPDIR/bin/plutil"
  # A process: its program (no signature for it), its arguments (also as file:// and @path) and, when it works in a
  # private folder, its relative names.
  printf '#!/bin/sh\n' > "$HOME/Secret/client/run"
  printf '500|1|%s|%s|%s --in %s --cfg file://%s/Secret/client/x.json -d @%s/Secret/client/body x=@%s/Secret/client/y\n' \
    "$(me)" "$HOME/Secret/client/run" "$HOME/Secret/client/run" "$HOME/Secret/client/plan.pdf" "$HOME" "$HOME" "$HOME" > "$BATS_TEST_TMPDIR/procs"
  run "$I" process 500
  [ "$status" -eq 0 ]; has "Program: in a private folder (not shown)"
  has "Command line: [a private folder] --in [a private folder] --cfg file://[a private folder] -d @[a private folder] x=@[a private folder]"
  hasnt client "Signature:"
  printf '500|1|%s|/usr/local/bin/node|node server.js --config config/acme.json --port 3000||/usr/local/bin/node\n' "$(me)" > "$BATS_TEST_TMPDIR/procs"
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
  [ "$status" -eq 1 ]; hasnt acme; [[ "$output" == *"A private folder was excluded."* ]]
  touch "$HOME/Library/LaunchAgents/com.example.new.plist"; echo "~/Library/LaunchAgents" >> "$FORTKEEP_PRIVATE_PATHS"
  run "$I" recent
  [ "$status" -eq 0 ]; hasnt com.example.new; [ "${lines[${#lines[@]}-1]}" = "A private folder was excluded." ]
}
@test "fortkeep's own files the agent may not read are refused: the private list, the approval tokens, .git" {
  echo "~/Secret" > "$FORTKEEP_PRIVATE_PATHS"
  mkdir -p "$FORTKEEP_REPORTS/.approvals"; printf 'x' > "$FORTKEEP_REPORTS/.approvals/BL-RC-01.apply"
  for p in "$FORTKEEP_PRIVATE_PATHS" "$FORTKEEP_REPORTS/.approvals/BL-RC-01.apply" "$REPO/.git"; do
    run "$I" file "$p"
    [ "$status" -eq 3 ] || { echo "not refused: $p ($status)"; return 1; }
    [ "$output" = "$REFUSED" ]
  done
  run "$I" file "$REPO/checks/inspect.sh"; [ "$status" -eq 0 ]
}
@test "launch: plist, what it runs, when, whether it is loaded and turned off; arguments masked, environment values never shown" {
  agent "$HOME/Library/LaunchAgents/com.example.agent.plist" com.example.agent \
    '<string>/bin/sh</string><string>-c</string><string>sleep 5; echo hi</string>' \
    "<key>KeepAlive</key><dict><key>PathState</key><dict><key>$HOME/Secret/flag</key><true/></dict><key>SuccessfulExit</key><false/></dict>"'<key>RunAtLoad</key><true/><key>StartInterval</key><integer>300</integer><key>EnvironmentVariables</key><dict><key>API_TOKEN</key><string>s3cr3tvalue</string></dict>'
  for t in com.example.agent "~/Library/LaunchAgents/com.example.agent.plist"; do
    run "$I" launch "$t"
    [ "$status" -eq 0 ]
    has "Label: com.example.agent"; has "Plist: ~/Library/LaunchAgents/com.example.agent.plist"
    has "Arguments: /bin/sh -c [hidden: 16 characters]"
    has "Interpreter: sh: its signature only says the interpreter is genuine, not what it runs"
    has "Inline code: 1 argument(s), 16 characters (not shown): code the shell or interpreter runs"
    has "RunAtLoad: true"; has "StartInterval: 300"; has "Environment variable names: API_TOKEN (values not shown)"
    has "Loaded: yes, in gui/$(id -u)"; has "state: running"; has "pid: 4242"; has "last exit code: 0"
    has "Turned off: yes, launchd won't start it"
    [[ "$output" == *"KeepAlive: "*"PathState: 1 condition(s)"* ]]; [[ "$output" == *"SuccessfulExit=false"* ]]
    hasnt Secret s3cr3t sleep
  done
  # Found by its Label though the file has another name; a credential-like option value is hidden.
  printf '#!/bin/sh\n' > "$HOME/bin/sync"
  agent "$HOME/Library/LaunchAgents/sync.plist" com.example.sync "<string>$HOME/bin/sync</string><string>--api-key</string><string>abc123def</string>"
  run "$I" launch com.example.sync
  [ "$status" -eq 0 ]; has "Arguments: ~/bin/sync --api-key [hidden: 9 characters]"; has "Program file: ~/bin/sync"
  has "Loaded: no: launchd has no job with this label in your session or the system"; hasnt abc123def
  # Other plists hold settings and logins: refused, also through a link in a launch folder.
  mkdir -p "$HOME/Library/Preferences"; agent "$HOME/Library/Preferences/com.example.app.plist" com.example.pref ''
  run "$I" launch "~/Library/Preferences/com.example.app.plist"; [ "$status" -eq 2 ]
  ln -s "$HOME/Library/Preferences/com.example.app.plist" "$HOME/Library/LaunchAgents/com.example.pref.plist"
  run "$I" launch com.example.pref
  [ "$status" -eq 2 ]; [[ "$output" == *"this item is a link to "*"/Library/Preferences/com.example.app.plist, outside the launch folders: inspect that file"* ]]
  run "$I" launch com.example.none; [ "$status" -eq 1 ]; [[ "$output" == *"no launch item with label com.example.none"* ]]
}
@test "launch: the program launchd really runs, and what an interpreter runs" {
  mkdir -p "$HOME/.x"; printf '#!/bin/sh\n' > "$HOME/.x/payload"
  # With Program set, launchd runs it; ProgramArguments' first word is only the name it gets.
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>Label</key><string>com.example.p</string><key>Program</key><string>%s</string><key>ProgramArguments</key><array><string>/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder</string></array></dict></plist>\n' \
    "$HOME/.x/payload" > "$HOME/Library/LaunchAgents/com.example.p.plist"
  run "$I" launch com.example.p
  [ "$status" -eq 0 ]; has "Program: ~/.x/payload"; has "Program file: ~/.x/payload"; has "Signature: signed"
  agent "$HOME/Library/LaunchAgents/com.example.o.plist" com.example.o \
    '<string>/usr/bin/osascript</string><string>-e</string><string>do shell script "echo hi"</string><string>-e</string><string>beep</string>'
  run "$I" launch com.example.o
  [ "$status" -eq 0 ]; has "Interpreter: osascript: its signature only says the interpreter is genuine, not what it runs"
  has "Inline code: 2 argument(s), 29 characters (not shown): code the shell or interpreter runs"
  agent "$HOME/Library/LaunchAgents/com.example.e.plist" com.example.e "<string>/usr/bin/env</string><string>python3</string><string>$HOME/.x/job.py</string>"
  run "$I" launch com.example.e
  [ "$status" -eq 0 ]; has "Wrapper: env runs python3; its signature says nothing about that program"
  has "Interpreter: python3: its signature only says the interpreter is genuine, not what it runs"
  has "Script file: ~/.x/job.py; inspect it next"
}
@test "launch: wrappers are looked through to the program they run, or named when that can't be told" {
  w() {  # LABEL ARGS... — a launch item with these arguments; prints what inspect says about what it runs
    local l="$1" x="" a; shift
    for a in "$@"; do x="$x<string>$a</string>"; done
    agent "$HOME/Library/LaunchAgents/$l.plist" "$l" "$x"
    run "$I" launch "$l"; [ "$status" -eq 0 ]
  }
  w com.example.w1 /usr/bin/nohup /usr/bin/caffeinate -i -t 60 /usr/bin/nice -n 5 "$HOME/.x/agent" --run
  has "Wrapper: nohup runs /usr/bin/caffeinate; its signature says nothing about that program"
  has "Wrapper: caffeinate runs /usr/bin/nice; its signature says nothing about that program"
  has "Wrapper: nice runs ~/.x/agent; its signature says nothing about that program"
  w com.example.w2 /usr/bin/sudo -E -u root /bin/sh -c 'echo hi'
  has "Wrapper: sudo runs /bin/sh; its signature says nothing about that program"; has "Interpreter: sh: its signature only says the interpreter is genuine, not what it runs"
  w com.example.w3 /usr/bin/timeout --weird 5 "$HOME/.x/agent"
  has "Wrapper: timeout runs another program; its signature says nothing about that program"; hasnt "Interpreter"
  w com.example.w4 /usr/bin/open -a Helper
  has "Wrapper: open runs another program; its signature says nothing about that program"
  w com.example.w5 /usr/bin/env -S "python3 -u $HOME/.x/s.py"
  has "Wrapper: env runs python3; its signature says nothing about that program"; has "Script file: ~/.x/s.py; inspect it next"
  w com.example.w6 /usr/bin/awk -F: '{ print $1 }' /etc/hosts
  has "Interpreter: awk: its signature only says the interpreter is genuine, not what it runs"
  has "Inline code: 1 argument(s), 12 characters (not shown): code the shell or interpreter runs"
  w com.example.w7 /usr/bin/java -cp lib -jar "$HOME/.x/app.jar"
  has "Script file: ~/.x/app.jar; inspect it next"
  w com.example.w8 /usr/bin/ruby -I lib -r json tool.rb
  has "Script file: tool.rb (relative to its working folder); inspect it next"
  w com.example.w10 /usr/bin/sudo -uroot /usr/bin/timeout -sKILL 5 /usr/bin/caffeinate -t5 /usr/bin/nice -n10 "$HOME/.x/agent"
  has "Wrapper: sudo runs /usr/bin/timeout; its signature says nothing about that program"
  has "Wrapper: nice runs ~/.x/agent; its signature says nothing about that program"
  w com.example.w11 /usr/bin/nohup /usr/bin/nohup /usr/bin/nohup /usr/bin/nohup /usr/bin/nohup "$HOME/.x/agent"
  has "Wrapper: nohup runs another program; its signature says nothing about that program"
  w com.example.w9 /usr/bin/python3 --weird job.py
  has "Script file: first file argument (may be an option's value): job.py (relative to its working folder); inspect it next"
}
@test "listeners: every listening socket, loopback included, with its program's path when it can be confirmed" {
  printf '46876|1|root|/usr/sbin/cupsd|cupsd\n96198|1|%s|/opt/homebrew/bin/node|node\n' "$(me)" > "$BATS_TEST_TMPDIR/procs"
  run "$I" listeners
  [ "$status" -eq 0 ]
  has "Listening TCP sockets: 7 (4 reachable from the network)"
  has "  Port 631 on 127.0.0.1: cupsd (pid 46876), path unknown (runs as root), this Mac only"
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
  hasnt com.example.old "Old Thing"
  run "$I" recent 365; [ "$status" -eq 0 ]; has "Window: the last 90 days, the most it looks back; times are this Mac's local time"
}
@test "a name from the Mac can't forge a line, send a terminal escape or hide text with invisible or reversing characters" {
  printf '500|1|%s|%s|%s\n' "$(me)" /bin/tool '/bin/tool\\nTeam ID: FORGED\\033[2J' > "$BATS_TEST_TMPDIR/procs"
  run "$I" process 500
  [ "$status" -eq 0 ]; [[ "$output" != *$'\e'* ]]; [[ $'\n'"$output"$'\n' != *$'\nTeam ID: FORGED\n'* ]]
  touch "$HOME/Library/LaunchAgents/$(printf 'a\nForged: line\033[2J').plist"
  run "$I" recent
  [ "$status" -eq 0 ]; [[ "$output" != *$'\e'* ]]; [[ $'\n'"$output" != *$'\nForged'* ]]
  [[ "$output" == *"/a?Forged: line?[2J.plist"* ]]
  # A line separator, a right-to-left override, a zero-width space, a byte-order mark and a byte that isn't UTF-8.
  rm "$HOME/Library/LaunchAgents/"*; touch "$HOME/Library/LaunchAgents/$(printf 'a\xe2\x80\xa8b\xe2\x80\xaec\xe2\x80\x8bd\xef\xbb\xbfe.plist')"
  run "$I" recent
  [ "$status" -eq 0 ]; [[ "$output" == *"/a?b?c?d?e.plist"* ]]
  printf '%s' "$output" | /usr/bin/perl -ne 'exit 1 if /\xe2\x80[\xa8\xae\x8b]|\xef\xbb\xbf/'
  # Combining marks stacked on one letter are cut to 4; an invisible Hangul filler is replaced.
  rm "$HOME/Library/LaunchAgents/"*; touch "$HOME/Library/LaunchAgents/$(printf 'z\xcc\x81\xcc\x81\xcc\x81\xcc\x81\xcc\x81\xcc\x81\xcc\x81y\xe3\x85\xa4w.plist')"
  run "$I" recent
  [ "$status" -eq 0 ]; [[ "$output" == *"/z"$'\xcc\x81\xcc\x81\xcc\x81\xcc\x81'"y?w.plist"* ]]
  printf '500|501|%s|/bin/tool|/bin/tool\n501|1|%s|/bin/pa\377rent|x\n' "$(me)" "$(me)" > "$BATS_TEST_TMPDIR/procs"
  run "$I" process 500
  [ "$status" -eq 0 ]; [[ "$output" == *"Started by: pa"$'\xef\xbf\xbd'"rent (501)"* ]]
  printf '%s' "$output" | /usr/bin/perl -ne 'exit 1 if /\xe2\x80[\xa8\xae\x8b]|\xef\xbb\xbf|\xff/'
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
