load helpers

setup() {
  setup_env
  R="$FORTKEEP_REPORTS/20261016T050000Z"; mkdir -p "$R"
  cat > "$R/results.json" <<EOF
{"run":"20261016T050000Z","macos":"15.7.9","overlays":["tls-proxy"],"results":[
 {"id":"BL-OS-02","title":"Firewall","layer":"baseline","level":"MUST","status":"FAIL","evidence":"$HOME/secret-evidence","note":"host-abc"},
 {"id":"BL-OS-01","title":"FileVault","layer":"baseline","level":"MUST","status":"PASS","evidence":"FileVault: On","note":""},
 {"id":"OV-PX-01","title":"Proxy CA","layer":"overlay:tls-proxy","level":"SHOULD","status":"NA","evidence":"","note":""},
 {"id":"BL-RC-02","title":"Hook","layer":"baseline","level":"SHOULD","status":"ACCEPTED","evidence":"","note":"private reason"}
]}
EOF
  ln -s 20261016T050000Z "$FORTKEEP_REPORTS/latest"
  export FORTKEEP_CONTROLS="$BATS_TEST_TMPDIR/controls.json"
  cat > "$FORTKEEP_CONTROLS" <<'EOF'
[
 {"id":"BL-OS-01","layer":"baseline"}, {"id":"BL-OS-02","layer":"baseline"}, {"id":"BL-RC-02","layer":"baseline"},
 {"id":"OV-PX-01","layer":"overlay:tls-proxy"}, {"id":"OV-ZZ-01","layer":"overlay:other"}
]
EOF
}
line() { grep -n -e "$1" "$2" | head -n 1 | cut -d: -f1; }  # PATTERN FILE — the first matching line's number

@test "refuses a results.json that is missing a control" {
  jq '.results |= map(select(.id != "BL-OS-01"))' "$R/results.json" > "$R/r.tmp" && mv "$R/r.tmp" "$R/results.json"
  run "$REPO/summary/build.sh" --name "Test Person"
  [ "$status" -eq 2 ]
  [[ "$output" == *"results are incomplete: run /posture again"* ]]
  [ ! -e "$R/posture-summary.md" ]
}

@test "refuses a results.json whose ids differ from the controls that apply" {
  jq '.results |= map(if .id == "BL-OS-01" then .id = "BL-XX-99" else . end)' "$R/results.json" > "$R/r.tmp" && mv "$R/r.tmp" "$R/results.json"
  run "$REPO/summary/build.sh" --name "Test Person"
  [ "$status" -eq 2 ]
  [[ "$output" == *"incomplete"* ]]
  [ ! -e "$R/posture-summary.md" ]
}

@test "refuses when the overlays name a control the results lack" {
  jq '.overlays += ["other"]' "$R/results.json" > "$R/r.tmp" && mv "$R/r.tmp" "$R/results.json"
  run "$REPO/summary/build.sh" --name "Test Person"
  [ "$status" -eq 2 ]
  [[ "$output" == *"results are incomplete"* ]]
}

@test "builds a table with ids, titles, levels and statuses: MUST before SHOULD, FAIL before ACCEPTED, NA and PASS" {
  run "$REPO/summary/build.sh" --name "Test Person"
  [ "$status" -eq 0 ]
  A="$R/posture-summary.md"
  [ "${lines[0]}" = "$(cd "$R" && pwd -P)/posture-summary.md" ]
  grep -q '| Person | Test Person |' "$A"
  grep -q '| macOS | 15 |' "$A"
  grep -q '| Standard | baseline, gold, overlay:tls-proxy |' "$A"
  [ "$(line BL-OS-02 "$A")" -lt "$(line BL-OS-01 "$A")" ]
  [ "$(line '^| BL-RC-02 | Hook' "$A")" -lt "$(line OV-PX-01 "$A")" ]
  [ "$(line BL-OS-01 "$A")" -lt "$(line '^| BL-RC-02 | Hook' "$A")" ]
  grep -q '| BL-OS-02 | Firewall | MUST | FAIL |' "$A"
}

