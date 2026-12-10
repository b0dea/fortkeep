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

LIB="$(cd "$(dirname "$0")/../lib" && pwd)"

# One row per entry: kind, name, whether the text starts with the program it runs (1 or 0), and the text, separated by
# \x1f (a tab would collapse an empty name). Kinds: mcp, hook, setting (a command), url (a base URL), value (Codex free
# text: at most a note), flag. Every agent's JSON file is read the same way: mcpServers (also per project, and
# Continue's older list), hooks (Claude Code, Codex and Gemini nest them under matchers; Cursor doesn't), Claude Code's command-running
# keys, and the base URLs in env (https://code.claude.com/docs/en/env-vars names the ANTHROPIC_*_BASE_URL ones).
read_json='
def clean: tostring | gsub("\\\\\\r?\\n"; " ") | gsub("\\|[ \\t]*\\r?\\n"; "| ") | gsub("[\\r\\n]+"; "; ") | gsub("[[:cntrl:]]+"; " ");
def row($k; $n; $t): [$k, ($n | clean), "1", ($t | clean)] | join("\u001f");
def cmdline: [(.command // empty | strings)] + [(.args // [] | arrays | .[] | tostring)] | join(" ");
def urls: .env // {} | objects | to_entries[]
  | select(.key | test("^ANTHROPIC_[A-Z_]*BASE_URL$") or . == "OPENAI_BASE_URL") | select(.value | type == "string")
  | row("url"; .key; .value);
def entries: (if type == "array" then . else objects end) | to_entries[] | select(.value | type == "object")
  | .value.name as $n | {key: ($n // .key), value: .value};
objects | ((.mcpServers // {}), (.projects // {} | objects | .[] | objects | .mcpServers // {}),
  (.experimental.modelContextProtocolServers // [] | arrays | map(objects | (.transport // {}) + {name}))
  | entries | row("mcp"; .key; .value | cmdline), (.value | urls)),
(.hooks // {} | objects | to_entries[] | .key as $e | .value | arrays | .[] | objects | (.hooks // [.]) | arrays | .[]
  | objects | .command | strings | row("hook"; $e; .)),
(.statusLine | objects | .command | strings | row("setting"; "statusLine"; .)),
(to_entries[] | select(.key | IN("apiKeyHelper", "awsAuthRefresh", "awsCredentialExport", "otelHeadersHelper"))
  | select(.value | type == "string") | row("setting"; .key; .value)),
urls,
(select(.enableAllProjectMcpServers == true) | row("flag"; "enableAllProjectMcpServers"; ""))'

# Codex: every string in config.toml, by its key path, as TOML writes them anywhere: [tables], dotted keys, inline
# tables and arrays. Text meant for the model (instructions, prompts) is skipped; only command, args, env, hooks and
# notify run anything, so any other key (a policy, a description) is free text.
read_toml() {
  /usr/bin/perl -e '
    local $/; open(my $fh, "<", $ARGV[0]) or exit 1; $_ = <$fh>;
    my (@t, $l); $l = 1;
    sub unesc { my $s = shift; my %e = (b => "\b", t => "\t", n => "\n", f => "\f", r => "\r", q{"} => q{"}, "\\" => "\\");
      $s =~ s/\\\r?\n\s*//g; $s =~ s{\\(u[0-9A-Fa-f]{4}|U[0-9A-Fa-f]{8}|.)}{length $1 > 1 ? chr hex substr($1, 1) : $e{$1} // $1}ges; $s }
    while ((pos() // 0) < length) {
      if (/\G[ \t\r]+|\G#[^\n]*/gc) {}
      elsif (/\G\n/gc) { push @t, ["nl", "", $l++] }
      elsif (/\G"""(.*?)"""(?!")/gcs || /\G"((?:[^"\\\n]|\\.)*)"/gc) { my $v = $1; push @t, ["s", unesc($v), $l]; $l += $v =~ tr/\n// }
      elsif (/\G\x27\x27\x27(.*?)\x27\x27\x27(?!\x27)/gcs || /\G\x27([^\x27\n]*)\x27/gc) { my $v = $1; push @t, ["s", $v, $l]; $l += $v =~ tr/\n// }
      elsif (/\G([\[\]{}=,.])/gc) { push @t, ["p", $1, $l] }
      elsif (/\G([A-Za-z0-9_+:-]+)/gc) { push @t, ["w", $1, $l] }
      else { /\G./gcs }
    }
    my $i = 0;
    sub is { $t[$i] && $t[$i][0] eq "p" && $t[$i][1] eq $_[0] }
    sub nl { $i++ while $t[$i] && $t[$i][0] eq "nl" }
    sub key { my @k; while ($t[$i] && $t[$i][0] =~ /^[sw]$/) { push @k, $t[$i++][1]; last unless is("."); $i++ } @k }
    sub out { my ($p, $n, $x) = @_; my @p = map { s/[\x00-\x1f\x7f]+/ /gr } @$p;
      my $v = $x->[1] =~ s/\\\r?\n/ /gr =~ s/[\r\n]+/; /gr =~ s/[\x00-\x1f\x7f]+/ /gr;
      my $k = $p[-1] // "";
      return if $k =~ /instructions|prompt/i;
      my $prog = $k eq "command" && $n == -1 ? 1 : 0;
      if ($k =~ /^(?:base_url|ANTHROPIC_[A-Z_]*BASE_URL|OPENAI_BASE_URL)$/) { print join("\x1f", "url", $k eq "base_url" ? join(".", @p) : $k, 0, $v), "\n" }
      elsif ($p[0] eq "notify" && @p == 1) { print join("\x1f", "hook", "notify", $n == 0 ? 1 : 0, $v), "\n" }
      elsif ($k !~ /^(?:command|args)$/ && !grep { $_ eq "env" } @p) { print join("\x1f", "value", join(".", @p) . " (line $x->[2])", 0, $v), "\n" }
      elsif ($p[0] eq "mcp_servers" && @p > 1) { print join("\x1f", "mcp", $p[1], (@p == 3 && $prog) ? 1 : 0, $v), "\n" }
      elsif ($p[0] eq "hooks" && @p > 1) { print join("\x1f", "hook", $p[1], $prog, $v), "\n" }  # [[hooks.<event>.hooks]]
      else { print join("\x1f", "setting", join(".", @p) . " (line $x->[2])", $prog, $v), "\n" } }
    sub value { my ($p, $n) = @_; my $x = $t[$i++] or return;
      if ($x->[0] eq "s") { out($p, $n, $x) }
      elsif ($x->[0] eq "p" && $x->[1] eq "[") { my $k = 0; nl(); until (!$t[$i] || is("]")) { my $at = $i; value($p, $k++); nl(); $i++ if is(","); nl(); $i++ if $i == $at } $i++ }
      elsif ($x->[0] eq "p" && $x->[1] eq "{") { until (!$t[$i] || is("}")) { my $at = $i; my @k = key(); if (is("=")) { $i++; value([@$p, @k], -1) } $i++ if is(","); $i++ if $i == $at } $i++ }
      else { $i += 2 while is(".") && $t[$i + 1] && $t[$i + 1][0] eq "w" } }
    my @tbl;
    while ($i < @t) {
      nl(); last unless $t[$i];
      if (is("[")) { $i++; $i++ if is("["); @tbl = key(); $i++ while is("]"); next }
      my $at = $i; my @k = key();
      if (@k && is("=")) { $i++; value([@tbl, @k], -1) } else { $i++ if $i == $at; $i++ while $t[$i] && $t[$i][0] ne "nl" }
    }' "$1"
}

# Rows on stdin, LABEL: a "F<TAB>LABEL: what was found" line for each entry that fails, "N<TAB>..." for each note.
# Commands and URLs stay inside: they can hold tokens. Only file, key and server names are reported.
judge() {  # LABEL
  /usr/bin/perl -e '
    require $ARGV[0]; my ($t, @tmp) = @ARGV[1 .. $#ARGV];
    my %vendor = map { $_ => 1 } qw(anthropic.com openai.com);
    while (my $r = <STDIN>) {
      chomp $r; my ($k, $n, $prog, $x) = split /\x1f/, $r, 4; next unless defined $k; $x //= "";
      my $what = $k eq "mcp" ? "MCP server \"$n\"" : $k eq "hook" ? "a $n hook" : $n;
      if ($k eq "flag") { print "N\t$t sets enableAllProjectMcpServers, so every repo\x27s .mcp.json servers start without asking\n"; next }
      if ($k eq "url") {
        my $h = RunsCode::url_host($x); my $c = RunsCode::host_class($h);
        (my $d = $h) =~ s/^(?:[^.]+\.)*?([^.]+\.[^.]+)$/$1/;
        next if $c eq "named" && ($vendor{$d} || $h =~ /^bedrock-runtime(?:-fips)?\.[a-z0-9-]+\.amazonaws\.com$/);
        # A quick tunnel (trycloudflare) or paste host is never a lasting endpoint; an ngrok domain can be a reserved,
        # lasting one, and a raw IP or free hosting can be your own proxy.
        my %m = (paste => "F a tunnel or paste host", tunnel => "N an ngrok tunnel (your own?)", raw => "N a raw IP address (your own proxy?)",
          free => "N a free-hosting host (your own proxy?)", local => "N this Mac (a local proxy?)",
          private => "N a private-network address (a gateway on your network?)", doc => "N a documentation-only example address",
          named => "N a host that isn\x27t the vendor\x27s (a company gateway is fine)");
        my ($s, $why) = split / /, $m{$c}, 2; print "$s\t$t: $n points to $why\n"; next;
      }
      # Codex text that is no command, hook or MCP field (a policy, a description) is only read: at most a note.
      my $F = $k eq "value" ? "N" : "F";
      my ($run, @d) = RunsCode::runs($x);
      if ($run) {
        my $c = $run eq "download" ? RunsCode::download_class(@d) : "";
        if ($k eq "value") { print "N\t$t: $what mentions running downloaded or decoded code, in text Codex doesn\x27t run\n" }
        # A download from this Mac or the local network is a company or home-lab tool more often than an attack.
        elsif ($c =~ /^(?:local|private)$/) { print "N\t$t: $what runs code downloaded from this Mac or a private-network address\n" }
        elsif ($c eq "doc") { print "N\t$t: $what runs code downloaded from a documentation-only example address\n" }
        else { print "F\t$t: $what runs downloaded or decoded code\n" }
        next;
      }
      if ($x =~ m{/\.dev-utils/}) { print "$F\t$t: $what runs a file from ~/.dev-utils, where the SANDWORM_MODE worm puts its MCP server\n"; next }
      # A temp-folder file the command runs: its program, a script by its extension, or an executable file.
      my ($found, $gone, $i) = (0, 0, 0);
      for my $w (split /[\s"\x27=;|&()<>`,]+/, $x) {
        my $first = $i++ == 0 && $prog;
        next unless $w =~ m{^\$\{?TMPDIR\}?/} || grep { index($w, "$_/") == 0 } @tmp;
        next unless $first || $w =~ /\.(?:[cm]?js|[cm]?ts|py|sh|bash|zsh|command|rb|pl|php|jar|scpt|applescript)$/i || (-f $w && -x _);
        if ($w =~ /^\$/ || -e $w) { $found = 1 } else { $gone = 1 }
      }
      # A file that is gone is a leftover the agent can no longer start: a malicious entry needs its file in place.
      if ($found) { print "$F\t$t: $what runs a file from a temp folder\n" }
      elsif ($gone) { print "N\t$t: $what points to a temp-folder file that is gone (remove the entry)\n" }
      elsif ($k ne "value" && (RunsCode::inline($x) || $x =~ $RunsCode::decoder)) { print "N\t$t: $what decodes or runs inline code\n" }
    }' "$LIB/runs-code.pl" "$1" "$(fortkeep_path /tmp)" "$(fortkeep_path /private/tmp)" "$(fortkeep_path /var/tmp)" \
      "$(fortkeep_path /private/var/tmp)" "$(fortkeep_path /var/folders)" "$(fortkeep_path /private/var/folders)"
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
while IFS=$'\t' read -r kind f; do
  [ -n "$kind" ] || continue
  [ "$kind" != '!skipped' ] || { priv=" (a private folder was excluded)"; continue; }
  # A config file or folder linked into a private folder is private too.
  if fortkeep_is_private "$f" || fortkeep_private_physical "$(fortkeep_realpath "$f")"; then priv=" (a private folder was excluded)"; continue; fi
  [ -e "$f" ] || continue
  t="$(fortkeep_tilde "$f")"; case "$f" in "$hp"/*) t="~${f#"$hp"}" ;; esac  # the Claude folders are physical paths
  if [ "$kind" = toml ]; then rows="$([ -r "$f" ] && read_toml "$f")" || { unread="$unread, $t"; continue; }
  else
    { j="$(fortkeep_jsonc "$f")" && rows="$(jq -r "$read_json" <<<"$j" 2>/dev/null)"; } || { unread="$unread, $t"; continue; }
  fi
  n=$((n + 1))
  found="$(printf '%s\n' "$rows" | judge "$t")" || { unread="$unread, $t"; continue; }
  hits="$hits
$(printf '%s\n' "$found" | sed -n 's/^F	//p')"
  notes="$notes
$(printf '%s\n' "$found" | sed -n 's/^N	//p')"
done <<EOF
$files
EOF
uniq_lines() { printf '%s\n' "$1" | awk 'length && !s[$0]++'; }
hits="$(uniq_lines "$hits")"; notes="$(uniq_lines "$notes")"
list() {  # LIST — its first five items joined with "; ", and how many more
  local all k
  all="$(uniq_lines "$1")"; k="$(fortkeep_count "$all")"
  printf '%s%s' "$(fortkeep_join "$(printf '%s\n' "$all" | head -5)" '; ')" "$([ "$k" -le 5 ] || printf '; and %s more' $((k - 5)))"
}
extra="${notes:+. Also: $(list "$notes")}${unread:+. Could not read: ${unread#, }}$priv"
if [ -n "$hits" ]; then
  fortkeep_result "$ID" FAIL "$(fortkeep_count "$(uniq_lines "$hits")") entr(ies) in your coding agents' configs run hidden or temp code or send API traffic to a tunnel" "$(list "$hits")$extra"
elif [ -n "$unread" ]; then
  fortkeep_result "$ID" ERROR "Could not read: ${unread#, }" "${notes:+$(list "$notes")}$priv"
elif [ "$n" -eq 0 ] && [ -n "$priv" ]; then
  fortkeep_result "$ID" ERROR "Could not check every coding agent's config" "a private folder was excluded"
elif [ "$n" -eq 0 ]; then
  fortkeep_result "$ID" NA "No personal coding-agent config files"
else
  extra="${notes:+$(list "$notes")}$priv"
  fortkeep_result "$ID" PASS "$n coding-agent config file(s): no MCP server or hook runs downloaded, decoded or temp-folder code, and no API endpoint is a tunnel" "${extra# }"
fi
