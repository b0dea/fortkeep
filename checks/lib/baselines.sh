#!/bin/bash
# What `checks/baseline.sh accept` records and GD-RT-01 / GD-RT-02 / GD-AI-01 compare with it. Source it, don't run it.

# Accepted baselines live outside the clone, where the agent guards and the managed settings already deny every edit.
fortkeep_baseline_dir() { printf '%s\n' "$HOME/.config/fortkeep/baseline"; }

fortkeep_plain_store() {  # DIR [FILE...] — true when DIR is absent or a real folder, and each FILE in it absent or a plain file
  local d="$1" f
  shift
  [ ! -L "$d" ] && { [ ! -e "$d" ] || [ -d "$d" ]; } || return 1
  for f in "$@"; do [ ! -L "$d/$f" ] && { [ ! -e "$d/$f" ] || [ -f "$d/$f" ]; } || return 1; done
}
# A file that makes something run unattended (the notify program, the update job's opt-in, the weekly redaction
# opt-in) counts only when the person alone can have put it there.
fortkeep_own_file() {  # FILE — true when it is a plain file of the person's own, not a link, that only they can write, in a folder the same
  fortkeep_plain_store "${1%/*}" "${1##*/}" && [ -f "$1" ] && [ -O "$1" ] && [ -O "${1%/*}" ] \
    && [ -z "$(find "$1" "${1%/*}" -prune -perm +022 2>/dev/null)" ]
}

fortkeep_baseline_safe() {  # true when the baseline folder and its parent are absent or real folders, and each baseline absent or a plain file
  local d; d="$(fortkeep_baseline_dir)"
  fortkeep_plain_store "${d%/*}" && fortkeep_plain_store "$d" knockknock.json listeners.txt control-files.txt
}

fortkeep_baseline_ready() {  # ID FILE WHAT [NOTE_END] — true when FILE is an accepted baseline that can be read; else prints the FAIL or ERROR
  if ! fortkeep_baseline_safe; then
    fortkeep_result "$1" ERROR "Your baselines aren't plain files in a plain folder" "$(fortkeep_tilde "$(fortkeep_baseline_dir)") or a file in it is a symlink or not a file: look at it before you accept again${4:-}"
  elif [ ! -f "$2" ]; then
    fortkeep_result "$1" FAIL "No accepted baseline yet" "Review $3, then run checks/baseline.sh accept yourself in the Terminal app${4:-}"
  elif [ ! -r "$2" ]; then
    fortkeep_result "$1" ERROR "Could not read your baseline" "$(fortkeep_tilde "$2") is not readable${4:-}"
  else return 0; fi
  return 1
}

fortkeep_baseline_new() {  # BASEFILE CURRENT — the lines of CURRENT that BASEFILE doesn't have, sorted; blank lines never count
  LC_ALL=C comm -13 <(sed '/^$/d' "$1" | LC_ALL=C sort -u) <(printf '%s\n' "$2" | sed '/^$/d' | LC_ALL=C sort -u)
}

fortkeep_knockknock_paths() { jq -r '[.. | objects | .path? | strings] | unique[]' "$1" 2>/dev/null; }  # SCAN_JSON — every item's path, once

# fortkeep_listen_sockets [all] — "ADDRESS<TAB>PORT<TAB>PROGRAM<TAB>PID" per TCP socket listening on an address other
# than loopback (127.*, ::1, anything on lo0); with all, on loopback too. netstat -anv lists every process's sockets
# without root (lsof only your own), each with its process:pid, or (macOS before 15, and 15.8 again) only a pid column,
# named from ps, which also lists every process without root. With neither column it returns non-zero. PID is empty
# when netstat names none.
fortkeep_listen_sockets() {
  local out ps="" all="${1:-}"
  out="$(netstat -anv -p tcp 2>/dev/null)" || return 1
  case " $(printf '%s\n' "$out" | grep '^Proto' | tr -s ' \t' '  ') " in
    *' process:pid '*) ;;
    *' pid '*) ps="$(ps -axo pid=,ucomm= 2>/dev/null)" || return 1 ;;
    *) return 1 ;;
  esac
  printf '%s\n' "$out" | FORTKEEP_PS="$ps" FORTKEEP_ALL="$all" /usr/bin/perl -ne '
    BEGIN { our %n = map { /^\s*(\d+)\s+(.*?)\s*$/ ? ($1, $2) : () } split /\n/, $ENV{FORTKEEP_PS} }
    our (%n, $pi);
    # The header splits "Local Address" and "Foreign Address" into two words each; a LISTEN row has one each.
    if (/^Proto/) { my @h = split; ($pi) = grep { $h[$_] eq "pid" } 0..$#h; $pi -= 2 if defined $pi; next }
    my @f = split; next unless @f > 5 && $f[0] =~ /^tcp/ && $f[5] eq "LISTEN";
    my ($addr, $port) = $f[3] =~ /^(.*)\.([^.]*)$/ or next;
    next if $ENV{FORTKEEP_ALL} ne "all" && ($addr =~ /^127\./ || $addr eq "::1" || $addr =~ /%lo0$/);
    my ($name, $pid) = ("", "");
    if (defined $pi) { if (defined $f[$pi] && $f[$pi] =~ /^\d+$/) { $pid = $f[$pi]; $name = $n{$pid} } }
    else { ($name, $pid) = /LISTEN(?:\s+\d+)*\s+(.+?):(\d+)\s/ }
    $name = "unknown" unless defined $name && length $name;
    $pid = "" unless defined $pid;
    $name =~ s/[\x00-\x1f\x7f]//g;  # names come from the Mac being checked: no control characters (tabs included)
    print "$addr\t$port\t$name\t$pid\n";'
}

# fortkeep_listeners — the programs listening beyond loopback, one name per line, each once. Keyed by program name, not
# port: Tailscale, AirPlay and dev servers pick a new port each time.
fortkeep_listeners() {
  local s
  s="$(fortkeep_listen_sockets)" || return 1
  printf '%s\n' "$s" | cut -f3 | sed '/^$/d' | LC_ALL=C sort -u
}

# fortkeep_control_files — the files that enforce the agent controls, "KIND<TAB>PATH" each once, then a "!skipped" line
# when a private folder was left out. KIND is claude for a personal Claude settings file, mcp for a Claude state
# file (~/.claude.json) whose user-scope MCP servers count, plugins and sources for Claude Code's lists of installed
# plugins and of where plugins come from, else file. Accounts that share one plugins folder share its lists: each
# counts once, under its physical path.
fortkeep_control_files() {
  local m d s r p oc scan settings="" roots="" lists=""
  m="$(fortkeep_managed_settings)"; oc="$(fortkeep_opencode_dir)"
  scan="$(fortkeep_claude_scan)"
  while IFS= read -r d; do
    case "$d" in ''|'!skipped') continue ;; esac
    for s in "$d/settings.json" "$d/settings.local.json"; do
      [ -f "$s" ] && settings="$settings$s"$'\n'
    done
    if p="$(cd "$d/plugins" 2>/dev/null && pwd -P)"; then
      if fortkeep_private_physical "$p"; then lists="$lists!skipped"$'\n'; else
        [ -f "$p/installed_plugins.json" ] && lists="${lists}plugins"$'\t'"$p/installed_plugins.json"$'\n'
        [ -f "$p/known_marketplaces.json" ] && lists="${lists}sources"$'\t'"$p/known_marketplaces.json"$'\n'
        roots="$roots$(fortkeep_plugin_roots "$d")"$'\n'
      fi
    fi
  done <<EOF
$scan
EOF
  {
    case "$scan" in *'!skipped'*) printf '!skipped\n' ;; esac
    [ -f "$m" ] && printf 'file\t%s\n' "$m"
    printf '%s' "$settings" | awk '{ print "claude\t" $0 }'
    printf '%s' "$lists"
    fortkeep_claude_states | awk '{ print "mcp\t" $0 }'
    # Every hook script the managed and personal settings run, for any event, and each enabled plugin's.
    { [ -f "$m" ] && printf '%s\n' "$m"; printf '%s' "$settings"; } | while IFS= read -r s; do
      fortkeep_hook_scripts "$s"
    done | awk '{ print "file\t" $0 }'
    printf '%s' "$roots" | while IFS= read -r r; do
      [ -n "$r" ] || continue
      if fortkeep_is_private "$r" || fortkeep_private_physical "$(fortkeep_realpath "$r")"; then printf '!skipped\n'; continue; fi  # a private plugin folder is never opened
      [ -f "$r/hooks/hooks.json" ] || continue
      printf 'file\t%s\n' "$r/hooks/hooks.json"
      FORTKEEP_PLUGIN_ROOT="$r" fortkeep_hook_scripts "$r/hooks/hooks.json" | awk '{ print "file\t" $0 }'
    done
    {
      printf '%s\n' "$HOME/.codex/hooks.json" "$(fortkeep_path /etc/codex/requirements.toml)" "$oc/opencode.json" "$oc/opencode.jsonc" \
        "$(fortkeep_zed_settings)" "$HOME/.cursor/hooks.json" "$HOME/.safe-chain/bin/safe-chain" \
        "$HOME/.zshenv" "$HOME/.zprofile" "$HOME/.zshrc" "$HOME/.zlogin" "$HOME/.bashrc" "$HOME/.bash_profile" "$HOME/.profile" \
        "$HOME/.gitconfig" "$HOME/.config/fortkeep/path-front.sh" "$HOME/.local/bin/git-scan-new-files" \
        "$HOME/.npmrc" "$HOME/.yarnrc" "$HOME/.yarnrc.yml" "$HOME/Library/Preferences/pnpm/rc" "$HOME/.bunfig.toml" \
        "$HOME/.pip/pip.conf" "$HOME/.config/pip/pip.conf" "$HOME/Library/Application Support/pip/pip.conf" "$HOME/.config/uv/uv.toml" \
        "$HOME/.safe-chain/shims/"*
      fortkeep_codex_rules; fortkeep_opencode_plugins
    } | while IFS= read -r s; do [ -f "$s" ] && printf 'file\t%s\n' "$s"; done
  } | awk '!s[$0]++' | while IFS=$'\t' read -r kind s; do
    if [ "$kind" = '!skipped' ] || fortkeep_is_private "$s"; then printf '!skipped\n'; else printf '%s\t%s\n' "$kind" "$s"; fi
  done | awk '$0 != "!skipped" { print; next } { skipped = 1 } END { if (skipped) print "!skipped" }'
  return 0
}

# fortkeep_plugin_list KIND FILE — what counts of a Claude Code plugin list, as one line of JSON; fails when it can't be
# read. Of installed_plugins.json (plugins): each plugin, for whom it is installed and where it loads from. Of
# known_marketplaces.json (sources): where each marketplace comes from and where its copy is. A plugin in its usual
# place, this plugins folder's cache/MARKETPLACE/NAME/VERSION, reads the same for every version: Claude Code updates
# plugins by itself, and an alert at each update would hide the one that matters. Any other place counts as written,
# even one that leads here now: a link can lead elsewhere later, and Claude Code doesn't resolve a path as the shell does.
fortkeep_plugin_list() {
  local d p own='[]'
  d="$(fortkeep_realpath "${2%/*}")"; [ -n "$d" ] || return 1
  # This folder as each Claude config folder that has it spells it: accounts that share it by a link each write their own.
  while IFS= read -r p; do
    [ -d "$p/plugins" ] && [ "$(fortkeep_realpath "$p/plugins")" = "$d" ] || continue
    own="$(jq -c --arg p "$p/plugins" '. + [$p]' <<<"$own")"
  done <<EOF
$(printf '%s\n' "$HOME/.claude" "$HOME"/.claude-*; fortkeep_claude_dirs)
EOF
  jq -ceS --arg kind "$1" --argjson own "$own" '
    def usual($at; $tail): . as $p | type == "string" and any($own[]; (. + $at) as $o | ($p | startswith($o)) and ($p[($o | length):] | test($tail)));
    if $kind == "plugins" then
      .plugins // {} | to_entries | map((.key | split("@")) as $k | .key as $id | (.value | if type == "array" then .[] else . end)
        | if type != "object" then {id: $id, entry: .} else
            {id: $id, scope: (.scope // "user"), project: .projectPath, from: (.installPath
              | if usual("/cache/" + $k[-1] + "/" + ($k[:-1] | join("@")) + "/"; "^(?!\\.\\.?$)[^/]+$") then "usual" else {path: .} end)} end) | unique
    else
      with_entries(.key as $id | .value |= if type != "object" then . else
        {source, from: (.installLocation | if usual("/marketplaces/" + $id; "^$") then "usual" else {path: .} end)} end)
    end' "$2" 2>/dev/null
}

# Stdin's "PATH<TAB>KIND<TAB>HASH" lines with a file of a cached Claude Code plugin named without its version, under its
# plugins folder's physical path: an update moves each file to a new folder, and what counts is whether the code a
# hook runs changed. Two versions in use at once are one line with both hashes.
fortkeep_control_names() {
  /usr/bin/perl -MCwd=abs_path -F'\t' -lane '
    BEGIN { $home = abs_path($ENV{HOME}) // $ENV{HOME} }
    if ($F[1] eq "file" && $F[0] =~ m{^(/.*/plugins)/cache/([^/]+/[^/]+)/[^/]+/(.+)$}) {
      my ($p, $n, $f) = ($1, $2, $3); my $r = $real{$p} //= abs_path($p) // $p; $r =~ s{^\Q$home\E(?=/)}{$ENV{HOME}};
      $F[0] = "$r/cache/$n/*/$f";
    }
    print join "\t", @F' | LC_ALL=C sort -u | awk -F'\t' '
      $1 FS $2 == k { h = (h == "unreadable" || $3 == "unreadable") ? "unreadable" : h "," $3; next }
      k != "" { print k FS h } { k = $1 FS $2; h = $3 } END { if (k != "") print k FS h }'
}