@test "an urgent FAIL comes first, whatever its level; a set-up FAIL named by not_urgent_if does not" {
  jq '.results |= map(if .id == "OV-PX-01" then .status = "FAIL" | .evidence = "2 signs of live malware" else . end)' "$R/results.json" > "$R/r.tmp" && mv "$R/r.tmp" "$R/results.json"
  jq 'map(if .id == "OV-PX-01" then .urgent = true | .not_urgent_if = "No accepted baseline yet" else . end)' "$FORTKEEP_CONTROLS" > "$R/c.tmp" && mv "$R/c.tmp" "$FORTKEEP_CONTROLS"
  "$REPO/summary/build.sh" --name "Test Person"
  A="$R/posture-summary.md"; H="$R/posture-summary.html"
  [ "$(line OV-PX-01 "$A")" -lt "$(line BL-OS-02 "$A")" ]
  [ "$(line '>OV-PX-01<' "$H")" -lt "$(line '>BL-OS-02<' "$H")" ]
  jq '.results |= map(if .id == "OV-PX-01" then .evidence = "No accepted baseline yet" else . end)' "$R/results.json" > "$R/r.tmp" && mv "$R/r.tmp" "$R/results.json"
  "$REPO/summary/build.sh" --name "Test Person"
  [ "$(line BL-OS-02 "$A")" -lt "$(line OV-PX-01 "$A")" ]
}

@test "the summary says it is self-reported and not tamper-evident, and never calls itself an attestation" {
  "$REPO/summary/build.sh" --name "Test Person"
  for f in "$R/posture-summary.md" "$R/posture-summary.html"; do
    grep -q 'Posture summary (self-reported)' "$f"
    grep -q 'not tamper-evident' "$f"
    ! grep -qi 'attestation' "$f"
  done
}

@test "the summary names the fortkeep release, its commit and a hash of the controls file" {
  D="$BATS_TEST_TMPDIR/dw"; release_tree "$D" summary checks/lib templates
  run env FORTKEEP_REPO="$D" "$D/summary/build.sh" --name "Test Person"
  [ "$status" -eq 0 ]
  A="$R/posture-summary.md"; H="$R/posture-summary.html"
  sha="$(git -C "$D" rev-parse HEAD)"; ctl="$(shasum -a 256 "$FORTKEEP_CONTROLS" | cut -d' ' -f1)"
  grep -q '| fortkeep version | v0.1.0 |' "$A"
  grep -q "| fortkeep commit | $sha |" "$A"
  grep -q "| Controls (SHA-256) | $ctl |" "$A"
  grep -q "$sha" "$H"; grep -q "$ctl" "$H"; grep -q 'v0.1.0' "$H"
  echo '# edited' >> "$D/summary/name.sh"
  env FORTKEEP_REPO="$D" "$D/summary/build.sh" --name "Test Person"
  grep -q '| fortkeep version | not a signed release: it has local changes to its files |' "$A"
}

@test "the summary claims no release for a tag nobody signed" {
  D="$BATS_TEST_TMPDIR/dw"; mkdir -p "$D"; git -C "$D" init -q -b main
  cp -R "$REPO/summary" "$REPO/templates" "$D/"; mkdir -p "$D/checks"; cp -R "$REPO/checks/lib" "$D/checks/"
  commit "$D"; git -C "$D" tag v9.9.9
  env FORTKEEP_REPO="$D" "$D/summary/build.sh" --name "Test Person"
  A="$R/posture-summary.md"
  grep -q '| fortkeep version | not a signed release: it is not on a signed release |' "$A"
  ! grep -q 'v9.9.9' "$A"
}

@test "never includes evidence, notes of other statuses or paths" {
  "$REPO/summary/build.sh" --name "Test Person"
  A="$R/posture-summary.md"
  [ "$(grep -c -e secret-evidence -e host-abc -e "$HOME" "$A")" = 0 ]
}

@test "lists the reason for each ACCEPTED item" {
  "$REPO/summary/build.sh" --name "Test Person"
  A="$R/posture-summary.md"
  grep -q '^## Accepted decisions' "$A"
  grep -q '^| BL-RC-02 | private reason |' "$A"
}

