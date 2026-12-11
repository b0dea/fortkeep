#!/bin/bash -p
# Weekly update of this Mac's developer tools, run by the io.github.b0dea.fortkeep.weekly-update LaunchAgent (BL-AU-01):
# Homebrew formulae, nuclei's templates, the installed Safe Chain version and a list of macOS updates. Homebrew casks,
# uv's tools and global npm packages only when the person turns them on (ALSO): npm and uv upgrades run the packages'
# install scripts, and an app's installer may ask for an admin password. Never a project's own dependencies: each repo
# owns those. A step that fails is logged and named, and the rest still run. Each run is recorded for BL-AU-01 (STORE)
# with the steps that failed and those skipped, and a notification names the failed ones. The job itself never runs
# sudo; with casks on, an app's installer may ask for Touch ID or a password. Every tool's stdin is /dev/null and
# launchd gives it no terminal, so a typed password can't be asked for at all.
case $- in *p*) ;; *) exec /usr/bin/env -u BASH_ENV -u ENV /bin/bash -p "$0" "$@" ;; esac
case "$0" in */*) here="${0%/*}" ;; *) here=. ;; esac
. "$here/lib/common.sh"
fortkeep_clean_start "$0" "$@"
. "$here/lib/shells.sh"
. "$here/lib/repo.sh"
. "$here/lib/baselines.sh"
# Both beside the accepted baselines, where every agent guard refuses writes: an agent can't record a clean run or turn
# a step on.
STORE="$HOME/.config/fortkeep/weekly-update.json"
ALSO="$HOME/.config/fortkeep/weekly-update-also"
SC="$HOME/.safe-chain/bin/safe-chain"
SHIMS="$HOME/.safe-chain/shims"
AGE_VAR=SAFE_CHAIN_MINIMUM_PACKAGE_AGE_HOURS
LOG="$(fortkeep_tilde "$HOME/Library/Logs/fortkeep-weekly-update.log")"
STEP_TIMEOUT=3600
# No second `brew update` inside each brew command, and no hints in the log.
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ENV_HINTS=1
# Under launchd an outbound firewall such as Little Snitch knows only the system's curl and git: Homebrew's own curl
# formula is another program, whose prompt nobody sees, so its downloads would hang. Homebrew uses the system's.
export HOMEBREW_CURL_PATH=/usr/bin/curl HOMEBREW_GIT_PATH=/usr/bin/git
notify() {  # MESSAGE — a Notification Center banner; quotes and backslashes are escaped for AppleScript
  local m
  [ -z "${FORTKEEP_NO_NOTIFY:-}" ] || return 0
  m="$(printf '%s' "$1" | sed 's/[\\"]/\\&/g')"
  osascript -e "display notification \"$m\" with title \"fortkeep\"" >/dev/null 2>&1
}
failed=""; skipped=""
fail() { echo "FAILED: $1"; failed="$failed$1"$'\n'; }  # STEP — a failed step; the run goes on
skip() { echo "Skipped: $1"; skipped="$skipped$1"$'\n'; }  # WHAT — a step, or part of one, that didn't run, and why
why() { if [ "$1" -eq 142 ]; then echo "timed out"; else echo "exit $1"; fi; }  # EXIT_CODE — for a failed step's name
step() { echo; echo "== $1"; }
on_path() {  # NAME — the first NAME on the person's PATH, as their login shell finds it
  local d IFS=:
  for d in $lp; do
    case "$d" in /*) ;; *) continue ;; esac
    if [ -x "$d/$1" ] && [ ! -d "$d/$1" ]; then printf '%s\n' "$d/$1"; return 0; fi
  done
  return 1
}
tool() { fortkeep_timeout "$STEP_TIMEOUT" /usr/bin/env PATH="$lp" "$@" </dev/null; }  # CMD... — a tool of the person's


want=""  # the steps the person turned on in ALSO: casks, uv, npm
read_also() {
  local w
  step "Steps you turned on"
  if [ ! -e "$ALSO" ] && [ ! -L "$ALSO" ]; then
    echo "None: casks, uv and npm stay off (BL-AU-01's lesson says how to turn them on)"
    return 0
  fi
  # A file that turns something on must be the person's alone, in a folder theirs alone: a file of their own, not a
  # link, that nobody else can write.
  if ! { fortkeep_plain_store "${ALSO%/*}" "${ALSO##*/}" && [ -r "$ALSO" ] && [ -O "$ALSO" ] && [ -O "${ALSO%/*}" ] \
      && [ -z "$(find "$ALSO" "${ALSO%/*}" -prune -perm +022 2>/dev/null)" ]; }; then
    fail "casks, uv and npm: not run, as $(fortkeep_tilde "$ALSO") must be a file of your own that you can read and only you can write, not a link, in a folder only you can write"
    return 0
  fi
  # The words in its first 4096 bytes, each line up to a #.
  while IFS= read -r w; do
    case "$w" in
      casks|uv|npm) want="$want $w" ;; '') ;;
      *) echo "Ignored in $(fortkeep_tilde "$ALSO"): $(printf '%s' "$w" | tr -cd '[:alnum:]._-' | cut -c 1-40)" ;;
    esac
  done < <(head -c 4096 "$ALSO" | sed 's/#.*//' | tr -s '[:space:]' '\n')
  echo "Turned on:${want:- none}"
}
on() { case "$want " in *" $1 "*) return 0 ;; esac; return 1; }  # STEP — true when the person turned STEP on