# fortkeep_control_hashes — reads fortkeep_control_files' lines; "PATH<TAB>KIND<TAB>SHA256" per control file, sorted, the hash
# "unreadable" when the file can't be read, and "release:" before it for a file that is this release's own copy (the scan
# hook and the PATH file fortkeep installs and refreshes). Of a personal Claude settings file only what steers the agent counts
# (hooks, permissions, disableAllHooks, enabled plugins, env, and the keys that run a command); of ~/.claude.json
# only its user-scope mcpServers: the rest of each changes for unrelated reasons.
fortkeep_control_hashes() {
  local list kind f h j plain=()
  list="$(sed '/^!skipped$/d')"
  while IFS=$'\t' read -r kind f; do [ "$kind" = file ] && plain+=("$f"); done <<EOF
$list
EOF
  {
    printf '%s\n' "$list" | while IFS=$'\t' read -r kind f; do
      # The command-running keys join only when set, so a baseline taken before they counted still matches.
      case "$kind" in
        claude) q='{hooks, permissions, disableAllHooks, enabledPlugins, env} + with_entries(select(.key
          | IN("statusLine", "apiKeyHelper", "awsAuthRefresh", "awsCredentialExport", "otelHeadersHelper")))' ;;
        mcp) q='.mcpServers' ;;
        plugins|sources) q="" ;;
        *) continue ;;
      esac
      { if [ -n "$q" ]; then j="$(jq -cS "$q" "$f" 2>/dev/null)"; else j="$(fortkeep_plugin_list "$kind" "$f")"; fi && h="$(printf '%s\n' "$j" | shasum -a 256)"; } || h=unreadable
      printf '%s\t%s\t%s\n' "$f" "$kind" "${h%% *}"
    done
    # One shasum for every plain file, joined back by path: shasum leaves out a file it can't read, and marks
    # a name with a backslash in it by a leading backslash, doubling the one in the name. One stream, the hashes
    # then a "-" line then the paths: with two files, an empty hash list would make awk take the paths for hashes.
    [ ${#plain[@]} -eq 0 ] || { shasum -a 256 -- "${plain[@]}" 2>/dev/null; printf -- '-\n'; printf '%s\n' "${plain[@]}"; } \
      | awk '!paths && $0 == "-" { paths = 1; next }
        !paths { e = substr($0, 1, 1) == "\\"; h = substr($0, 1 + e, 64); p = substr($0, 67 + e)
          if (e) gsub(/\\\\/, "\\", p); hash[p] = h; next }
        { print $0 "\tfile\t" (($0 in hash) ? hash[$0] : "unreadable") }' \
      | while IFS=$'\t' read -r f kind h; do
        case "$f" in
          "$HOME/.local/bin/git-scan-new-files"|"$HOME/.config/fortkeep/path-front.sh")
            cmp -s "$f" "$FORTKEEP_REPO/fixes/files/${f##*/}" && h="release:$h" ;;
        esac
        printf '%s\t%s\t%s\n' "$f" "$kind" "$h"
      done
  } | fortkeep_control_names
}