@test "writes posture-summary.html with an expandable reason on ACCEPTED rows" {
  "$REPO/summary/build.sh" --name "Test Person"
  H="$R/posture-summary.html"
  grep -q 'Test Person' "$H"
  grep -q 'aria-controls="r-BL-RC-02"' "$H"
  grep -q '<tr class="why-row" id="r-BL-RC-02" hidden><td></td><td colspan="3"><span class="why-l">Reason</span>private reason</td></tr>' "$H"
  [ "$(grep -c -e secret-evidence -e host-abc -e "$HOME" "$H")" = 0 ]
  ! grep -q '{{' "$H"
}

@test "posture-summary.html escapes names, titles and reasons" {
  jq '.results[3].note = "<b>x</b> & \"q\"" | .results[0].title = "<script>1</script>"' "$R/results.json" > "$R/r2.json"
  "$REPO/summary/build.sh" --name '<i>Test</i>' "$R/r2.json"
  H="$R/posture-summary.html"
  ! grep -q -e '<i>Test' -e '<script>1' -e '<b>x' "$H"
  grep -q '&lt;i&gt;Test&lt;/i&gt;' "$H"
  grep -q '&lt;b&gt;x&lt;/b&gt; &amp; &quot;q&quot;' "$H"
}

@test "needs a name" {
  run "$REPO/summary/build.sh"
  [ "$status" -eq 2 ]
}

@test "--name without a value is a usage error, not a hang" {
  run perl -e 'alarm 5; exec @ARGV' "$REPO/summary/build.sh" --name
  [ "$status" -eq 2 ]
}

@test "a malformed results.json fails and writes no summary" {
  for bad in '{}' 'not json'; do
    printf '%s\n' "$bad" > "$R/results.json"
    run "$REPO/summary/build.sh" --name "Test Person"
    [ "$status" -ne 0 ]
    [ ! -e "$R/posture-summary.md" ]
  done
}

# A Chrome in the fake /Applications: it records its arguments, then runs BODY with $out set to the file
# --print-to-pdf names and $prof to its --user-data-dir.
fake_browser() {  # BODY
  local d="$FORTKEEP_SYSROOT/Applications/Google Chrome.app/Contents/MacOS"
  mkdir -p "$d"
  printf '#!/bin/bash\nprintf "%%s\\n" "$@" > "%s"\nfor a; do case "$a" in --print-to-pdf=*) out="${a#*=}" ;; --user-data-dir=*) prof="${a#*=}" ;; esac; done\n[ -d "$prof" ] && : > "%s"\n%s\n' \
    "$BATS_TEST_TMPDIR/args" "$BATS_TEST_TMPDIR/had-profile" "$1" > "$d/Google Chrome"
  chmod +x "$d/Google Chrome"
}
WHOLE='printf "%%PDF-1.4 fake\n%%%%EOF\n" > "$out"'  # a fake browser body that writes a whole PDF
profile_of() { sed -n 's/^--user-data-dir=//p' "$BATS_TEST_TMPDIR/args"; }  # the profile folder the browser was given

@test "prints the page to a PDF with a headless, offline browser and a throwaway profile it then removes" {
  fake_browser "$WHOLE"
  run "$REPO/summary/build.sh" --name "Test Person"
  [ "$status" -eq 0 ]
  [[ "$output" == *"$R/posture-summary.pdf" ]]
  [ "$(head -c 5 "$R/posture-summary.pdf")" = "%PDF-" ]
  [ "$(stat -f %Lp "$R/posture-summary.pdf")" = "$(stat -f %Lp "$R/posture-summary.md")" ]
  A="$BATS_TEST_TMPDIR/args"
  for f in --headless --no-first-run --disable-background-networking --disable-component-update --disable-sync \
    --disable-extensions --use-mock-keychain '--host-resolver-rules=MAP * ~NOTFOUND' --no-pdf-header-footer \
    "file://$(cd "$R" && pwd -P)/posture-summary.html"; do
    grep -qxF -e "$f" "$A"
  done
  [ -e "$BATS_TEST_TMPDIR/had-profile" ]
  prof="$(profile_of)"
  [ -n "$prof" ]; [ ! -e "$prof" ]
}

@test "with no browser the build still succeeds, leaves no PDF and ends saying how to print one by hand" {
  : > "$R/posture-summary.pdf"
  run "$REPO/summary/build.sh" --name "Test Person"
  [ "$status" -eq 0 ]
  [ -f "$R/posture-summary.html" ]; [ ! -e "$R/posture-summary.pdf" ]
  [[ "$output" == *"No PDF was made: no browser fortkeep can print with is installed"* ]]
  [ "${lines[${#lines[@]}-1]}" = "To get it, open $(cd "$R" && pwd -P)/posture-summary.html in any browser, then File → Print → Save as PDF." ]
}