homebrew() {
  local b="" c out rc up pinned outdated n held="" left="" casks
  step "Homebrew formulae"
  # Only where Homebrew installs itself, never a brew that happens to come first on the PATH.
  for c in /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if [ -x "$(fortkeep_path "$c")" ]; then b="$(fortkeep_path "$c")"; break; fi
  done
  [ -n "$b" ] || { skip "Homebrew: not installed"; return 0; }
  out="$(tool "$b" update 2>&1)"; rc=$?
  printf '%s\n' "$out" | tail -n 3
  [ "$rc" -eq 0 ] || fail "brew update ($(why "$rc"))"
  out="$(tool "$b" upgrade --formula 2>&1)"; up=$?
  printf '%s\n' "$out" | grep -E '^(==> Upgrading|Error|Warning)'
  [ "$up" -eq 0 ] || fail "brew upgrade --formula ($(why "$up"))"
  # A formula still outdated afterwards needs a manual step. Pinned ones are held back on purpose: listed, not a
  # failure. brew outdated prints a tap's formula as owner/tap/name and brew list --pinned prints name, so bare names
  # are compared.
  pinned="$(tool "$b" list --pinned 2>/dev/null)"
  if outdated="$(tool "$b" outdated --formula --quiet 2>/dev/null)"; then
    while IFS= read -r n; do
      n="${n##*/}"; [ -n "$n" ] || continue
      if printf '%s\n' "$pinned" | grep -qxF -- "$n"; then held="$held $n"; else left="$left $n"; fi
    done <<EOT
$outdated
EOT
    [ -z "$held" ] || echo "Pinned, not upgraded:$held"
    [ -z "$left" ] || fail "Homebrew formulae still outdated:$left"
  else
    fail "brew outdated (could not list what is left)"
  fi
  # Casks are apps, and an app's installer may ask for an admin password or Touch ID: upgraded only when the person
  # turned them on, and what is left is theirs to finish, so neither a failure nor a cask left outdated is a failed step.
  step "Homebrew casks"
  up=0
  if on casks; then
    out="$(tool "$b" upgrade --cask 2>&1)"; up=$?
    printf '%s\n' "$out" | grep -E '^(==> Upgrading|Error|Warning)'
  else echo "Not turned on: outdated casks are listed only"; fi
  casks="$(tool "$b" outdated --cask --quiet 2>/dev/null)"
  if [ -n "$casks" ]; then skip "Homebrew casks not upgraded: $(fortkeep_join "$casks"); run brew upgrade --cask in the Terminal app"
  elif [ "$up" -ne 0 ]; then skip "brew upgrade --cask ($(why "$up"))"; fi
}

