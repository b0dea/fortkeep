#!/bin/bash
# Runs a snippet in the person's real shells, the way scripts, IDEs and agents start them.
# The shells read the person's start-up files, so every probe has a timeout and no stdin.
FORTKEEP_SHELL_TIMEOUT="${FORTKEEP_SHELL_TIMEOUT:-10}"
# The lowest package-age gate, in hours, that BL-SC-04 accepts; the weekly update job needs it for npm and uv.
FORTKEEP_MIN_AGE_HOURS=48
fortkeep_age_gate_ok() { case "$1" in ''|*[!0-9]*) return 1 ;; esac; [ "$1" -ge "$FORTKEEP_MIN_AGE_HOURS" ]; }  # HOURS
# Safe Chain also reads its config file, the older ~/.aikido one when there is none, and adds the exclusions and
# registries there to the environment's; its malware list URL counts when the environment sets none
# (https://github.com/AikidoSec/safe-chain/blob/1.5.29/packages/safe-chain/src/config/configFile.js and settings.js,
# checked 2026-11-20). Only how many such entries there are leaves jq.
fortkeep_safe_chain_config_weak() {  # status 0, printing the file as ~/…, when Safe Chain's config file adds exclusions,
  # custom registries or another malware list; 2, printing it, when it can't be read as JSON; 1 when it adds none
  local cfg="$HOME/.safe-chain/config.json" n
  [ -e "$cfg" ] || cfg="$HOME/.aikido/config.json"
  [ -e "$cfg" ] || return 1
  n="$(jq -r 'if type == "object" then [(.malwareListBaseUrl | strings | select(length > 0)),
    ((.npm, .pip) | objects | (.customRegistries, .minimumPackageAgeExclusions) | arrays | .[] | strings | select(length > 0))] | length
    else 0 end' "$cfg" 2>/dev/null)"
  case "$n" in
    ''|*[!0-9]*) fortkeep_tilde "$cfg"; return 2 ;;
    0) return 1 ;;
    *) fortkeep_tilde "$cfg"; return 0 ;;
  esac
}

fortkeep_shell_types() {  # the shell types that count on this Mac, one per line
  printf '%s\n' zsh-login zsh clean-zsh-login zsh-interactive
  if [ -f "$HOME/.bashrc" ] || [ -f "$HOME/.bash_profile" ] || [ -f "$HOME/.profile" ]; then
    printf '%s\n' bash-login bash
  fi
}

fortkeep_shell_probe() {  # TYPE SNIPPET — prints the snippet's stdout; 142 = timed out
  local t="$FORTKEEP_SHELL_TIMEOUT" clean mine
  clean=(/usr/bin/env -i HOME="$HOME" USER="${USER:-}" LOGNAME="${LOGNAME:-${USER:-}}" TERM=dumb)
  mine=(/usr/bin/env PATH="$FORTKEEP_USER_PATH")  # the shells inherit the person's PATH, not the one fortkeep runs with
  case "$1" in
    zsh-login) fortkeep_timeout "$t" "${mine[@]}" /bin/zsh -lc "$2" ;;
    zsh) fortkeep_timeout "$t" "${mine[@]}" /bin/zsh -c "$2" ;;
    clean-zsh-login) fortkeep_timeout "$t" "${clean[@]}" /bin/zsh -lc "$2" ;;
    bash-login) fortkeep_timeout "$t" "${clean[@]}" /bin/bash -lc "$2" ;;
    bash) fortkeep_timeout "$t" "${mine[@]}" /bin/zsh -c 'exec /bin/bash -c "$1"' zsh "$2" ;;
    # Inside $( ) an interactive zsh can print nothing without a TERM; stdin from /dev/null keeps it off the terminal.
    zsh-interactive) fortkeep_timeout "$t" "${mine[@]}" DISABLE_AUTO_UPDATE=true TERM=dumb /bin/zsh -ic "$2" ;;
    *) return 2 ;;
  esac </dev/null 2>/dev/null
}

fortkeep_shell_label() {
  case "$1" in
    zsh-login) echo "zsh -lc" ;; zsh) echo "zsh -c" ;; clean-zsh-login) echo "env -i zsh -lc" ;;
    bash-login) echo "bash -lc" ;; bash) echo "bash -c" ;; zsh-interactive) echo "interactive zsh" ;;
    *) echo "$1" ;;
  esac
}
