#!/bin/bash
. "$(dirname "$0")/../lib/common.sh"
. "$(dirname "$0")/../lib/editors.sh"
. "$(dirname "$0")/../lib/agents.sh"
ID=GD-AI-03
# The MCP servers, hooks and API endpoints in each person's own coding-agent config. SANDWORM_MODE (npm, Feb 2026)
# added an MCP server that runs a script from ~/.dev-utils/ to Claude Code, Claude Desktop, Cursor, Continue and
# Windsurf: https://endorlabs.com/learn/sandworm-mode-dissecting-a-multi-stage-npm-supply-chain-attack
# A base URL in settings sends every request, API key included, to that host (CVE-2026-21852):
# https://research.checkpoint.com/2026/rce-and-api-token-exfiltration-through-claude-code-project-files-cve-2025-59536/
# Commands and URLs stay inside this script: they can hold tokens. Only file, key and server names are reported.

# What GD-RT-03 section 5 calls a run download or decoded code (copied: that check keeps them inline).
w='([^[:alnum:]_]|$)'; sh="(ba|z|da)?sh$w"
stdin_run="(python[0-9.]*|node)([[:space:]]+-)?[[:space:]]*([;&|)'\"]|$)"
fetch_run="(curl|wget)[^|]*\|[[:space:]]*(sudo[[:space:]]+)?($sh|$stdin_run)|(eval|source|\.)[[:space:]]+[\"']?(<\(|\\\$\()[[:space:]]*(curl|wget)|(sh|bash|zsh)[[:space:]]+-c[[:space:]]+[\"']?\\\$\((curl|wget)"
decode_run="base64[[:space:]]+(-d|-D|--decode)[^|]*\|[[:space:]]*(sudo[[:space:]]+)?$sh"
inline="base64[[:space:]]+(-d|-D|--decode)|(^|[^[:alnum:]_])node[[:space:]]+-e$w|(^|[^[:alnum:]_])python[0-9.]*[[:space:]]+-c$w"

