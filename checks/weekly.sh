#!/bin/bash -p
# Weekly security check, run by the io.github.b0dea.fortkeep.weekly LaunchAgent: a KnockKnock scan when installed,
# transcript redaction when the person turned it on, a full review with a notification naming anything that newly
# fails, then a Homebrew report. Like run.sh,
# it writes its reports (and reports/weekly-last, which dates the last review) from inside checks/.
case $- in *p*) ;; *) exec /usr/bin/env -u BASH_ENV -u ENV /bin/bash -p "$0" "$@" ;; esac
case "$0" in */*) here="${0%/*}" ;; *) here=. ;; esac
. "$here/lib/common.sh"
fortkeep_clean_start "$0" "$@"
. "$here/lib/apps.sh"
. "$here/lib/shells.sh"
. "$here/lib/repo.sh"
. "$here/lib/baselines.sh"
BREW_TIMEOUT="${FORTKEEP_BREW_TIMEOUT:-600}"
CONTROLS="${FORTKEEP_CONTROLS:-$FORTKEEP_REPO/controls/controls.json}"
open_it="open the Terminal app, type cd $(fortkeep_tilde "$FORTKEEP_REPO"), start your coding agent there and type /posture (in Codex, \$posture)."
notify() {  # MESSAGE [TITLE] — a Notification Center banner; quotes and backslashes are escaped for AppleScript
  local m t
  [ -z "${FORTKEEP_NO_NOTIFY:-}" ] || return 0
  m="$(printf '%s' "$1" | sed 's/[\\"]/\\&/g')"; t="$(printf '%s' "${2:-fortkeep}" | sed 's/[\\"]/\\&/g')"
  osascript -e "display notification \"$m\" with title \"$t\"" >/dev/null 2>&1
}
fails() { jq -r '[.results[]? | select(.status == "FAIL") | .id] | sort | .[]' "$FORTKEEP_REPORTS/latest/results.json" 2>/dev/null; }
titles() {  # urgent|other IDS — the titles of these failing controls that are urgent (checks/lib/results.jq), or the
  # others, joined with commas
  jq -r -L "$FORTKEEP_LIB_DIR" --arg kind "$1" --arg ids "$2" --slurpfile c "$CONTROLS" '
    include "results"; ($c[0] | controls_by_id) as $ctl | ($ids | split("\n")) as $new
    | [.results[] | select(.id as $i | $new | index($i)) | select(urgent($ctl) == ($kind == "urgent")) | .title]
    | join(", ")' "$FORTKEEP_REPORTS/latest/results.json"
}
# An optional program of the person's sends the review on, by mail or chat: ~/.config/fortkeep/notify, beside the
# accepted baselines. This job runs it unattended, so it must be the person's own: a file, not a link, that they own
# and nobody else can write, in a folder the same (BL-AI-03 asks that agents be denied edits to it). It gets the
# subject as its one argument and the text on stdin.
NOTIFY="$HOME/.config/fortkeep/notify"
errs() { jq -r '[.results[]? | select(.status == "ERROR") | .id] | sort | .[]' "$FORTKEEP_REPORTS/latest/results.json" 2>/dev/null; }
hand_on() {  # SUBJECT — the text on stdin goes to the notify program; says so in the log, and in a notification when it can't
  local rc why=""
  { [ -e "$NOTIFY" ] || [ -L "$NOTIFY" ]; } || return 0
  if ! { fortkeep_own_file "$NOTIFY" && [ -x "$NOTIFY" ]; }; then
    why="it must be a program of your own that you can run: a file, not a link, that only you can write, in a folder only you can write"
  else
    fortkeep_timeout 60 "$NOTIFY" "$1" >/dev/null 2>&1; rc=$?
    case "$rc" in 0) echo "sent on: $1"; return 0 ;; 142) why="it did not finish within a minute" ;; *) why="it failed (exit $rc)" ;; esac
  fi
  echo "not sent on: $(fortkeep_tilde "$NOTIFY"): $why"
  notify "The weekly review was not sent on by $(fortkeep_tilde "$NOTIFY"): $why. The review itself is in fortkeep check."
}
# What goes on each week: every control that fails and isn't accepted, the new ones first. A control that could not
# be checked is listed the week that starts (accepting doesn't apply to it, so it isn't repeated).
send_on() {  # NEW_FAIL_IDS NEW_ERROR_IDS — one id per line each
  local body n nu subject
  { [ -e "$NOTIFY" ] || [ -L "$NOTIFY" ]; } || return 0
  body="$(jq -r -L "$FORTKEEP_LIB_DIR" --arg new "$1" --arg err "$2" --slurpfile c "$CONTROLS" '
    include "results"; ($c[0] | controls_by_id) as $ctl | ($new | split("\n")) as $n | ($err | split("\n")) as $e
    | def fresh: .id as $i | (($n | index($i)) != null) or (($e | index($i)) != null);
      [.results[] | select(.status == "FAIL" or (.status == "ERROR" and (.id as $i | $e | index($i) != null)))] | select(length > 0)
    | (map(select(urgent($ctl))) | length) as $u
    | "\(length)\t\($u)",
      (sort_by((if fresh then 0 else 1 end), (group($ctl) | group_rank), (.status | status_rank), .id)[]
       | "\(if fresh then "NEW  " else "" end)\(group($ctl))  \(.id)  \(.title)\n    \(.status): \(.evidence)\(if (.note // "") != "" then "\n    " + .note else "" end)\n")' \
    "$FORTKEEP_REPORTS/latest/results.json")" || {
      echo "not sent on: could not read the results"; notify "The weekly review was not sent on: its results could not be read. The review itself is in fortkeep check."; return 0; }
  [ -n "$body" ] || return 0
  n="$(printf '%s\n' "$body" | head -n 1 | cut -f1)"; nu="$(printf '%s\n' "$body" | head -n 1 | cut -f2)"
  if [ "$nu" -gt 0 ]; then subject="fortkeep: possible malware on this Mac ($nu urgent, $n to look at)"
  else subject="fortkeep: $n control(s) to look at"; fi
  {
    if [ "$nu" -gt 0 ]; then
      echo "Signs of possible malware. Turn off Wi-Fi now and don't type passwords. Then read"
      echo "$(fortkeep_tilde "$FORTKEEP_REPO")/docs/if-red.md for what to do next."
    else
      echo "The weekly review found controls to look at. For each one that fails:"
      echo "  - to fix it: $open_it Then type /fix."
      echo "  - to keep it as it is: fortkeep accept ID \"your reason\" (for a baseline: fortkeep baseline accept)."
      echo "You get a failing control each week until it is fixed or accepted. One marked ERROR could not be checked:"
      echo "it is listed the week that starts, and fortkeep check in the Terminal app shows why."
    fi
    echo
    printf '%s\n' "$body" | tail -n +2
  } | hand_on "$subject"
}
brew_report() {  # brew update, then the formulae with a released fix for a known vulnerability; never upgrades
  local start left out rc n
  fortkeep_has brew || { echo "Homebrew step skipped: brew not found"; return 0; }
  start=$SECONDS
  echo "Homebrew: brew update"
  fortkeep_timeout "$BREW_TIMEOUT" brew update 2>&1; rc=$?
  [ "$rc" -eq 0 ] || echo "brew update failed or timed out (exit $rc)"
  left=$((BREW_TIMEOUT - (SECONDS - start)))
  [ "$left" -gt 0 ] || { echo "brew vulns skipped: the Homebrew step ran out of time"; return 0; }
  echo "Homebrew: brew vulns --fix-available --json"
  out="$(fortkeep_timeout "$left" env HOMEBREW_NO_AUTO_UPDATE=1 brew vulns --fix-available --json 2>/dev/null)"; rc=$?
  printf '%s\n' "$out"
  [ "$rc" -ne 142 ] || { echo "brew vulns timed out"; return 0; }
  # brew vulns exits 1 when it lists findings, so the JSON decides, not the exit code.
  n="$(jq -er '.findings | if type == "array" then length else error("no findings list") end' <<<"$out" 2>/dev/null)" \
    || { echo "brew vulns failed or gave no JSON (exit $rc)"; return 0; }
  echo "Homebrew: $n formula(e) with a vulnerability that has a released fix"
  if [ "$n" -eq 1 ]; then notify "Homebrew: 1 formula has a vulnerability with a released fix. Run brew upgrade in the Terminal app."
  elif [ "$n" -gt 1 ]; then notify "Homebrew: $n formulae have a vulnerability with a released fix. Run brew upgrade in the Terminal app."; fi
  return 0
}
echo "weekly check $(date -u +%FT%TZ)"
# Anything running as this user can edit the scripts this job runs, and the warning at the agent's session start
# doesn't cover a job that runs on its own. Like a fix, it runs only from a copy that is exactly a signed release;
# otherwise it refuses and leaves weekly-last alone, so BL-AU-02 goes overdue.
refuse() {
  echo "Refused to run the review: $1"
  notify "The weekly security review did not run: this copy of fortkeep is not exactly a signed release. If you didn't change it, reinstall fortkeep. Details: ~/Library/Logs/fortkeep-weekly.log"
  printf '%s\n' "The weekly security review did not run: this copy of fortkeep is not exactly a signed release." "$1" \
    "If you didn't change it, reinstall fortkeep. Details: ~/Library/Logs/fortkeep-weekly.log" | hand_on "fortkeep: the weekly review did not run"
  exit 1
}
gate="$(fortkeep_release_gate "$FORTKEEP_REPO" 2>&1)" || refuse "${gate#REFUSED: }"
[ -z "$gate" ] || echo "$gate"  # a downgrade warning
# launchd's PATH is bare: the review inspects the PATH of the person's interactive zsh, as a Terminal window has it,
# else their login shell's, else launchd's. It only adds tools (brew): the commands this script runs still come from
# the system folders first.
lp="$FORTKEEP_USER_PATH"
probed() {  # TYPE COUNT VALUES... — prints the shell's COUNT values, one per line, or fails: output start-up files print
  # around them is cut away, and a value with a newline in it makes the count wrong, so nothing is used
  local type="$1" n="$2" out
  shift 2
  out="$(fortkeep_shell_probe "$type" "echo fortkeep-start; printf '%s\n' $*; echo fortkeep-done")" || return 1
  printf '%s\n' "$out" | awk -v want="$n" '/^fortkeep-start$/ { on = 1; n = 0; next }
    /^fortkeep-done$/ { if (on) ok = (n == want); on = 0; next } on { v[++n] = $0 }
    END { if (!ok) exit 1; for (i = 1; i <= want; i++) print v[i] }'
}
folder() {  # VALUE — true when it names a folder: absolute, no control character, there
  case "$1" in /*) ;; *) return 1 ;; esac
  case "$1" in *[[:cntrl:]]*) return 1 ;; esac
  [ -d "$1" ]
}
# The PATH and the agents' config folders, when the person moved them (CLAUDE_CONFIG_DIR, CODEX_HOME): the review and
# the transcript redaction then see the tools and folders the person and their agents use. The login shell reads
# ~/.zshenv, ~/.zprofile and ~/.zlogin; most people set these, and put nvm, corepack, mise or volta on PATH, in ~/.zshrc,
# which only an interactive shell reads, so its value wins when it is sane. The interactive shell starts from the login
# shell's PATH, as a Terminal window's does after ~/.zprofile.
sane_path() { case "$1" in /*) case "$1" in *[[:cntrl:]]*) return 1 ;; esac ;; *) return 1 ;; esac; }  # VALUE
login="$(probed zsh-login 3 '"$PATH"' '"${CLAUDE_CONFIG_DIR:-}"' '"${CODEX_HOME:-}"')" || login=""
l="$(printf '%s\n' "$login" | sed -n 1p)"
sane_path "$l" && lp="$l"
FORTKEEP_USER_PATH="$lp"  # the PATH fortkeep_shell_probe starts the interactive shell with
if inter="$(probed zsh-interactive 3 '"$PATH"' '"${CLAUDE_CONFIG_DIR:-}"' '"${CODEX_HOME:-}"')"; then :; else
  inter=""; echo "PATH and agent config folders: an interactive zsh could not be read, so only the login shell's are used"
fi
l="$(printf '%s\n' "$inter" | sed -n 1p)"
sane_path "$l" && lp="$l"
FORTKEEP_USER_PATH="$lp"; PATH="$PATH:$lp"
for i in 1 2; do
  v="$(printf '%s\n' "$inter" | sed -n "$((i + 1))p")"
  folder "$v" || v="$(printf '%s\n' "$login" | sed -n "$((i + 1))p")"
  folder "$v" || continue
  if [ "$i" -eq 1 ]; then export CLAUDE_CONFIG_DIR="$v"; else export CODEX_HOME="$v"; fi
done
before="$(fails)"; before_err="$(errs)"
if app="$(fortkeep_app KnockKnock)"; then
  mkdir -p "$FORTKEEP_REPORTS/knockknock"
  tmp="$FORTKEEP_REPORTS/knockknock/scan.json.tmp"
  if fortkeep_timeout 900 open -n -W -a "$app" --stdout "$tmp" --args -whosthere -skipVT && jq -e . "$tmp" >/dev/null 2>&1; then
    mv -f "$tmp" "$FORTKEEP_REPORTS/knockknock/latest.json"
  else
    rm -f "$tmp"; echo "KnockKnock scan failed or gave no JSON"
  fi
fi
# Only with the person's opt-in (BL-SE-10's fix): redact secrets in coding agents' transcripts before the review
# counts them. The review then passes, so a banner says what was redacted: each was readable until now and needs
# revoking.
# The opt-in counts only as a plain file of the person's own, not a link, in a folder only they can write: anything
# else at that path was not made by the fix, so it redacts nothing and says so in the log.
M="$HOME/.config/fortkeep/transcript-scrub-weekly"
if { [ -e "$M" ] || [ -L "$M" ]; } && ! fortkeep_own_file "$M"; then
  echo "Transcripts: not redacted: $(fortkeep_tilde "$M") must be a file of yours, not a link, in a folder only you can write; BL-SE-10's fix writes it"
elif [ -e "$M" ]; then
  echo "Transcripts: redacting values that look like secrets"
  if out="$(fortkeep_timeout 2400 "$FORTKEEP_REPO/fixes/files/transcript-scrub.sh" apply 1800)"; then
    printf '%s\n' "$out"
    # The last line names the kinds, never a value: "Redacted 3 value(s) in 2 transcript file(s): 2 GitHub token(s), ...".
    said="$(printf '%s\n' "$out" | tail -n 1)"; n="$(printf '%s\n' "$said" | sed -n 's/^Redacted \([0-9]*\) value.*/\1/p')"
    kinds="$(printf '%s\n' "$said" | sed -n 's/^Redacted [0-9]* value(s) in [0-9]* transcript file(s): \([^;]*\).*/\1/p')"
    kinds="${kinds%.}"
    if [ "${n:-0}" -gt 0 ]; then
      # The review now passes, so this is the only word of it: a banner, and the notify program when there is one.
      msg="Redacted $n value(s) that looked like secrets from your coding agents' transcripts ($kinds). They were readable there until now: revoke those keys and tokens, and make new ones. Details: ~/Library/Logs/fortkeep-weekly.log"
      notify "$msg"
      printf '%s\n' "$msg" | hand_on "fortkeep: secrets redacted from agent transcripts"
    fi
  else
    echo "transcript redaction failed (exit $?)"
  fi
