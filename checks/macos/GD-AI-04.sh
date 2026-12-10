#!/bin/bash
. "$(dirname "$0")/../lib/common.sh"
. "$(dirname "$0")/../lib/agents.sh"
ID=GD-AI-04
# Sources (checked 2026-12-10):
#   text decoded with base64 and piped into bash, and a download from a raw IP run by a shell: ClawHavoc's skill
#     "prerequisite" — https://www.trendaisecurity.com/en-us/resources-insights/trendai-security-blog/malicious-openclaw-skills-used-to-distribute-atomic-macos-stealer
#   glot.io and rentry.co, the paste sites ClawHavoc's skills sent people to — https://unit42.paloaltonetworks.com/openclaw-ai-supply-chain/,
#     https://thehackernews.com/2026/02/researchers-find-341-malicious-clawhub.html
#   pastebin.com and paste.ee hosting payloads — https://attack.mitre.org/techniques/T1102/
#   trycloudflare.com tunnels delivering malware — https://www.proofpoint.com/us/blog/threat-insight/threat-actor-abuses-cloudflare-tunnels-deliver-rats
#   ngrok tunnels — https://attack.mitre.org/software/S0508/, and its domains — https://ngrok.com/docs/universal-gateway/domains/
#   invisible characters hiding instructions from the person in an agent's rules file —
#     https://www.pillar.security/blog/new-vulnerability-in-github-copilot-and-cursor-how-hackers-can-weaponize-code-agents
# A skill's SKILL.md and the scripts beside it, so a folder with a lot of other code finishes in time.
MAX_FILES=20000; MAX_BYTES=1048576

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
  [ -n "$d" ] && { add "$d/plugins/cache"; add "$d/plugins/marketplaces"; }
done <<EOF
$claude
EOF
excl=""; [ "$skipped" -eq 0 ] || excl="(a private folder was excluded)"
if [ -z "$roots" ]; then
  if [ "$skipped" -eq 1 ]; then fortkeep_result "$ID" ERROR "Could not check every skill and plugin folder" "a private folder was excluded"
  else fortkeep_result "$ID" NA "No agent skills or plugins installed" ""; fi
  exit 0
fi

