#!/bin/bash
. "$(dirname "$0")/../lib/common.sh"
. "$(dirname "$0")/../lib/agents.sh"
ID=GD-AI-04
# Sources (checked 2026-12-10):
#   text decoded with base64 and piped into bash, and a download from a raw IP run by a shell: ClawHavoc's skill
#     "prerequisite" — https://www.trendaisecurity.com/en-us/resources-insights/trendai-security-blog/malicious-openclaw-skills-used-to-distribute-atomic-macos-stealer
#   the paste and tunnel sites: checks/lib/runs-code.pl
#   invisible characters hiding instructions from the person in an agent's rules file —
#     https://www.pillar.security/blog/new-vulnerability-in-github-copilot-and-cursor-how-hackers-can-weaponize-code-agents
#   Unicode tag characters spell text invisibly; England, Scotland and Wales are the emoji flags written with them —
#     https://www.unicode.org/reports/tr51/
# Past the size limit a file's first and last HALF bytes are read; past the count limit the check can't pass.
MAX_FILES=20000; MAX_BYTES=1048576; HALF=524288
LIB="$(cd "$(dirname "$0")/../lib" && pwd)"

skipped=0; roots=""; added=""
add() {  # DIR — walked once, by its physical path, if it exists and isn't private; sets added to that path when new
  local p; added=""
  [ -d "$1" ] || return 0
  p="$(fortkeep_physical "$1")" || return 0
  if fortkeep_is_private "$1" || fortkeep_private_physical "$p"; then skipped=1; return 0; fi
  case $'\n'"$roots" in *$'\n'"$p"$'\n'*) return 0 ;; esac
  roots="$roots$p"$'\n'; added="$p"
}
claude="$(fortkeep_claude_scan)"; codex="$(fortkeep_codex_dirs)"
case "$claude$codex" in *'!skipped'*) skipped=1 ;; esac
# Each Claude account's config folder (~/.claude-work), also the ones CLAUDE_CONFIG_DIR names only in their own sessions.
claude="$(printf '%s\n' "$claude" | grep -vx '!skipped'; for d in "$HOME"/.claude-*; do [ -d "$d" ] && printf '%s\n' "$d"; done)"
while IFS= read -r d; do
  [ -n "$d" ] || continue
  add "$d"; [ -n "$added" ] || continue
  # A skill installed once is often linked into each agent's folder: the folder it links to is walked.
  for e in "$added"/*; do [ -L "$e" ] && add "$e"; done
done <<EOF
$HOME/.agents/skills
$(printf '%s\n' "$claude" | sed '/^$/d; s#$#/skills#')
$(printf '%s\n' "$codex" | grep -vx '!skipped' | sed '/^$/d; s#$#/skills#')
$HOME/.openclaw/skills
$HOME/.cursor/skills
EOF
while IFS= read -r d; do
  # The plugins installed; plugins/marketplaces holds the catalogues' copies of plugins that may never be installed.
  [ -n "$d" ] && add "$d/plugins/cache"
done <<EOF
$claude
EOF
excl=""; [ "$skipped" -eq 0 ] || excl="(a private folder was excluded)"
if [ -z "$roots" ]; then
  if [ "$skipped" -eq 1 ]; then fortkeep_result "$ID" ERROR "Could not check every skill and plugin folder" "a private folder was excluded"
  else fortkeep_result "$ID" NA "No agent skills or plugins installed" ""; fi
  exit 0
fi
# A private folder below a root is walked around by its physical spelling too (each root is a physical path), and the
# result says one was excluded.
prune=()
while IFS= read -r p; do
  [ -n "$p" ] && [ -e "$p" ] || continue
  q="$(fortkeep_physical "$p")" || q="$(fortkeep_realpath "$p")"
  [ -z "$q" ] || [ "$q" = "$p" ] || prune+=(-ipath "$(printf '%s' "$q" | sed 's/[][*?\\]/\\&/g')" -prune -o)
  fp="$(printf '%s\n%s' "$p" "$q" | fortkeep_fold)"
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    case $'\n'"$fp" in *$'\n'"$(printf '%s' "$r" | fortkeep_fold)"/*) skipped=1; excl="(a private folder was excluded)" ;; esac
  done <<EOF2
$roots
EOF2
done <<EOF
$(fortkeep_private_list)
EOF

files() {  # every file and folder under the roots, NUL-separated; a linked file once its target isn't private
  local r l t
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    # node_modules is skipped only where it is one: beside a package.json.
    fortkeep_walk "$r" ${prune[@]+"${prune[@]}"} \( -name .git -o \( -name node_modules -exec test -e '{}/../package.json' \; \) \) -prune \
      -o \( -type f -o -type d \) -print0
    while IFS= read -r -d '' l; do
      t="$(fortkeep_realpath "$l")"
      if fortkeep_is_private "$t" || fortkeep_private_physical "$t"; then printf '!private\0'; continue; fi
      [ -f "$t" ] && printf '%s\0' "$l"
    done < <(fortkeep_walk "$r" ${prune[@]+"${prune[@]}"} \( -name .git -o \( -name node_modules -exec test -e '{}/../package.json' \; \) \) -prune -o -type l -print0)
  done <<EOF
$roots
EOF
}
# One line per finding: H (fails), N<kind> (noted) or U (could not be read), then the place as "~/path line N: rule".
# The line itself is never printed: it can hold a token. Last, S with the files read, those read only in part and
# those past the count limit.
if ! out="$(files | /usr/bin/perl -e '
  use strict; use warnings; use Encode (); use JSON::PP ();
  my ($lib, $max_files, $max_bytes, $half, @home) = @ARGV;  # the home folder as spelled and by its physical path
  require $lib;
  my %seen;
  my ($n, $big, $left) = (0, 0, 0);
  my $code = qr/\.(?:sh|bash|zsh|command|py|[cm]?js|[cm]?ts|md)$/i;
  sub tilde { my $p = shift; for my $h (grep { length } @home) { last if $p =~ s{^\Q$h\E(?=/)}{~} } $p }
  sub judge {  # TEXT — H, Ndl or Ninline and the reason, or ()
    my $l = shift;
    my ($run, @d) = RunsCode::runs($l);
    return ("H", "decoded text run by a shell") if ($run // "") eq "decode";
    if ($run) {
      my $c = RunsCode::download_class(@d);
      return ("H", "a download from a raw IP address run by a shell") if $c eq "raw";
      return ("H", "a download from a paste or tunnel site run by a shell") if $c eq "paste";
      return ("Ndl", "a download run by a shell");
    }
    return ("Ninline", "inline node or python code") if RunsCode::inline($l);
    return ();
  }
  sub lines {  # PLACE TEXT FIRST_LINE MARKDOWN — each line judged; FIRST_LINE undef for a file'"'"'s tail, whose line
    # numbers are unknown. In markdown, a code block line is a command; outside one, each `code span` is, and prose
    # is only when it has none (a sentence joins spans that are separate commands, a table'"'"'s | is not a pipe).
    my ($p, $buf, $first, $md) = @_;
    return unless $buf =~ /curl|wget|base64|xxd|openssl|node|python/;
    my $i = ($first // 1) - 1; my $join = ""; my $fence = 0;
    for my $l (split /\n/, $buf, -1) {
      $i++;
      if ($md && $l =~ /^\s{0,3}(?:```|~~~)/) { $fence = !$fence; $join = ""; next }
      my @parts;
      if (!$md || $fence) {
        if ($l =~ s/(\\|\|)[ \t]*\r?$/$1 eq "|" ? "|" : ""/e) { $join .= "$l "; next }  # a command continued on the next line
        @parts = ($join . $l); $join = "";
      } elsif ($l =~ /`/) { my @s = split /`+/, $l, -1; @parts = map { s/\\\|/|/gr } @s[grep { $_ % 2 } 0 .. $#s] }
      elsif ($l !~ /^\s*\|/) { @parts = ($l) }
      my ($k, $why);
      for my $x (@parts) {
        next unless $x =~ /curl|wget|base64|xxd|openssl|node|python/;
        my @r = judge($x);
        ($k, $why) = @r if @r && (!$k || ($r[0] eq "H" && $k ne "H"));
      }
      print "$k\t$p ", (defined $first ? "line $i" : "near the end"), ": $why\n" if $k;
    }
  }
  sub commands {  # JSON — the command line of each object in it with a "command", and where it sits
    my ($j, $at) = @_; my @c;
    if (ref $j eq "HASH") {
      if (!ref $j->{command} && defined $j->{command}) {
        push @c, [$at, join(" ", $j->{command}, ref $j->{args} eq "ARRAY" ? grep({ !ref } @{$j->{args}}) : ())];
      }
      push @c, commands($j->{$_}, $at eq "" ? $_ : "$at.$_") for sort keys %$j;
    } elsif (ref $j eq "ARRAY") { push @c, commands($_, $at) for @$j }
    return @c;
  }
  sub hidden {  # PLACE TEXT FIRST_LINE — invisible text in instructions an agent reads
    my ($p, $buf, $first) = @_;
    my $i = ($first // 1) - 1;
    for my $l (split /\n/, Encode::decode("UTF-8", $buf), -1) {
      $i++;
      next unless $l =~ /[\x{200B}\x{200D}\x{202A}-\x{202E}\x{2060}-\x{2064}\x{2066}-\x{2069}\x{FE00}-\x{FE0F}\x{E0000}-\x{E01EF}]/;
      # Emoji use some of these: the three flags written with tag characters, a joiner between two pictographs.
      $l =~ s/\x{1F3F4}\x{E0067}\x{E0062}(?:\x{E0065}\x{E006E}\x{E0067}|\x{E0073}\x{E0063}\x{E0074}|\x{E0077}\x{E006C}\x{E0073})\x{E007F}//g;
      $l =~ s/(?<=[\x{2190}-\x{2BFF}\x{1F000}-\x{1FAFF}\x{FE0F}])\x{200D}(?=[\x{2190}-\x{2BFF}\x{1F000}-\x{1FAFF}])//g;
      my $at = defined $first ? "line $i" : "near the end";
      my @why;
      push @why, "Unicode tag characters" if $l =~ /[\x{E0000}-\x{E007F}]/;
      push @why, "a run of variation selectors" if $l =~ /[\x{FE00}-\x{FE0F}\x{E0100}-\x{E01EF}]{10}/;
      if (@why) { print "H\t$p $at: invisible text (" . join(", ", @why) . ")\n" }
      # Right-to-left text and word breaks use these, so they are only worth a look.
      elsif ($l =~ /[\x{200B}\x{200D}\x{202A}-\x{202E}\x{2060}-\x{2064}\x{2066}-\x{2069}]/) { print "Nhid\t$p $at: a zero-width or text-direction character\n" }
    }
  }
  local $/ = "\0";
  while (my $f = <STDIN>) {
    chomp $f;
    if ($f eq "!private") { print "P\n"; next }
    my $p = tilde($f);
    if (-d $f) { opendir(my $d, $f) or print "U\t$p\n"; next }
    my $b = $f =~ s{.*/}{}r;
    my $json = $b =~ /\.json$/i;
    next unless $json || $b =~ $code || $b !~ /.\./;
    my @st = stat $f or do { print "U\t$p\n"; next };
    next if $seen{"$st[0]:$st[1]"}++;
    open(my $h, "<", $f) or do { print "U\t$p\n"; next };
    binmode $h;
    if ($b !~ /.\./ && !$json && $b !~ $code) { my $two = ""; read($h, $two, 2); next unless $two eq "#!"; seek($h, 0, 0) }
    if ($n >= $max_files) { $left++; next }
    $n++;
    my ($head, $tail) = ("", undef);
    if ($json && $st[7] > $max_bytes) {
      # A hook or MCP config that big is no ordinary one, so it counts as unread; any other JSON is data.
      print "U\t$p\n" if $b =~ /^(?:hooks|\.mcp|plugin)\.json$/i;
      next;
    }
    if ($st[7] > $max_bytes) {
      $big++;
      read($h, $head, $half); seek($h, -$half, 2); read($h, $tail, $half);
      $tail =~ s/^[^\n]*\n//;  # the line cut in two
    } else { local $/; $head = <$h> // "" }
    close $h;
    if ($json) {
      my $j = eval { JSON::PP->new->relaxed->decode($head) };
      next unless ref $j eq "HASH" && ($b eq ".mcp.json" || exists $j->{hooks} || exists $j->{mcpServers});
      for my $c (commands($j, "")) { my ($k, $why) = judge($c->[1]); print "$k\t$p, the command at $c->[0]: $why\n" if $k }
      next;
    }
    my $md = $b =~ /\.md$/i;
    lines($p, $head, 1, $md); lines($p, $tail, undef, $md) if defined $tail;
    next unless $b =~ /^skill\.md$/i || $f =~ m{/(?:commands|agents)/[^/]+\.md$}i;
    hidden($p, $head, 1); hidden($p, $tail, undef) if defined $tail;
  }
  print "S\t$n\t$big\t$left\n";
