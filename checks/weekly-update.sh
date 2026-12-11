#!/bin/bash -p
# Weekly update of this Mac's developer tools, run by the io.github.b0dea.fortkeep.weekly-update LaunchAgent (BL-AU-01):
# Homebrew, uv's tools and global npm packages through Safe Chain, nuclei's templates, and a list of macOS updates.
# Never a project's own dependencies: each repo owns those. A step that fails is logged and named, and the rest still
# run. Each run is recorded for BL-AU-01, and a notification names the steps that failed.
case $- in *p*) ;; *) exec /usr/bin/env -u BASH_ENV -u ENV /bin/bash -p "$0" "$@" ;; esac
case "$0" in */*) here="${0%/*}" ;; *) here=. ;; esac
. "$here/lib/common.sh"
fortkeep_clean_start "$0" "$@"
. "$here/lib/shells.sh"
. "$here/lib/repo.sh"
. "$here/lib/baselines.sh"
# Kept beside the accepted baselines, where every agent guard refuses writes: an agent can't record a clean run.
STORE="$HOME/.config/fortkeep/weekly-update.json"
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
failed=""
fail() { echo "FAILED: $1"; failed="$failed$1"$'\n'; }  # STEP — record a failed step; the run goes on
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

echo "weekly update $(date -u +%FT%TZ)"
# Anything running as this user can edit the scripts this job runs. Like a fix, it runs only from a copy that is exactly
# a signed release; otherwise it refuses and records no run, so BL-AU-01 goes overdue.
gate="$(fortkeep_release_gate "$FORTKEEP_REPO" 2>&1)" || {
  echo "Refused to run the update: ${gate#REFUSED: }"
  notify "The weekly update did not run: this copy of fortkeep is not exactly a signed release. If you didn't change it, reinstall fortkeep. Details: $LOG"
  exit 1
}
[ -z "$gate" ] || echo "$gate"  # a downgrade warning
# launchd's PATH is bare: the tools are found on the person's login-shell PATH, or launchd's if that shell can't be
# read. The commands this script runs itself still come from the system folders first.
lp="$FORTKEEP_USER_PATH"
out="$(fortkeep_shell_probe zsh-login 'printf "%s\n" "$PATH"; echo fortkeep-done')" && l="$(printf '%s\n' "$out" | awk '{p=l; l=$0} END{if (l == "fortkeep-done") print p}')"
case "$l" in /*) lp="$l" ;; esac
FORTKEEP_USER_PATH="$lp"

step "Homebrew"
if b="$(on_path brew)"; then
  out="$(tool "$b" update 2>&1)"; rc=$?
  printf '%s\n' "$out" | tail -n 3
  [ "$rc" -eq 0 ] || fail "brew update ($(why "$rc"))"
  out="$(tool "$b" upgrade 2>&1)"; up=$?
  printf '%s\n' "$out" | grep -E '^(==> Upgrading|Error|Warning)'
  # What is still outdated afterwards usually needs an admin password (some casks) or a manual step. Pinned formulae
  # are held back on purpose: listed, not a failure. brew outdated prints a tap's formula as owner/tap/name and brew
  # list --pinned prints name, so bare names are compared.
  pinned="$(tool "$b" list --pinned 2>/dev/null)"
  if outdated="$(tool "$b" outdated --quiet 2>/dev/null)"; then
    held=""; left=""
    while IFS= read -r n; do
      n="${n##*/}"; [ -n "$n" ] || continue
      if printf '%s\n' "$pinned" | grep -qxF -- "$n"; then held="$held $n"; else left="$left $n"; fi
    done <<EOF
$outdated
EOF
    [ -z "$held" ] || echo "Pinned, not upgraded:$held"
    if [ -n "$left" ]; then fail "Homebrew still outdated:$left"
    elif [ "$up" -ne 0 ]; then fail "brew upgrade ($(why "$up"))"; fi
  else
    fail "brew outdated (could not list what is left)"
    [ "$up" -eq 0 ] || fail "brew upgrade ($(why "$up"))"
  fi
else echo "Skipped: Homebrew is not installed"; fi

gated() {  # NAME TITLE ARGS... — the upgrade, only through Safe Chain's shim for NAME, so it passes Safe Chain's
  # malware and package-age checks; skipped, with the reason, when it wouldn't
  local n="$1" title="$2" shim="$HOME/.safe-chain/shims/$1" p out rc
  shift 2
  step "$title"
  fortkeep_real_cmd "$n" >/dev/null || { echo "Skipped: $n is not on your PATH"; return 0; }
  [ -x "$shim" ] || { echo "Skipped: Safe Chain isn't installed, and without it this upgrade would skip its malware and package-age checks (BL-SC-01)"; return 0; }
  p="$(on_path "$n")"
  [ "$p" = "$shim" ] || { echo "Skipped: $n on your PATH is $(fortkeep_tilde "$p"), not Safe Chain's shim (BL-SC-02)"; return 0; }
  out="$(tool "$shim" "$@" 2>&1)"; rc=$?
  # Safe Chain's malware-list lookup has had outages of a few minutes: one late retry before the step counts as failed.
  if [ "$rc" -ne 0 ] && [ "$rc" -ne 142 ] && printf '%s\n' "$out" | grep -qi 'timed out'; then
    echo "Safe Chain timed out; trying again in 2 minutes"; sleep 120
    out="$(tool "$shim" "$@" 2>&1)"; rc=$?
  fi
  # The exit code decides; the filter only trims the log.
  printf '%s\n' "$out" | sed '/^[[:space:]]*$/d' | tail -n 8
  [ "$rc" -eq 0 ] || fail "$title ($(why "$rc"))"
}
gated uv "uv tools" tool upgrade --all
# Every global package, each within its major version, so an unattended run never takes a breaking release (npm
# install -g npm@latest could move npm past what this Node supports).
gated npm "npm global packages" update -g

step "nuclei templates"
if n="$(on_path nuclei)"; then
  out="$(tool "$n" -update-templates 2>&1)"; rc=$?
  printf '%s\n' "$out" | grep -iE 'updated|latest|no new|error' | tail -n 3
  [ "$rc" -eq 0 ] || fail "nuclei templates ($(why "$rc"))"
else echo "Skipped: nuclei is not installed"; fi

# Safe Chain itself is not updated here: that would mean running a downloaded installer unattended (BL-AU-01's lesson).
step "Safe Chain"
sc="$HOME/.safe-chain/bin/safe-chain"
if [ -x "$sc" ]; then
  v="$(tool "$sc" --version 2>/dev/null | awk 'NF { v = $NF } END { print v }')"
  echo "Installed: ${v:-version unknown}. This job doesn't update Safe Chain; BL-AU-01's lesson says how."
else echo "Not installed (BL-SC-01)"; fi

step "macOS updates (listed only: installing one needs an admin password and a restart)"
out="$(fortkeep_timeout "$STEP_TIMEOUT" softwareupdate -l 2>&1 </dev/null)"; rc=$?
printf '%s\n' "$out" | grep -E '^\*|No new' | head -n 5
[ "$rc" -eq 0 ] || fail "macOS update list ($(why "$rc"))"

echo
if ! { fortkeep_plain_store "${STORE%/*}" "${STORE##*/}" "${STORE##*/}.tmp" && (umask 077; mkdir -p "${STORE%/*}") &&
       printf '%s' "$failed" | jq -Rnc --argjson t "$(date +%s)" '{time: $t, failed: [inputs | select(length > 0)]}' > "$STORE.tmp" &&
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
