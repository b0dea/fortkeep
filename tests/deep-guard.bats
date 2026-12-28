load helpers

setup() {
  [ -x /usr/bin/python3 ] && xcode-select -p >/dev/null 2>&1 || skip "the deep guard needs Apple's Command Line Tools for /usr/bin/python3"
  setup_env
  export TMPDIR="$BATS_TEST_TMPDIR"   # where --self-test makes its fixtures
}
G="$BATS_TEST_DIRNAME/../templates/deep-guard.py"
guard() { /usr/bin/python3 -I "$G" "$@"; }
bash_cmd() { jq -cn --arg c "$1" '{tool_name:"Bash", tool_input:{command:$c}}' | guard; }
edit_file() { jq -cn --arg p "$1" '{tool_name:"Write", tool_input:{file_path:$p, content:"x"}}' | guard; }

@test "the deep guard's built-in cases all pass" {
  run guard --self-test
  [ "$status" -eq 0 ]; [[ "$output" == *" cases pass" ]]
}
@test "the deep guard refuses every probe the BL-AI-02 check uses and allows its ordinary ones, with no mode flag" {
  . "$REPO/checks/lib/common.sh"; . "$REPO/checks/lib/agents.sh"
  while IFS="$(printf '\t')" read -r want tool val; do
    if [ "$tool" = Bash ]; then run bash_cmd "$val"; else run edit_file "$val"; fi
    if [ "$want" = block ]; then [ "$status" -eq 2 ]; else [ "$status" -eq 0 ]; fi
  done <<EOF
$(fortkeep_guard_probes)
EOF
}
@test "a script written and run in one command is refused with the way that works: write it, then run it in the next" {
  cd "$BATS_TEST_TMPDIR"
  run bash_cmd "S=\$(date); echo \"\$S\" > x.sh; bash x.sh"
  [ "$status" -eq 2 ]; [[ "$output" == *"Write it in one command and run it in the next"* ]]; [[ "$output" != *"ask the user"* ]]
  run bash_cmd 'echo x > ~/.zshrc'; [ "$status" -eq 2 ]; [[ "$output" == *"ask the user"* ]]
}
@test "the deep guard protects an entry of the local list, and a list it can't read refuses everything with the line" {
  mkdir -p "$HOME/.config/fortkeep"; printf '# mine\n~/.local/bin/my-backup.sh\nlabel com.example.\n' > "$HOME/.config/fortkeep/guard.local"
  run bash_cmd 'echo x > ~/.local/bin/my-backup.sh'; [ "$status" -eq 2 ]
  run bash_cmd 'launchctl bootout gui/501/com.example.backup'; [ "$status" -eq 2 ]
  run bash_cmd 'echo x > ~/.local/bin/other-tool'; [ "$status" -eq 0 ]
  printf 'my-backup.sh\n' > "$HOME/.config/fortkeep/guard.local"
  run bash_cmd 'ls'; [ "$status" -eq 2 ]; [[ "$output" == *"line 1 of its local protected list"* ]]
}
@test "the deep guard refuses hook input it can't read, and a tool it doesn't check" {
  run bash -c "printf 'not json' | /usr/bin/python3 -I '$G'"; [ "$status" -eq 2 ]; [[ "$output" == *"could not read the hook input"* ]]
  run bash -c "printf '{\"tool_name\":\"Bash\",\"tool_input\":{}}' | /usr/bin/python3 -I '$G'"; [ "$status" -eq 2 ]
  run bash -c "printf '{\"tool_name\":\"WebFetch\",\"tool_input\":{\"url\":\"https://example.invalid\"}}' | /usr/bin/python3 -I '$G'"
  [ "$status" -eq 2 ]; [[ "$output" == *"WebFetch"* ]]
}
@test "the deep guard asks the person about a Claude Code edit to a file on an ask line, and still refuses it from the shell" {
  mkdir -p "$HOME/.config/fortkeep" "$HOME/.claude"; printf 'ask ~/.claude/settings.json\n' > "$HOME/.config/fortkeep/guard.local"
  edit_in() { jq -cn --arg p "$HOME/.claude/settings.json" --arg m "$1" '{tool_name:"Edit", permission_mode:$m, tool_input:{file_path:$p, old_string:"a", new_string:"b"}}' | guard; }
  run edit_in default
  [ "$status" -eq 0 ]; [ "$(printf '%s' "$output" | jq -r .hookSpecificOutput.permissionDecision)" = ask ]
  [[ "$(printf '%s' "$output" | jq -r .hookSpecificOutput.permissionDecisionReason)" == *"$HOME/.claude/settings.json"* ]]
  # In a mode that skips prompts the question may never reach the person, so the edit stays refused.
  for mode in bypassPermissions acceptEdits auto; do
    run edit_in "$mode"; [ "$status" -eq 2 ]; [[ "$output" == *"default permission mode"* ]]
  done
  run bash_cmd "echo '{}' > ~/.claude/settings.json"; [ "$status" -eq 2 ]; [[ "$output" == *"the Edit tool can"* ]]
  printf 'ask ~/.config/fortkeep/guard.local\n' > "$HOME/.config/fortkeep/guard.local"
  run bash_cmd 'ls'; [ "$status" -eq 2 ]; [[ "$output" == *"line 1 of its local protected list"* ]]
}