safe_chain() {  # ARGS... — Safe Chain run as its own shims run it: safe-chain TOOL ARGS, with the shims off PATH so it
  # finds the real tool. Called directly, not through a shim: a shim that can't find safe-chain warns and runs the real
  # tool unprotected. It starts from the home folder with an empty environment on purpose: Safe Chain adds exclusions,
  # registries and a malware-list address from its own variables to the config file's that BL-SC-04 judged, npm takes
  # NO_PROXY and npm_config_* past Safe Chain's proxy, and Safe Chain reads a repo's .aikido file up from the working
  # folder. Add nothing back: only the person's age gate is passed on, which launchd's environment doesn't have.
  ( cd "$HOME" && fortkeep_timeout "$STEP_TIMEOUT" /usr/bin/env -i HOME="$HOME" USER="${USER:-}" LOGNAME="${LOGNAME:-}" \
      TMPDIR="${TMPDIR:-/tmp}" PATH="$noshims" "$AGE_VAR=$age" "$SC" "$@" </dev/null )
}
gated() {  # NAME TITLE ARGS... — NAME's upgrade through Safe Chain, only under the gate BL-SC-04 asks for
  local n="$1" title="$2" out rc c
  shift 2
  step "$title"
  FORTKEEP_USER_PATH="$lp" fortkeep_real_cmd "$n" >/dev/null || { skip "$title: $n is not on your PATH"; return 0; }
  [ -x "$SC" ] || { fail "$title: not run, as Safe Chain isn't installed (BL-SC-01)"; return 0; }
  ( cd "$HOME" ) 2>/dev/null || { fail "$title: not run, as your home folder can't be opened"; return 0; }
  fortkeep_age_gate_ok "$age" || { fail "$title: not run, as the package-age gate is not pinned at $FORTKEEP_MIN_AGE_HOURS hours or more: see BL-SC-04"; return 0; }
  # Safe Chain adds its config file's exclusions and registries to what the environment sets: BL-SC-04's test.
  c="$(fortkeep_safe_chain_config_weak)"
  case $? in
    0) fail "$title: not run, as $c adds exclusions, custom registries or another malware list to Safe Chain: see BL-SC-04"; return 0 ;;
    2) fail "$title: not run, as Safe Chain's config file $c can't be read: see BL-SC-04"; return 0 ;;
  esac
  out="$(safe_chain "$n" "$@" 2>&1)"; rc=$?
  # Safe Chain's malware-list lookup has had outages of a few minutes: one late retry before the step counts as failed.
  if [ "$rc" -ne 0 ] && [ "$rc" -ne 142 ] && printf '%s\n' "$out" | grep -qi 'timed out'; then
    echo "Safe Chain timed out; trying again in 2 minutes"; sleep 120
    out="$(safe_chain "$n" "$@" 2>&1)"; rc=$?
  fi
  # The exit code decides; the filter only trims the log.
  printf '%s\n' "$out" | sed '/^[[:space:]]*$/d' | tail -n 8
  [ "$rc" -eq 0 ] || fail "$title ($(why "$rc"))"
}

echo "weekly update $(date -u +%FT%TZ)"
# Anything running as this user can edit the scripts this job runs. Like a fix, it runs only from a copy that is exactly
# a signed release; otherwise it refuses and records no run, so BL-AU-01 goes overdue.
gate="$(fortkeep_release_gate "$FORTKEEP_REPO" 2>&1)" || {
  echo "Refused to run the update: ${gate#REFUSED: }"
  notify "The weekly update did not run: this copy of fortkeep is not exactly a signed release. If you didn't change it, reinstall fortkeep. Details: $LOG"
  exit 1
}
[ -z "$gate" ] || echo "$gate"  # a downgrade warning
# launchd's PATH is bare: tools are found on the person's login-shell PATH, which the same probe reads with their
# package-age gate. Without it no tool step runs, as a bare PATH would make installed tools look missing. The commands
# this script runs itself still come from the system folders first.
lp=""; age=""
# The age goes on one line whatever it holds, so an odd value is judged as the age gate, not as an unreadable shell.
snip='printf "P:%s\n" "$PATH"; printf "A:%s\n" "$(printf %s "${'"$AGE_VAR"'-}" | /usr/bin/tr "\n\r" "  ")"; echo fortkeep-done'
out="$(fortkeep_shell_probe zsh-login "$snip")" &&
  out="$(printf '%s\n' "$out" | awk '{ a = b; b = c; c = $0 } END { if (c == "fortkeep-done" && a ~ /^P:\// && b ~ /^A:/) { print a; print b } }')" &&
  { IFS= read -r lp; IFS= read -r age; } <<EOF
