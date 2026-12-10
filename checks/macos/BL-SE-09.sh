#!/bin/bash
. "$(dirname "$0")/../lib/common.sh"
ID=BL-SE-09
# Why each file counts:
#   git's store helper keeps passwords unencrypted on disk — https://git-scm.com/docs/git-credential-store
#   docker login keeps base64 in config.json unless a credential store is set — https://docs.docker.com/reference/cli/docker/login/
#   stealers harvest ~/.npmrc and ~/.git-credentials — https://research.jfrog.com/post/bitwarden-cli-hijack/,
#     https://endorlabs.com/learn/sandworm-mode-dissecting-a-multi-stage-npm-supply-chain-attack
found=""; notes=""; unread=""
add() { found="$found$1"$'\n'; }   # "FILE: KEY" — a file and a key name, never a value
note() { notes="$notes${notes:+; }$1"; }
skip() { unread="$unread$1"$'\n'; }   # a file that could not be read: never a PASS
usable() {  # FILE — true when it exists, is outside every private folder and can be read; else says why
  [ -e "$1" ] || [ -L "$1" ] || return 1
  if fortkeep_is_private "$1"; then note "a private folder was excluded"; return 1; fi
  [ -r "$1" ] || { skip "$(fortkeep_tilde "$1")"; return 1; }
}
lit() {  # FILE KEYS — adds FILE: KEY for each key in KEYS (a regex) that holds a literal value. An empty value or one
  # that is only an ${ENV_VAR} reference is not a credential. npm puts the registry before the key (//host/:_authToken).
  local out key
  usable "$1" || return 0
  out="$(KEYS="$2" /usr/bin/perl -e '
    open(my $h, "<", $ARGV[0]) or exit 2; my $re = $ENV{KEYS};
    while (<$h>) {
      next if /^\s*[#;]/;
      next unless /^\s*(?:\S*:)?($re)\s*[=:]\s*(.*?)\s*$/;
      my ($k, $v) = ($1, $2); $v =~ s/^(["\x27])(.*)\1$/$2/;
      print "$k\n" unless $v eq "" || $v =~ /^\$\{[^}]*\}$/;
    }' "$1")" || { skip "$(fortkeep_tilde "$1")"; return 0; }
  while IFS= read -r key; do [ -z "$key" ] || add "$(fortkeep_tilde "$1"): $key"; done <<EOF2
$(printf '%s\n' "$out" | sort -u)
EOF2
}

lit "$HOME/.npmrc" '_authToken|_auth|_password'
lit "$HOME/.yarnrc.yml" 'npmAuthToken|npmAuthIdent'
lit "$HOME/.pypirc" 'password'
lit "$HOME/.cargo/credentials.toml" 'token'
lit "$HOME/.cargo/credentials" 'token'

# git-credential-store files: any content is a stored login.
seen=""
for f in "$HOME/.git-credentials" "$HOME/.config/git/credentials" ${XDG_CONFIG_HOME:+"$XDG_CONFIG_HOME/git/credentials"}; do
  case "$seen" in *"|$f|"*) continue ;; esac; seen="$seen|$f|"
  usable "$f" && [ -s "$f" ] && add "$(fortkeep_tilde "$f"): stored logins"
done

if usable "$HOME/.netrc"; then
  grep -Eq '(^|[[:space:]])password[[:space:]]+[^[:space:]]' "$HOME/.netrc" 2>/dev/null; rc=$?
  if [ "$rc" -eq 0 ]; then add "$(fortkeep_tilde "$HOME/.netrc"): password"
  elif [ "$rc" -gt 1 ]; then skip "$(fortkeep_tilde "$HOME/.netrc")"; fi
fi

# Docker: an auth entry holds base64 of user:password. A credential store only stops docker writing new ones; it never
# removes one written earlier, so every non-empty entry counts. Only the count is read out.
d="$HOME/.docker/config.json"
if usable "$d"; then
  if n="$(jq -r '[(.auths // {}) | to_entries[] | select((.value | type) == "object" and ((.value.auth // "") != ""))] | length' "$d" 2>/dev/null)"; then
    [ "$n" -gt 0 ] && add "$(fortkeep_tilde "$d"): auth ($n login(s))"
  else
    skip "$(fortkeep_tilde "$d")"
  fi
fi

# A global git config that stores passwords in plain text, in any credential.helper or URL-scoped credential.<url>.helper
# (included files too). Only "store" is reported, never the URL. /usr/bin/git without the Command Line Tools would open
# their install dialog, so it isn't run.
g="$(command -v git 2>/dev/null)"
if [ -z "$g" ] || fortkeep_needs_clt "$g"; then
  note "git isn't usable here, so credential.helper wasn't looked at"
else
  helpers="$("$g" config --global --includes --get-regexp '^credential\..*helper$' 2>/dev/null)"; rc=$?
  if [ "$rc" -gt 1 ]; then skip "global git config"
  elif printf '%s\n' "$helpers" | sed 's/^[^[:space:]]*[[:space:]]*//' | grep -Eq '^[[:space:]]*([^[:space:]]*/)?(git-credential-)?store([[:space:]]|$)'; then
    add "global git config: credential helper store"
  fi
fi

found="$(printf '%s' "$found" | sed '/^$/d')"
n="$(fortkeep_count "$found")"
unread="$(printf '%s' "$unread" | sed '/^$/d')"
if [ "$n" -gt 0 ] && [ -n "$unread" ]; then note "Could not read: $(fortkeep_join "$unread" ', ')"; fi
if [ "$n" -gt 0 ]; then
  fortkeep_result "$ID" FAIL "$n plaintext credential(s) stored on this Mac" "$(fortkeep_join "$found" '; ')${notes:+. $notes}"
elif [ -n "$unread" ]; then
  fortkeep_result "$ID" ERROR "Could not read: $(fortkeep_join "$unread" ', ')" "$notes"
else
  fortkeep_result "$ID" PASS "No plaintext registry, git or docker credentials found" "$notes"
fi