@test "a browser that fails, crashes or writes a partial file leaves no PDF; the last line says how to get one" {
  for body in ':' 'echo "<html>not a pdf" > "$out"' 'printf "%%PDF-1.4 cut short" > "$out"' "$WHOLE; exit 134"; do
    fake_browser "$body"
    run "$REPO/summary/build.sh" --detail --name "Test Person"
    [ "$status" -eq 0 ]; [ ! -e "$R/posture-report.pdf" ]
    [ ! -e "$(profile_of)" ]
    [[ "${lines[${#lines[@]}-1]}" == "To get it, run fortkeep summary --detail in the Terminal app, outside your coding agent, or open "* ]]
    case "$body" in
      :) [[ "$output" == *"No PDF was made: Google Chrome wrote no PDF."* ]] ;;
      *134*) [[ "$output" == *"Google Chrome was stopped (signal ABRT): a coding agent's sandbox can do that."* ]] ;;
      *) [[ "$output" == *"what Google Chrome wrote is not a whole PDF"* ]] ;;
    esac
  done
}

@test "a browser that hangs is stopped at the time limit" {
  fake_browser 'sleep 30'
  : > "$R/r.html"
  start=$(date +%s)
  FORTKEEP_PDF_TIMEOUT=1 run "$REPO/summary/pdf.sh" "$R/r.html"
  [ "$status" -eq 4 ]
  [[ "$output" == *"Google Chrome did not finish within the time limit (1 s)"* ]]
  [ $(( $(date +%s) - start )) -lt 10 ]
  [ ! -e "$(profile_of)" ]
}

@test "stopped from outside, the PDF step takes the browser and its profile folder with it" {
  fake_browser "echo \$\$ > '$BATS_TEST_TMPDIR/browser-pid'; sleep 30"
  : > "$R/r.html"
  perl -e 'setpgrp; exec @ARGV' "$REPO/summary/pdf.sh" "$R/r.html" 2>/dev/null & w=$!
  for _ in $(seq 50); do [ -s "$BATS_TEST_TMPDIR/browser-pid" ] && break; sleep 0.1; done
  prof="$(profile_of)"; b="$(cat "$BATS_TEST_TMPDIR/browser-pid")"
  [ -d "$prof" ]; [ -n "$b" ]
  kill -TERM -- "-$w"
  rc=0; wait "$w" || rc=$?
  [ "$rc" -eq 143 ]
  for _ in $(seq 20); do kill -0 "$b" 2>/dev/null || break; sleep 0.1; done
  run kill -0 "$b"; [ "$status" -ne 0 ]
  [ ! -e "$prof" ]
}

@test "a folder where the PDF goes is left alone and named" {
  fake_browser "$WHOLE"
  mkdir -p "$R/posture-summary.pdf"; : > "$R/posture-summary.pdf/keep"
  run "$REPO/summary/build.sh" --name "Test Person"
  [ "$status" -eq 0 ]
  [ -f "$R/posture-summary.pdf/keep" ]; [ "$(ls -A "$R/posture-summary.pdf")" = keep ]
  [[ "$output" == *"posture-summary.pdf is a folder"* ]]
}

@test "an unknown option is a usage error, not a results path" {
  run "$REPO/summary/build.sh" --detial --name "Test Person"
  [ "$status" -eq 2 ]; [[ "$output" == usage:* ]]
}

