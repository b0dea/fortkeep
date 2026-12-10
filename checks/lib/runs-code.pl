#!/usr/bin/perl
# Does a command run code it downloads or decodes, and where from? One matcher for every check that reads agent
# configs, skills and plugins (GD-AI-03, GD-AI-04). Load it with `require`; run on its own, it prints for each line of
# stdin what it runs (decode, download, inline or none) and the worst host it downloads from (or -).
# Paste and tunnel hosts:
#   glot.io and rentry.co, the paste sites ClawHavoc's skills sent people to — https://unit42.paloaltonetworks.com/openclaw-ai-supply-chain/,
#     https://thehackernews.com/2026/02/researchers-find-341-malicious-clawhub.html
#   pastebin.com and paste.ee hosting payloads — https://attack.mitre.org/techniques/T1102/
#   trycloudflare.com quick tunnels — https://www.proofpoint.com/us/blog/threat-insight/threat-actor-abuses-cloudflare-tunnels-deliver-rats,
#     https://developers.cloudflare.com/tunnel/get-started/quick-tunnels/
#   ngrok tunnels — https://attack.mitre.org/software/S0508/, and its domains — https://ngrok.com/docs/universal-gateway/domains/
# Free hosting: SANDWORM_MODE exfiltrated to a workers.dev host —
#   https://endorlabs.com/learn/sandworm-mode-dissecting-a-multi-stage-npm-supply-chain-attack
package RunsCode;
use strict;
use warnings;

my @PASTE = qw(glot.io rentry.co pastebin.com paste.ee trycloudflare.com ngrok.io ngrok.app ngrok.dev ngrok.pizza
  ngrok-free.app ngrok-free.dev ngrok-free.pizza);
my @FREE = qw(workers.dev pages.dev);

