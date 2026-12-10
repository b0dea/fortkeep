#!/bin/bash
. "$(dirname "$0")/../lib/common.sh"
. "$(dirname "$0")/../lib/baselines.sh"
ID=BL-OS-06
ports="22 3283 5900 445 548"
listening=""; undecided=""
read_ok=1; socks="$(fortkeep_listen_sockets)" || { read_ok=0; undecided="netstat gave no output"; }
while IFS="$(printf '\t')" read -r _ port _; do
  [ -n "$port" ] || continue
  case " $ports " in *" $port "*) ;; *) continue ;; esac
  case " $listening " in *" $port "*) ;; *) listening="$listening $port" ;; esac
done <<EOF2
$socks
EOF2
if air="$(defaults -currentHost read com.apple.controlcenter AirplayReceiverEnabled 2>&1)"; then :
else
  if fortkeep_defaults_unset "$air"; then air=1; else air=unknown; undecided="${undecided:+$undecided; }could not read AirPlay Receiver setting"; fi
fi
# Remote Login that takes only SSH keys is a door with a lock, and people need it to reach their Mac. sshd -G prints
# the settings in force without root; when it can't, or a password still gets you in, Remote Login counts as open.
ssh_keys_only() {
  local c f; c="$(sshd -G 2>/dev/null)" || return 1
  printf '%s\n' "$c" | awk '{ k = tolower($1); v = tolower($2) } k == "passwordauthentication" { p = v } k == "kbdinteractiveauthentication" { i = v }
    END { exit !(p == "no" && i == "no") }' || return 1
  # sshd -G leaves Match blocks out: one that turns a password back on for some users or addresses still lets one in.
  for f in "$(fortkeep_path /etc/ssh/sshd_config)" "$(fortkeep_path /etc/ssh/sshd_config.d)"/*; do
    [ -e "$f" ] || continue
    [ -r "$f" ] || return 1
    awk '{ gsub(/=/, " "); k = tolower($1); v = tolower($2) } k == "match" { m = 1; next }
      m && v == "yes" && (k == "passwordauthentication" || k == "kbdinteractiveauthentication" || k == "challengeresponseauthentication") { bad = 1 }
      END { exit bad }' "$f" || return 1
  done
  return 0
}
names=""; ssh_note=""
for p in $listening; do
  case $p in
    22) if ssh_keys_only; then ssh_note="Remote Login is on and takes SSH keys only, no passwords"; continue; fi
        n="Remote Login (or make it keys-only: PasswordAuthentication no and KbdInteractiveAuthentication no in /etc/ssh/sshd_config.d/)" ;;
    3283|5900) n="Screen Sharing / Remote Management" ;; 445|548) n="File Sharing" ;;
  esac
  case "$names" in *"$n"*) ;; *) names="$names, $n" ;; esac
done
case "$air" in 0|unknown) ;; *) names="$names, AirPlay Receiver" ;; esac
names="${names#, }"
case "$air" in 0) as=off ;; unknown) as=unknown ;; *) as=on ;; esac
lp="${listening:- none}"; [ "$read_ok" -eq 1 ] || lp=" unknown"
ev="sharing ports listening:$lp; AirPlay Receiver: $as"
# A sharing service found on is a FAIL even when the other half couldn't be read.
if [ -n "$names" ]; then fortkeep_result "$ID" FAIL "$ev" "Turn off: $names (System Settings → General → Sharing, and General → AirDrop & Handoff)${undecided:+. Undecided: $undecided}"
elif [ -n "$undecided" ]; then fortkeep_result "$ID" ERROR "$undecided" "$ev"
else fortkeep_result "$ID" PASS "$ev" "$ssh_note"; fi