@test "--detail builds a report with each FAIL's evidence and note and each ACCEPTED reason, escaped; the summary has neither" {
  jq '.results[0].evidence = "/Users/x/<b>&\"q\"" | .results[0].note = "n<i>&\"z\""' "$R/results.json" > "$R/r.tmp" && mv "$R/r.tmp" "$R/results.json"
  jq 'map(if .id == "BL-OS-02" then .fix_needs_admin = true elif .id == "BL-RC-02" then .fix = "fixes/macos/BL-RC-02.sh" else . end)' "$FORTKEEP_CONTROLS" > "$R/c.tmp" && mv "$R/c.tmp" "$FORTKEEP_CONTROLS"
  run "$REPO/summary/build.sh" --detail --name "Test Person"
  [ "$status" -eq 0 ]
  A="$R/posture-report.md"; H="$R/posture-report.html"
  [[ "$output" == *"$A"* ]]
  grep -q 'Posture report (self-reported)' "$H"
  [ "$(line 'holds file names and paths from this Mac' "$A")" -lt "$(line '| Person |' "$A")" ]
  grep -q 'meant for the person and the people they trust' "$H"
  grep -qF -- '- **BL-OS-02 · Firewall** · FAIL · Fix: admin step' "$A"
  grep -qF -- '  - Found: /Users/x/\<b\>\&"q"' "$A"; grep -qF -- '  - Note: n\<i\>\&"z"' "$A"
  grep -qF -- '- **BL-RC-02 · Hook** · ACCEPTED · Fix: script' "$A"; grep -qF -- '  - Reason: private reason' "$A"
  grep -qF '<span class="lbl">Found</span><p>/<wbr>Users/<wbr>x/<wbr>&lt;b&gt;&amp;&quot;q&quot;</p>' "$H"
  grep -qF '<span class="lbl">Note</span><p>n&lt;i&gt;&amp;&quot;z&quot;</p>' "$H"
  grep -qF '<span class="lbl">Reason</span><p>private reason</p>' "$H"
  grep -qF '<span class="tag">Fix: admin step</span>' "$H"
  [ "$(grep -c -e "<b>&" -e "n<i>" "$H")" = 0 ]
  # PASS and NA stay one line, in the full list only
  [ "$(sed -n '/^## What needs attention/,/^## All controls/p' "$A" | grep -c -e BL-OS-01 -e OV-PX-01)" = 0 ]
  [ "$(grep -o '<section class="attention">.*</section>' "$H" | grep -c -e BL-OS-01 -e OV-PX-01)" = 0 ]
  "$REPO/summary/build.sh" --name "Test Person"
  for f in "$R/posture-summary.md" "$R/posture-summary.html"; do
    [ "$(grep -c -e /Users/x -e 'n<i>' -e 'n&lt;i' -e 'What needs attention' "$f")" = 0 ]
  done
}

@test "the detailed report puts what needs attention before the full list, and keeps a long path in a note whole" {
  P="/Users/someone/dev/Repositories/Company/a-rather-long-repository-name/.github/workflows/payload-scan-gate.yml:36"
  jq --arg p "$P" '.results[0].note = "look at \($p) first"' "$R/results.json" > "$R/r.tmp" && mv "$R/r.tmp" "$R/results.json"
  "$REPO/summary/build.sh" --detail --name "Test Person"
  A="$R/posture-report.md"; H="$R/posture-report.html"
  [ "$(line '^## What needs attention' "$A")" -lt "$(line '^## All controls' "$A")" ]
  [ "$(line '<h2>What needs attention' "$H")" -lt "$(line '<h2>All controls' "$H")" ]
  grep -qF "  - Note: look at $P first" "$A"
  sed 's/<wbr>//g' "$H" | grep -qF "<p>look at $P first</p>"
  grep -qF 'Repositories/<wbr>Company/<wbr>a-rather-long-repository-name/<wbr>' "$H"
}

@test "the header shows the check time as a date in UTC and the score in the Terminal's words, the tally by what matters" {
  "$REPO/summary/build.sh" --name "Test Person"
  A="$R/posture-summary.md"; H="$R/posture-summary.html"
  grep -q '| Checked | 16 October 2026, 05:00 UTC |' "$A"
  grep -q '| Run | 20261016T050000Z |' "$A"
  grep -q '| Result | 1 of 3 met · 1 to fix · 1 accepted · 1 don.t apply |' "$A"
  grep -qF '<dd>16 October 2026, 05:00 UTC</dd>' "$H"
  grep -qF '<p class="headline"><b>1 of 3 met</b>' "$H"
  grep -qF 'style="width:33.3%"' "$H"
  [ "$(grep -o 'class="pill [a-z]*"' "$H" | head -4 | tr '\n' ' ')" = 'class="pill fail" class="pill accepted" class="pill na" class="pill pass" ' ]
}