# A pipeline stage: anything up to the next |, ;, & or line end, except the & of a redirection (2>&1, &>).
my $stage = qr/(?:[^|;&\n]|(?<=[<>])&|&(?=>))*+/;
my $pipe = qr/\|(?!\|)&?/;
my $path = qr{(?:[^\s|;&"'`]*/)?};
my $fetch = qr/(?<![\w.-])(?:curl|wget)(?![\w.-])/;
# What may come before the program a pipe feeds: sudo and its options, env and its options, VAR=value words.
my $sudo = qr/sudo(?:\s+(?:-[A-Za-z]*[ugCDprtTU]\s+[^\s|;&]+|--(?:user|group)\s+[^\s|;&]+|-[A-Za-z]+|--[\w-]+(?:=[^\s|;&]*)?))*/;
my $env = qr/env(?:\s+(?:-[uPSC]\s+[^\s|;&]+|-[A-Za-z]+|--[\w-]+(?:=[^\s|;&]*)?))*/;
my $assign = qr/[A-Za-z_]\w*=(?:"[^"]*"|'[^']*'|[^\s|;&]*)/;
my $prefix = qr/(?:$path(?:$sudo|$env|exec|nohup)\s+|$assign\s+)*/;
# A program that runs what is piped in, only when it reads its program from stdin: a shell with nothing but options
# after it (-c runs its argument, a file argument runs that file) or with -s; osascript without -e or a script file;
# python or node with nothing after them, or a lone -.
my $end = qr/\s*(?=[;&|)"'`\\]|$)/;
my $shopt = qr/\s+(?:[-+][abd-zA-Z]*o\s+\w+|[-+][abd-zA-Z]*)/;  # any option but -c
my $sh_stdin = qr/(?:(?:ba|z|da|k)?sh(?![\w.-])(?:$shopt)*(?:\s+-[A-Za-z]*s[A-Za-z]*(?![\w-])|$end)
  |osascript(?![\w.-])(?:\s+-[lsi]\w*(?:\s+(?!-)\w+)?)*$end)/x;
my $py_stdin = qr/(?:python[0-9.]*|node)(?:\s+-(?![\w-])|\s*(?=[;&|)"'`\\]|$))/;
my $runner = qr/\s*$prefix$path(?:$sh_stdin|$py_stdin)/;
# Decoding: base64 -d/-D/--decode (flags may be combined, -di), xxd -r, openssl ... -d.
our $decoder = qr{(?<![\w.-])(?:base64(?![\w.-])[^|;&\n]*?\s(?:-[A-Za-z]*[dD][A-Za-z]*|--decode)(?![\w-])
  |xxd(?![\w.-])[^|;&\n]*?\s-[A-Za-z]*r[A-Za-z]*(?![\w-])|openssl(?![\w.-])[^|;&\n]*?\s-d(?![\w-]))}x;
# A program handed the output of $( ), backticks or <( ) as its code: sh -c "$(...)", bash <(...), eval, source, ., and
# osascript -e, python -c, node -e. It starts a command: at the start, after a space, a separator or a quote, never
# inside a word (or a long base64 run, which would make the search slow).
my $sub = qr{(?<![^\s|;&()<"'`=])(?:$path(?:ba|z|da|k)?sh(?:\s+(?:-o\s+\w+|[-+][A-Za-z]+))*|eval|source|(?<![^\s;&|(])\.|$path\bosascript(?:\s+-e)?
  |python[0-9.]*\s+-c|node\s+-e)\s+\\?["']?(?:\$\(|`|<\()}x;
# Text that describes the attack rather than carries it: the decoded input is a placeholder (..., an ellipsis, <blob>).
my $ph = qr/["']?(?:\.\.\.|\xe2\x80\xa6|<[^<>|\s]+>)["']?/;
my $placeholder = qr/(?:echo|printf)\s+$ph\s*$pipe\s*$decoder|$decoder\s+$ph(?=\s|$)/;

sub runs {  # TEXT — ("decode") when it runs decoded text, ("download", the download commands) when it runs downloads, or ()
  my $t = shift;
  $t =~ s/(\\|\|)[ \t]*\r?\n/$1 eq "|" ? "| " : " "/ge;  # a command continued on the next line (after \ or |)
  return ("decode") if ($t =~ /$decoder$stage(?:$pipe$stage)*?$pipe$runner/ || $t =~ /$sub[^)`\n]*?$decoder/) && $t !~ $placeholder;
  my @d;
  push @d, $1 while $t =~ /($fetch$stage)(?:$pipe$stage)*?$pipe$runner/g;
  push @d, $1 while $t =~ /$sub[^)`\n]*?($fetch[^)`\n]*)/g;
  return @d ? ("download", @d) : ();
}

sub inline { $_[0] =~ /(?:^|[^\w-])(?:node\s+(?:-e|--eval)|python[0-9.]*\s+-c)(?![\w-])/ }  # TEXT — runs code written inline

sub url_host {  # URL — its host, lower case, without brackets' contents changed; the scheme may be missing
  my $a = shift;
  $a =~ s{^[a-z][a-z0-9+.-]*://}{}i;
  # Cut at the path before taking what follows a user name: browsers and Node read \ as / in an http(s) URL.
  $a =~ s{[/?#\\].*}{}s;
  $a =~ s/.*@//s;
  if ($a =~ /^(\[[^\]]*\])/) { $a = $1 } else { $a =~ s/:.*//s }
  $a =~ s/%([0-9a-f]{2})/chr hex $1/gei;
  $a = lc $a; $a =~ s/\.$//;
  return $a;
}

sub hosts {  # TEXT — the hosts of the URLs in it, also of those written without a scheme, which curl and wget take
  my $s = shift; my @h;
  push @h, url_host($1) while $s =~ m{\b([a-z][a-z0-9+.-]*://[^\s"'`<>|;)]*)}gi;
  push @h, url_host($1) while $s =~ m{(?:^|[\s"'=])([a-z0-9-]+(?:\.[a-z0-9-]+)*\.[a-z][a-z0-9-]*(?::\d+)?(?:/[^\s"'`<>|;)]*)?)(?=[\s"'`)]|$)}gi;
  push @h, url_host($1) while $s =~ m{(?:^|[\s"'=])((?:0x[0-9a-f]+|\d+)(?:\.(?:0x[0-9a-f]+|\d+)){3}(?:[:/][^\s"'`<>|;)]*)?)(?=[\s"'`)]|$)}gi;
  push @h, url_host($1) while $s =~ m{(?:^|[\s"'=])((?:0x[0-9a-f]+|\d+)[:/][^\s"'`<>|;)]*)}gi;
  return @h;
}

sub ipv4 {  # HOST — its 32-bit value when it is an IPv4 address in any form URL parsers accept (1.2.3.4, 0x7f000001,
  # 3232235777, 0177.1), else undef
  my @p = split /\./, shift, -1;
  return undef unless @p && @p <= 4 && $p[-1] =~ /^(?:0x[0-9a-f]*|\d+)$/i;
  my @n;
  for (@p) {
    if (/^0x([0-9a-f]*)$/i) { push @n, hex($1 eq "" ? "0" : $1) }
    elsif (/^0[0-7]+$/) { push @n, oct $_ }
    elsif (/^\d+$/) { push @n, $_ }
    else { return undef }
  }
  my $last = pop @n; my $v = 0;
  for my $x (@n) { return undef if $x > 255; $v = $v * 256 + $x }
  return undef if $last >= 256 ** (4 - @n);
  return $v * 256 ** (4 - @n) + $last;
}

sub v4_class {
  my ($a, $b) = ($_[0] >> 24, ($_[0] >> 16) & 255);
  return "local" if $a == 127 || $a == 0;
  return "private" if $a == 10 || ($a == 172 && $b >= 16 && $b <= 31) || ($a == 192 && $b == 168) || ($a == 169 && $b == 254)
    || ($a == 100 && $b >= 64 && $b <= 127);  # 100.64/10: carrier-grade NAT, where Tailscale gives its addresses
  return "raw";
}

sub v6_class {  # ADDRESS, without brackets
  my $s = lc shift; $s =~ s/%.*//;
  if ($s =~ s/:(\d+)\.(\d+)\.(\d+)\.(\d+)$/sprintf(":%x:%x", $1 * 256 + $2, $3 * 256 + $4)/e) {}
  my ($l, $r) = split /::/, $s, 2;
  my @l = grep { length } split /:/, $l // ""; my @r = grep { length } split /:/, $r // "";
  return "raw" if @l + @r > 8 || grep { !/^[0-9a-f]{1,4}$/ } @l, @r;
  my @g = map { hex } @l, (0) x (8 - @l - @r), @r;
  return "local" if !grep({ $_ } @g[0 .. 6]) && $g[7] <= 1;  # :: and ::1
  return v4_class($g[6] * 65536 + $g[7]) if !grep({ $_ } @g[0 .. 4]) && $g[5] == 0xffff;  # ::ffff:a.b.c.d
  return "private" if ($g[0] & 0xfe00) == 0xfc00 || ($g[0] & 0xffc0) == 0xfe80;  # unique local, link-local
  return "raw";
}

sub host_class {  # HOST (from url_host) — raw (a public IP), paste (paste or tunnel site), free (free hosting),
  # private (a private-network address), local (this Mac) or named
  my $h = shift;
  return "local" if $h eq "localhost" || $h =~ /\.localhost$/;
  return v6_class($1) if $h =~ /^\[(.*)\]$/;
  my $v = ipv4($h);
  return v4_class($v) if defined $v;
  for my $d (@PASTE) { return "paste" if $h eq $d || substr($h, -length($d) - 1) eq ".$d" }
  for my $d (@FREE) { return "free" if $h eq $d || substr($h, -length($d) - 1) eq ".$d" }
  return "named";
}

my %RANK = (raw => 6, paste => 5, free => 4, named => 3, private => 2, local => 1);
sub worst {  # CLASS... — the most suspect one, or "" for none
  my $w = "";
  for (@_) { $w = $_ if !$w || $RANK{$_} > $RANK{$w} }
  return $w;
}

sub download_class {  # DOWNLOAD_TEXT... — the worst host they fetch from ("named" when no host is found)
  return worst(map { my @h = hosts($_); @h ? map({ host_class($_) } @h) : "named" } @_);
}

unless (caller) {
  while (my $l = <STDIN>) {
    chomp $l;
    my ($k, @d) = runs($l);
    $k //= inline($l) ? "inline" : "none";
    print "$k ", (@d ? download_class(@d) : "-"), "\n";
  }
}
1;