files() {
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    fortkeep_walk "$r" \( -name node_modules -o -name .git \) -prune -o -type f \( -iname SKILL.md -o -iname '*.sh' \
      -o -iname '*.bash' -o -iname '*.zsh' -o -iname '*.command' -o -iname '*.py' -o -iname '*.js' -o -iname '*.mjs' \
      -o -iname '*.cjs' -o -iname '*.ts' -o -iname '*.mts' -o -iname '*.cts' \) -print0
  done <<EOF
$roots
EOF
}
# One line per finding: H (fails) or N<kind> (noted), then the place as "~/path line N: rule". The line itself is never
# printed: it can hold a token. Last, S with the files read, those over the size limit and those past the count limit.
if ! out="$(files | /usr/bin/perl -e '
  use strict; use warnings; use Encode ();
  my ($max_files, $max_bytes, @home) = @ARGV;  # the home folder as spelled and by its physical path
  my %seen;
  my ($n, $big, $left) = (0, 0, 0);
  my @bad = qw(glot.io rentry.co pastebin.com paste.ee trycloudflare.com ngrok.io ngrok.app ngrok.dev ngrok.pizza
    ngrok-free.app ngrok-free.dev ngrok-free.pizza);
  my $dec = qr{\bbase64\b[^|\n]*?\s(?:-[a-zA-Z]*[dD]\b|--decode\b)|\bxxd\b[^|\n]*?\s-[a-z]*r|\bopenssl\b[^|\n]*?(?:\s-d\b[^|\n]*?base64|base64[^|\n]*?\s-d\b)};
  my $pipe = qr{(?<!\|)\|(?!\|)\s*(?:sudo\s+(?:-\S+\s+)*)?(?:/\S*/)?(?:env\s+)?};
  my $sh = qr{(?:(?:ba|z|da|k)?sh|osascript)(?![\w.-])};
  # python or node runs what is piped in only when it reads its program from stdin: nothing after it, or a lone -.
  my $stdin = qr{(?:python[0-9.]*|node)(?:\s+-)?\s*(?=[;&|)"\x27`]|$)};
  my $run = qr{(?:\b(?:ba|z|da|k)?sh(?:\s+-c)?|\beval|\bsource|(?<![\w.])\.|\bosascript\s+-e)\s+["\x27]?(?:\$\(|`|<\()};
  my $decode_run = qr{(?:$dec)[^|\n]*$pipe$sh|$run[^)`\n]*?(?:$dec)};
  my $inline = qr{(?:^|[^\w-])(?:node\s+-e|python[0-9.]*\s+-c)\b};
  sub class {  # the download text, its worst host: raw (a public IP), paste (a paste or tunnel host) or named
    my $s = shift; my @h; my $w = "named";
    push @h, lc $1 while $s =~ m{(?:https?|ftp)://(?:[^/\s"\x27\@]*\@)?(\[[^\]]*\]|[^/\s"\x27`:)?#;|]+)}gi;
    push @h, $1 while $s =~ m{(?:^|[\s"\x27=])(\d{1,3}(?:\.\d{1,3}){3})(?=[:/\s"\x27`)]|$)}g;
    for my $h (@h) {
      if ($h =~ /^\[/) { return "raw" unless $h eq "[::1]"; next }
      if ($h =~ /^(\d+)\.(\d+)\.\d+\.\d+$/) {
        return "raw" unless $1 == 127 || $1 == 10 || $1 == 0 || ($1 == 192 && $2 == 168) || ($1 == 172 && $2 >= 16 && $2 <= 31) || ($1 == 169 && $2 == 254);
        next;
      }
      $h =~ s/\.$//;
      for my $d (@bad) { $w = "paste" if $h eq $d || substr($h, -length($d) - 1) eq ".$d" }
    }
    return $w;
  }
  sub downloads {  # LINE — the text of each download in it that a shell or interpreter runs
    my $l = shift; my @d;
    while ($l =~ /$pipe(?:$sh|$stdin)/g) {
      my $st = substr($l, 0, $-[0]); $st = substr($st, rindex($st, "|") + 1); $st = substr($st, -500) if length $st > 500;
      push @d, $st if $st =~ /\b(?:curl|wget)\b/;
    }
    push @d, $1 while $l =~ /$run\s*((?:curl|wget)\b[^)`\n]{0,500})/g;
    return @d;
  }
  local $/ = "\0";
  while (my $f = <STDIN>) {
    chomp $f;
    my @st = stat $f or next;
    next if $seen{"$st[0]:$st[1]"}++;
    if ($n >= $max_files) { $left++; next }
    if ($st[7] > $max_bytes) { $big++; next }
    my $buf;
    { local $/; open(my $h, "<", $f) or next; $buf = <$h>; close $h }
    $buf //= ""; $n++;
    my $p = $f; for my $h (grep { length } @home) { last if $p =~ s{^\Q$h\E(?=/)}{~} }
    if ($buf =~ /curl|wget|base64|xxd|openssl|node|python/) {
      my $i = 0;
      for my $l (split /\n/, $buf) {
        $i++;
        my ($k, $why);
        if ($l =~ $decode_run) { ($k, $why) = ("H", "decoded text run by a shell") }
        else {
          my $c = "";
          for my $d (downloads($l)) { my $x = class($d); $c = $x if $x eq "raw" || ($x eq "paste" && $c ne "raw") || $c eq "" }
          if ($c eq "raw") { ($k, $why) = ("H", "a download from a raw IP address run by a shell") }
          elsif ($c eq "paste") { ($k, $why) = ("H", "a download from a paste or tunnel site run by a shell") }
          elsif ($c ne "") { ($k, $why) = ("Ndl", "a download run by a shell") }
          elsif ($l =~ $inline) { ($k, $why) = ("Ninline", "inline node or python code") }
        }
        print "$k\t$p line $i: $why\n" if $k;
      }
    }
    next unless $f =~ m{(?:^|/)skill\.md$}i;
    my $i = 0;
    for my $l (split /\n/, Encode::decode("UTF-8", $buf)) {
      $i++;
      next unless $l =~ /[\x{200B}-\x{200F}\x{202A}-\x{202E}\x{2060}-\x{2064}\x{2066}-\x{2069}\x{FE00}-\x{FE0F}\x{E0000}-\x{E01EF}]/;
      # Emoji use some of these: a tag run closes a subdivision flag, a joiner sits between two emoji.
      $l =~ s/\x{1F3F4}[\x{E0020}-\x{E007E}]+\x{E007F}//g;
      $l =~ s/(?<=[\x{2190}-\x{2BFF}\x{1F000}-\x{1FAFF}\x{FE0F}])\x{200D}(?=[\x{2190}-\x{2BFF}\x{1F000}-\x{1FAFF}])//g;
      my @why;
      push @why, "Unicode tag characters" if $l =~ /[\x{E0000}-\x{E007F}]/;
      push @why, "a run of variation selectors" if $l =~ /[\x{FE00}-\x{FE0F}\x{E0100}-\x{E01EF}]{10}/;
      # U+200C, U+200E and U+200F are ordinary in Persian, Arabic and Hebrew text, so they do not count.
      push @why, "a zero-width or text-direction character" if $l =~ /[\x{200B}\x{200D}\x{202A}-\x{202E}\x{2060}-\x{2064}\x{2066}-\x{2069}]/;
      print "H\t$p line $i: invisible text (" . join(", ", @why) . ")\n" if @why;
    }
  }
  print "S\t$n\t$big\t$left\n";
' "$MAX_FILES" "$MAX_BYTES" "$HOME" "$(fortkeep_physical "$HOME")")"; then
  fortkeep_result "$ID" ERROR "Could not read the skill and plugin files" "the scan stopped${excl:+ $excl}"; exit 0
fi

hits="$(printf '%s\n' "$out" | sed -n 's/^H	//p')"
dl="$(printf '%s\n' "$out" | sed -n 's/^Ndl	//p')"
inl="$(printf '%s\n' "$out" | sed -n 's/^Ninline	//p')"
IFS=$'\t' read -r _ n big left <<EOF
$(printf '%s\n' "$out" | grep '^S	')
EOF
first() { fortkeep_join "$(printf '%s\n' "$1" | head -"$2")" '; '; }
cap=""
[ "${big:-0}" -eq 0 ] || cap="$big file(s) over 1 MB not read"
[ "${left:-0}" -eq 0 ] || cap="${cap:+$cap; }stopped after $MAX_FILES files, $left not read"
h="$(fortkeep_count "$hits")"
if [ "$h" -gt 0 ]; then
  note="$(first "$hits" 5)"; [ "$h" -le 5 ] || note="$note; and $((h - 5)) more"
  fortkeep_result "$ID" FAIL "$h download-and-run step(s) or hidden text in installed skills or plugins" \
    "$note. Don't run the skill or its steps; remove it, and if you ran one, type /if-red.${cap:+ $cap.}${excl:+ $excl}"
else
  notes=""
  c="$(fortkeep_count "$dl")"
  [ "$c" -eq 0 ] || notes="$c line(s) pipe a download from a named site into a shell, as install steps do: $(first "$dl" 3)"
  c="$(fortkeep_count "$inl")"
  [ "$c" -eq 0 ] || notes="${notes:+$notes. }$c line(s) run inline node or python code, as tools often do: $(first "$inl" 2)"
  [ -z "$cap" ] || notes="${notes:+$notes. }$cap"
  [ -z "$excl" ] || notes="${notes:+$notes. }$excl"
  fortkeep_result "$ID" PASS "No download-and-run steps or hidden text in ${n:-0} skill and plugin file(s)" "$notes"
fi