fi
if ! /usr/bin/env PATH="$lp" "$FORTKEEP_REPO/checks/run.sh" --weekly; then
  notify "The weekly security review could not finish. The reason is in ~/Library/Logs/fortkeep-weekly.log. To run it yourself, $open_it"
  printf '%s\n' "The weekly security review could not finish. The reason is in ~/Library/Logs/fortkeep-weekly.log." "To run it yourself, $open_it" \
    | hand_on "fortkeep: the weekly review could not finish"
  exit 1
fi
touch "$FORTKEEP_REPORTS/weekly-last" || { echo "could not record the review date" >&2; exit 1; }
new="$(comm -13 <(printf '%s\n' "$before" | sed '/^$/d') <(fails))"
if [ -n "$new" ]; then
  if urgent="$(titles urgent "$new")" && other="$(titles other "$new")"; then
    [ -z "$urgent" ] || notify "Signs of possible malware: $urgent. Turn off Wi-Fi now and don't type passwords. Then read $(fortkeep_tilde "$FORTKEEP_REPO")/docs/if-red.md for what to do next." "fortkeep: possible malware on this Mac"
    [ -z "$other" ] || notify "Newly failing: $other. To see why and fix it, $open_it"
  else
    echo "could not read the titles of the newly failing controls from $CONTROLS"
    notify "Newly failing: $(printf '%s\n' "$new" | paste -sd, - | sed 's/,/, /g'). To see why and fix it, $open_it"
  fi
fi
send_on "$new" "$(comm -13 <(printf '%s\n' "$before_err" | sed '/^$/d') <(errs))"
brew_report
echo "done"