$out
EOF
lp="${lp#P:}"; age="${age#A:}"
case "$lp" in
  /*)
    noshims="$(printf '%s' "$lp" | awk -v s="$SHIMS" 'BEGIN { RS = ":" } $0 != s && $0 != s "/" { printf "%s%s", (n++ ? ":" : ""), $0 }')"
    # Resolved now, before an upgrade can change what the PATH's folders hold.
    nuclei="$(on_path nuclei)" || nuclei=""
    read_also
    homebrew
    if on uv; then gated uv "uv tools" tool upgrade --all; fi
    # Each global package within its major version, so an unattended run never takes a breaking release.
    if on npm; then gated npm "npm global packages" update -g; fi
    step "nuclei templates"
    if [ -n "$nuclei" ]; then
      out="$(tool "$nuclei" -update-templates 2>&1)"; rc=$?
      printf '%s\n' "$out" | grep -iE 'updated|latest|no new|error' | tail -n 3
      [ "$rc" -eq 0 ] || fail "nuclei templates ($(why "$rc"))"
    else skip "nuclei templates: nuclei is not installed"; fi ;;
  *)
    fail "could not read your login shell's PATH (zsh -lc failed or timed out)"
    skip "Homebrew, nuclei, casks, uv and npm: not run without your login shell's PATH" ;;
esac

# Safe Chain itself is not updated here: that would mean running a downloaded installer unattended (BL-AU-01's lesson).
step "Safe Chain"
if [ -x "$SC" ]; then
  v="$(fortkeep_timeout 60 "$SC" --version 2>/dev/null </dev/null | awk 'NF { v = $NF } END { print v }')"
  echo "Installed: ${v:-version unknown}. This job doesn't update Safe Chain; BL-AU-01's lesson says how."
else echo "Not installed (BL-SC-01)"; fi

step "macOS updates (listed only: installing one needs an admin password and a restart)"
out="$(fortkeep_timeout "$STEP_TIMEOUT" softwareupdate -l 2>&1 </dev/null)"; rc=$?
printf '%s\n' "$out" | grep -E '^\*|No new' | head -n 5
[ "$rc" -eq 0 ] || fail "macOS update list ($(why "$rc"))"

echo
if ! { fortkeep_plain_store "${STORE%/*}" "${STORE##*/}" "${STORE##*/}.tmp" && (umask 077; mkdir -p "${STORE%/*}") &&
       jq -nc --argjson t "$(date +%s)" --arg f "$failed" --arg s "$skipped" \
         '{time: $t, failed: ($f | split("\n") | map(select(length > 0))), skipped: ($s | split("\n") | map(select(length > 0)))}' > "$STORE.tmp" &&
       mv -f "$STORE.tmp" "$STORE"; } 2>/dev/null; then
  rm -f "$STORE.tmp" 2>/dev/null
  echo "Could not record this run in $(fortkeep_tilde "$STORE"): it or its folder isn't a plain file or folder, or can't be written"
  notify "The weekly update ran but could not record it, so fortkeep will report it as overdue. Details: $LOG"
  exit 1
fi
n="$(fortkeep_count "$failed")"
if [ "$n" -gt 0 ]; then
  notify "The weekly update could not finish $n step(s): $(fortkeep_join "$failed" ', '). Details: $LOG"
  echo "done: $n step(s) failed"
  exit 1
fi
echo "done"