@test "what a check found can't become Markdown or HTML, or reorder the text around it" {
  bad='![x](http://evil.example/a.png) <img src=http://evil.example/b> <script>x</script> [l](http://e) *b* `c` ~s~ a|b &amp;'
  rlo="$(printf '\xe2\x80\xae')"
  jq --arg b "$bad" --arg r "name${rlo}gpj.exe" '.results |= map(
      if .id == "BL-OS-02" then .evidence = $b | .note = $r
      elif .id == "BL-RC-02" then .note = $b
      elif .id == "BL-OS-01" then .status = "ERROR" | .title = $b else . end)' "$R/results.json" > "$R/r.tmp" && mv "$R/r.tmp" "$R/results.json"
  "$REPO/summary/build.sh" --detail --name "Test Person"
  "$REPO/summary/build.sh" --name "Test Person"
  for f in "$R/posture-report.md" "$R/posture-summary.md"; do
    # each character that Markdown or HTML would act on arrives backslash-escaped: no tag, image, link or emphasis
    grep -qF '!\[x\](http://evil.example/a.png) \<img src=http://evil.example/b\> \<script\>x\</script\> \[l\](http://e) \*b\* \`c\` \~s\~ a\|b \&amp;' "$f"
    [ "$(grep -cE -e '(^|[^\\])(<img|<script|\[l\]|!\[)' "$f")" = 0 ]
  done
  A="$R/posture-report.md"; H="$R/posture-report.html"
  grep -qF -- '  - Note: name(direction mark)gpj.exe' "$A"
  grep -qF '<p>name(direction mark)gpj.exe</p>' "$H"
  [ "$(grep -c "$rlo" "$A" "$H" | cut -d: -f2 | sort -u)" = 0 ]
  grep -qF -- '· ERROR · Could not check' "$A"
  grep -qF '<span class="pill error">ERROR</span><span class="tag">Could not check</span>' "$H"
}

@test "inside an agent's sandbox the browser is never started, and the last line says how to get the PDF" {
  fake_browser "$WHOLE"
  CODEX_SANDBOX=seatbelt run "$REPO/summary/build.sh" --name "Test Person"
  [ "$status" -eq 0 ]; [ ! -e "$R/posture-summary.pdf" ]; [ ! -e "$BATS_TEST_TMPDIR/args" ]
  [[ "$output" == *"No PDF was made: this runs inside a coding agent's sandbox, which stops the browser."* ]]
  [[ "${lines[${#lines[@]}-1]}" == "To get it, run fortkeep summary in the Terminal app, outside your coding agent, or open "* ]]
}

@test "Ctrl-C during the PDF stops the build by that signal, with no browser, no profile and no PDF line left" {
  fake_browser "echo \$\$ > '$BATS_TEST_TMPDIR/browser-pid'; sleep 30"
  perl -e 'setpgrp; $SIG{INT} = "DEFAULT"; exec @ARGV' "$REPO/summary/build.sh" --name "Test Person" \
    > "$BATS_TEST_TMPDIR/out" 2>/dev/null & w=$!
  for _ in $(seq 100); do [ -s "$BATS_TEST_TMPDIR/browser-pid" ] && break; sleep 0.1; done
  prof="$(profile_of)"; b="$(cat "$BATS_TEST_TMPDIR/browser-pid")"
  [ -d "$prof" ]; [ -n "$b" ]
  kill -s INT -- "-$w"
  rc=0; wait "$w" || rc=$?
  [ "$rc" -eq 130 ]
  for _ in $(seq 20); do kill -0 "$b" 2>/dev/null || break; sleep 0.1; done
  run kill -0 "$b"; [ "$status" -ne 0 ]
  [ ! -e "$prof" ]
  [ "$(grep -c '\.pdf$' "$BATS_TEST_TMPDIR/out")" = 0 ]
}

@test "a run id that is not one is refused, not written into the summary" {
  jq '.run = "20261016T050000Z <img src=http://evil.example/x>"' "$R/results.json" > "$R/r.tmp" && mv "$R/r.tmp" "$R/results.json"
  run "$REPO/summary/build.sh" --detail --name "Test Person"
  [ "$status" -eq 2 ]; [[ "$output" == *"not a valid fortkeep report"* ]]
  [ ! -e "$R/posture-report.md" ]; [ ! -e "$R/posture-report.html" ]
}