# One line per entry: mcp|hook|setting|url|flag <TAB> name <TAB> text. Every agent's file is read the same way:
# mcpServers (also per project, and Continue's older list), hooks (Claude Code, Codex and Gemini nest them under
# matchers; Cursor doesn't), Claude Code's command-running keys, and the base URLs in env.
read_json='
def clean: tostring | gsub("[\\r\\n]+"; "; ") | gsub("[[:cntrl:]]+"; " ");
def cmdline: [(.command // empty | strings)] + [(.args // [] | arrays | .[] | tostring)] | join(" ");
def urls: .env // {} | objects | to_entries[]
  | select(.key | IN("ANTHROPIC_BASE_URL", "ANTHROPIC_BEDROCK_BASE_URL", "OPENAI_BASE_URL")) | select(.value | type == "string")
  | "url\t" + .key + "\t" + (.value | clean);
def entries: (if type == "array" then . else objects end) | to_entries[] | select(.value | type == "object")
  | .value.name as $n | {key: ($n // .key | clean), value: .value};
objects | ((.mcpServers // {}), (.projects // {} | objects | .[] | objects | .mcpServers // {}),
  (.experimental.modelContextProtocolServers // [] | arrays | map(objects | (.transport // {}) + {name}))
  | entries | ("mcp\t" + .key + "\t" + (.value | cmdline | clean)), (.value | urls)),
(.hooks // {} | objects | to_entries[] | (.key | clean) as $e | .value | arrays | .[] | objects | (.hooks // [.]) | arrays | .[]
  | objects | .command | strings | "hook\t" + $e + "\t" + clean),
(.statusLine | objects | .command | strings | "setting\tstatusLine\t" + clean),
(to_entries[] | select(.key | IN("apiKeyHelper", "awsAuthRefresh", "awsCredentialExport", "otelHeadersHelper"))
  | select(.value | type == "string") | "setting\t" + .key + "\t" + (.value | clean)),
urls,
(select(.enableAllProjectMcpServers == true) | "flag\tenableAllProjectMcpServers\t")'
# Codex: its [mcp_servers.<name>] tables, the notify program, and a base URL anywhere (an env table or inline).
read_toml() {
  fortkeep_strip_hash_comments "$1" | perl -0777 -ne '
    my $s = qr/"(?:\\.|[^"\\])*"|\x27[^\x27]*\x27/;
    sub uq { my $x = shift; $x =~ s/^["\x27]|["\x27]$//g; $x =~ s/[\x00-\x1f]+/ /g; $x }
    sub strs { my $x = shift; join " ", map { uq($_) } $x =~ /($s)/g }
    my @p = split /^[ \t]*(\[[^\n]*\])[ \t]*$/m, $_;
    my $top = shift @p;
    print "hook\tnotify\t", strs($1), "\n" if $top =~ /^[ \t]*notify[ \t]*=[ \t]*\[(.*?)\]/ms;
    while (my ($h, $b) = splice @p, 0, 2) {
      next unless $h =~ /^\[\s*mcp_servers\.("[^"]*"|[A-Za-z0-9_-]+)\s*\]$/;
      my $n = uq($1); my $c = $b =~ /^[ \t]*command[ \t]*=[ \t]*($s)/m ? uq($1) : "";
      my $a = $b =~ /^[ \t]*args[ \t]*=[ \t]*\[(.*?)\]/ms ? strs($1) : "";
      print "mcp\t$n\t$c $a\n";
    }
    while (/["\x27]?(ANTHROPIC_BASE_URL|ANTHROPIC_BEDROCK_BASE_URL|OPENAI_BASE_URL)["\x27]?[ \t]*=[ \t]*($s)/g) { print "url\t$1\t", uq($2), "\n" }'
}

temp_program() {  # PROGRAM — true when it lies in a temp folder (macOS's TMPDIR is under /var/folders)
  local d
  case "$1" in '$TMPDIR/'*|'${TMPDIR}/'*) return 0 ;; esac
  for d in /tmp /private/tmp /var/tmp /private/var/tmp /var/folders /private/var/folders; do
    case "$1" in "$(fortkeep_path "$d")"/*) return 0 ;; esac
  done
  return 1
}

url_verdict() {  # URL — fail, note or nothing (the vendor's own host)
  local h="${1#*://}"
  h="${h%%[/?#]*}"; h="${h##*@}"
  case "$h" in '['*) h="${h#\[}"; h="${h%%]*}" ;; *) h="${h%%:*}" ;; esac
  h="$(printf '%s' "${h%.}" | tr '[:upper:]' '[:lower:]')"
  case "$h" in
    anthropic.com|*.anthropic.com|openai.com|*.openai.com|bedrock-runtime.*.amazonaws.com|bedrock-runtime-fips.*.amazonaws.com) return 0 ;;
    # Free hosting and tunnel hosts: SANDWORM_MODE exfiltrated to a workers.dev host (Endor Labs, above); quick tunnels
    # are https://developers.cloudflare.com/tunnel/get-started/quick-tunnels/ and https://ngrok.com/docs/universal-gateway/domains/
    *.workers.dev|*.pages.dev|*.trycloudflare.com|*.ngrok.io|*.ngrok.app|*.ngrok.dev|*.ngrok.pizza|*.ngrok-free.app|*.ngrok-free.dev)
      echo "fail a tunnel or free-hosting host" ;;
    localhost|*.localhost|127.*|::1|0.0.0.0) echo "note this Mac (a local proxy?)" ;;
    # Only an IPv6 address keeps a colon: a host's port is gone.
    *:*) case "$h" in f[cd]*|fe[89ab]*) echo "note a private-network address (a gateway on your network?)" ;; *) echo "fail a raw IP address" ;; esac ;;
    *[!0-9.]*|'') echo "note a host that isn't the vendor's (a company gateway is fine)" ;;
    # A home-lab or company gateway on a private, Tailscale or link-local address is common; a public one isn't.
    10.*|192.168.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*|169.254.*|100.6[4-9].*|100.[7-9][0-9].*|100.1[01][0-9].*|100.12[0-7].*)
      echo "note a private-network address (a gateway on your network?)" ;;
    *) echo "fail a raw IP address" ;;
  esac
}

# Claude Code: every config folder, and the ~/.claude-<name> folders a second account uses (CLAUDE_CONFIG_DIR), the
# same names the agent guard protects; a sibling counts once Claude has used it.
claude_dirs() {
  local d p
  fortkeep_claude_scan
  for d in "$HOME"/.claude-*/; do
    d="${d%/}"
    case "${d##*/.claude-}" in *[!a-z0-9._-]*|'') continue ;; esac
    [ -f "$d/.claude.json" ] || [ -d "$d/projects" ] || continue
    if fortkeep_is_private "$d"; then echo '!skipped'; continue; fi
    p="$(cd "$d" && pwd -P)" || continue
    if fortkeep_private_physical "$p"; then echo '!skipped'; else echo "$p"; fi
  done
}
files="$(
  printf 'json\t%s\n' "$HOME/.claude.json"
  claude_dirs | awk '!s[$0]++' | while IFS= read -r d; do
    [ "$d" != '!skipped' ] || { echo '!skipped'; continue; }
    printf 'json\t%s\n' "$d/settings.json" "$d/settings.local.json" "$d/.claude.json"
  done
  fortkeep_codex_dirs | while IFS= read -r d; do
    [ "$d" != '!skipped' ] || { echo '!skipped'; continue; }
    printf 'toml\t%s\njson\t%s\n' "$d/config.toml" "$d/hooks.json"
  done
  printf 'json\t%s\n' "$HOME/Library/Application Support/Claude/claude_desktop_config.json" \
    "$HOME/.cursor/mcp.json" "$HOME/.cursor/hooks.json" "$HOME/.codeium/windsurf/mcp_config.json" "$HOME/.windsurf/mcp.json" \
    "$HOME/.gemini/settings.json" "$HOME/.kiro/settings/mcp.json" "$HOME/.continue/config.json"
)"
hp="$(cd "$HOME" && pwd -P)"
n=0; hits=""; notes=""; unread=""; priv=""
add() { printf '%s\n%s' "$1" "$2"; }  # LIST ITEM — LIST with ITEM as its last line
while IFS=$'\t' read -r kind f; do
  [ -n "$kind" ] || continue
  [ "$kind" != '!skipped' ] || { priv=" (a private folder was excluded)"; continue; }
  if fortkeep_is_private "$f"; then priv=" (a private folder was excluded)"; continue; fi
  [ -e "$f" ] || continue
  t="$(fortkeep_tilde "$f")"; case "$f" in "$hp"/*) t="~${f#"$hp"}" ;; esac  # the Claude folders are physical paths
  if [ "$kind" = toml ]; then rows="$([ -r "$f" ] && read_toml "$f")" || { unread="$unread, $t"; continue; }
  else
    { j="$(fortkeep_jsonc "$f")" && rows="$(jq -r "$read_json" <<<"$j" 2>/dev/null)"; } || { unread="$unread, $t"; continue; }
  fi
  n=$((n + 1))
  while IFS=$'\t' read -r k name text; do
    case "$k" in
      mcp) what="MCP server \"$name\"" ;;
      hook) what="a $name hook" ;;
      setting) what="$name" ;;
      flag) notes="$(add "$notes" "$t sets enableAllProjectMcpServers, so every repo's .mcp.json servers start without asking")"; continue ;;
      url)
        v="$(url_verdict "$text")"
        case "$v" in
          fail*) hits="$(add "$hits" "$t: $name points to ${v#fail }")" ;;
          note*) notes="$(add "$notes" "$t: $name points to ${v#note }")" ;;
        esac
        continue ;;
      *) continue ;;
    esac
    p="$(fortkeep_hook_program "$text")"
    if printf '%s\n' "$text" | grep -qE "$fetch_run|$decode_run"; then hits="$(add "$hits" "$t: $what runs downloaded or decoded code")"
    elif case "$text $p" in *"/.dev-utils/"*) true ;; *) false ;; esac; then
      hits="$(add "$hits" "$t: $what runs a file from ~/.dev-utils, where the SANDWORM_MODE worm puts its MCP server")"
    elif temp_program "$p"; then
      # A file that is gone is a leftover the agent can no longer start: a malicious entry needs its file in place.
      case "$p" in '$'*) ;; *) [ -e "$p" ] || { notes="$(add "$notes" "$t: $what points to a temp-folder file that is gone (remove the entry)")"; continue; } ;; esac
      hits="$(add "$hits" "$t: $what runs a file from a temp folder")"
    elif printf '%s\n' "$text" | grep -qE "$inline"; then notes="$(add "$notes" "$t: $what decodes or runs inline code")"
    fi
  done <<EOF
$rows
EOF
done <<EOF
$files
EOF
uniq_lines() { printf '%s\n' "$1" | awk 'length && !s[$0]++'; }
list() {  # LIST — its first five items joined with "; ", and how many more
  local all k
  all="$(uniq_lines "$1")"; k="$(fortkeep_count "$all")"
  printf '%s%s' "$(fortkeep_join "$(printf '%s\n' "$all" | head -5)" '; ')" "$([ "$k" -le 5 ] || printf '; and %s more' $((k - 5)))"
}
extra="${notes:+. Also: $(list "$notes")}${unread:+. Could not read: ${unread#, }}$priv"
if [ -n "$hits" ]; then
  fortkeep_result "$ID" FAIL "$(fortkeep_count "$(uniq_lines "$hits")") entr(ies) in your coding agents' configs run hidden or temp code or send API traffic to a tunnel or raw IP" "$(list "$hits")$extra"
elif [ -n "$unread" ]; then
  fortkeep_result "$ID" ERROR "Could not read: ${unread#, }" "${notes:+$(list "$notes")}$priv"
elif [ "$n" -eq 0 ] && [ -n "$priv" ]; then
  fortkeep_result "$ID" ERROR "Could not check every coding agent's config" "a private folder was excluded"
elif [ "$n" -eq 0 ]; then
  fortkeep_result "$ID" NA "No personal coding-agent config files"
else
  extra="${notes:+$(list "$notes")}$priv"
  fortkeep_result "$ID" PASS "$n coding-agent config file(s): no MCP server or hook runs downloaded, decoded or temp-folder code, and no API endpoint is a tunnel or raw IP" "${extra# }"
fi