' "$LIB/runs-code.pl" "$MAX_FILES" "$MAX_BYTES" "$HALF" "$HOME" "$(fortkeep_physical "$HOME")")"; then
  fortkeep_result "$ID" ERROR "Could not read the skill and plugin files" "the scan stopped${excl:+ $excl}"; exit 0
fi
! printf '%s\n' "$out" | grep -qx P || { skipped=1; excl="(a private folder was excluded)"; }

hits="$(printf '%s\n' "$out" | sed -n 's/^H	//p')"
dl="$(printf '%s\n' "$out" | sed -n 's/^Ndl	//p')"
inl="$(printf '%s\n' "$out" | sed -n 's/^Ninline	//p')"
hid="$(printf '%s\n' "$out" | sed -n 's/^Nhid	//p')"
unread="$(printf '%s\n' "$out" | sed -n 's/^U	//p')"
IFS=$'\t' read -r _ n big left <<EOF
$(printf '%s\n' "$out" | grep '^S	')
EOF
first() { fortkeep_join "$(printf '%s\n' "$1" | head -"$2")" '; '; }
cap=""
[ "${big:-0}" -eq 0 ] || cap="$big file(s) over 1 MB: only their first and last 512 KB read"
[ "${left:-0}" -eq 0 ] || cap="${cap:+$cap; }stopped after $MAX_FILES files, $left not read"
u="$(fortkeep_count "$unread")"
[ "$u" -eq 0 ] || cap="${cap:+$cap; }could not read $u file(s) or folder(s): $(first "$unread" 3)$([ "$u" -le 3 ] || printf ' and %s more' $((u - 3)))"
h="$(fortkeep_count "$hits")"
if [ "$h" -gt 0 ]; then
  note="$(first "$hits" 5)"; [ "$h" -le 5 ] || note="$note; and $((h - 5)) more"
  fortkeep_result "$ID" FAIL "$h download-and-run step(s) or hidden text in installed skills or plugins" \
    "$note. Don't run the skill or its steps; remove it, and if you ran one, type /if-red.${cap:+ $cap.}${excl:+ $excl}"
  exit 0
fi
notes=""
c="$(fortkeep_count "$dl")"
[ "$c" -eq 0 ] || notes="$c line(s) pipe a download from a named site or your own network into a shell, as install steps do: $(first "$dl" 3)"
c="$(fortkeep_count "$inl")"
[ "$c" -eq 0 ] || notes="${notes:+$notes. }$c line(s) run inline node or python code, as tools often do: $(first "$inl" 2)"
c="$(fortkeep_count "$hid")"
[ "$c" -eq 0 ] || notes="${notes:+$notes. }$c line(s) hold a zero-width or text-direction character, as right-to-left text does; read them for hidden text: $(first "$hid" 2)"
if [ "${left:-0}" -gt 0 ] || [ "$u" -gt 0 ]; then
  fortkeep_result "$ID" ERROR "Could not read every skill and plugin file" "$cap${notes:+. $notes}${excl:+. $excl}"
else
  [ -z "$cap" ] || notes="${notes:+$notes. }$cap"
  [ -z "$excl" ] || notes="${notes:+$notes. }$excl"
  fortkeep_result "$ID" PASS "No download-and-run steps or hidden text in ${n:-0} skill and plugin file(s)" "$notes"
fi