# The first line of a baseline of control files taken since where plugins come from counts.
fortkeep_control_mark() { echo '#plugins'; }

fortkeep_control_label() {  # PATH KIND — how a control file is named to the person
  case "$2" in
    claude) printf '%s (what steers the agent)\n' "$1" ;;
    mcp) printf '%s (its MCP servers)\n' "$1" ;;
    plugins) printf '%s (which plugins, and where they load from)\n' "$1" ;;
    sources) printf '%s (where plugins come from)\n' "$1" ;;
    *) printf '%s\n' "$1" ;;
  esac
}

fortkeep_plugin_private() {  # PATH — true for a plugin file named without its version when a version of that plugin is private
  local q f
  case "$1" in */plugins/cache/*/*/'*'/*) f="$(printf '%s' "${1%%/\**}" | fortkeep_fold)" ;; *) return 1 ;; esac
  while IFS= read -r q; do case "$q" in "$f"/*) return 0 ;; esac; done <<EOF
$(fortkeep_private_list | fortkeep_fold)
EOF
  return 1
}

# fortkeep_control_diff BASELINE CURRENT — "changed|added|removed<TAB>PATH<TAB>KIND" for each difference between two hash lists.
# This release's own copy of a file is no difference, whatever the baseline holds: fortkeep's updates replace it.
fortkeep_control_diff() {
  local p k h d base cur=$'\n'"$2"$'\n'
  # A folder made private since the baseline is left out, not reported as removed. Plugin files in an older baseline are
  # named as they are now. (Each pattern opens with its bracket: bash 3.2 can't read one that doesn't in here.)
  base="$(printf '%s\n' "$1" | while IFS=$'\t' read -r p k h; do
    if [ -z "$k" ] || fortkeep_is_private "$p"; then continue; fi
    case "$k:$p" in (file:*/plugins/installed_plugins.json)
      # An older fortkeep hashed this list whole. While the file is still that one, today's line for it stands; once it
      # differs, what changed in it can't be told, so it counts as changed.
      d="$(fortkeep_realpath "${p%/*}")"
      if [ -n "$d" ] && fortkeep_private_physical "$d"; then continue; fi
      k=plugins
      if [ "$(shasum -a 256 < "$p" 2>/dev/null | cut -c1-64)" = "$h" ]; then
        h="$(printf '%s' "$cur" | awk -F'\t' -v p="$d/${p##*/}" '$1 == p && $2 == "plugins" { print $3 }')"
      else h=older; fi
      p="${d:-${p%/*}}/${p##*/}" ;;
    esac
    printf '%s\t%s\t%s\n' "$p" "$k" "$h"; done 2>/dev/null | fortkeep_control_names | while IFS=$'\t' read -r p k h; do
    case "$cur" in (*$'\n'"$p"$'\t'"$k"$'\t'*) ;; (*) if fortkeep_is_private "$p" || fortkeep_plugin_private "$p"; then continue; fi ;; esac
    printf '%s\t%s\t%s\n' "$p" "$k" "$h"; done)"
  awk -F'\t' 'NR == FNR { sub(/^release:/, "", $3); if ($1 != "") b[$1 FS $2] = $3; next }
    $1 == "" { next }
    { k = $1 FS $2; seen[k] = 1; if ($3 ~ /^release:/) next; if (!(k in b)) print "added\t" k; else if (b[k] != $3) print "changed\t" k }
    END { for (k in b) if (!(k in seen)) print "removed\t" k }' <(printf '%s\n' "$base") <(printf '%s\n' "$2") | LC_ALL=C sort -t$'\t' -k2
}

fortkeep_sweep_seconds() {  # COUNT [weekly] — seconds the repo sweep gets for COUNT repos, npm installs and extension
  # folders: about two each (a second or so is usual), never under 140, and at most 6 minutes in a normal run, which
  # an agent waits for. The weekly run, or a check typed at a keyboard (long), gets three times that.
  local t=$(( 15 + 2 * $1 ))
  [ "$t" -ge 140 ] || t=140
  [ "$t" -le 360 ] || t=360
  [ -z "${2:-}" ] || t=$(( t * 3 ))
  printf '%s\n' "$t"
}
