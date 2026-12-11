#!/usr/bin/perl
# The rules BL-SE-10 counts by and its fix redacts by, in one place: transcript-scrub.sh (beside this file) feeds it the
# files, and both the check and the fix run that. Never prints a value, a line or a file name: counts only.
#
# Usage: transcript-scrub.pl count|apply SECONDS. Reads NUL-separated records on stdin:
#   "\001KIND", then LABEL and ROOT — a transcript folder (KIND claude, codex or file) and how to name it
#   "\002" — the folder's listing was incomplete;  "\003" — a private folder was left out
#   ".NAME.fortkeep-PID" — this tool's own temporary file, removed in apply mode once its process is gone
#   "\005PATH" — a private folder, re-checked against every file;  anything else — a file in the current folder
# Prints STORE LABEL FOUND FILES_WITH READ UNREADABLE COMPRESSED per folder, KIND NAME COUNT per kind of value found,
# in apply mode LEFT REASON COUNT and REDACTED VALUES FILES, then PRIVATE if one was left out, DONE FILES_DONE
# FILES_IN_ALL, and in apply mode a last line saying in words what was redacted and what was left. SECONDS (0: none) is
# the time budget: no file is started after it, and a file cut short is never rewritten.
#
# apply rewrites a file that holds a value through a temporary file beside it (".NAME.fortkeep-PID", which no agent
# loads as a session), flushed to disk and renamed over it with the file's mode and times. It leaves a file alone when
# a session may be using it (written to in the last 10 minutes, open in a program, or changed during the rewrite), when
# it has other hard links (they would keep the secrets), or when it isn't the person's own.
use strict;
use warnings;
use Fcntl qw(O_WRONLY O_CREAT O_EXCL);
use IO::Handle;
use Encode qw(decode);
use Unicode::Normalize qw(NFC);

my ($mode, $budget) = @ARGV;
die "usage: transcript-scrub.pl count|apply SECONDS\n" unless defined $budget && $mode =~ /^(count|apply)$/ && $budget =~ /^\d+$/;
my $apply = $mode eq 'apply';
my $deadline = $budget ? time + $budget : 0;

# Whole tokens: formats each issuer made distinctive on purpose, and each a rule of gitleaks' default set (rule id in
# brackets; https://github.com/gitleaks/gitleaks/blob/master/config/gitleaks.toml). Every alternative starts with a
# literal, so perl searches for all of them at once; the boundary before a token is checked in code, as a lookbehind
# here would make perl try the whole pattern at every position. Every part is bounded.
my @TOKENS = (
  # GitHub [github-pat, github-oauth, github-app-token, github-refresh-token, github-fine-grained-pat]:
  # https://github.blog/2021-04-05-behind-githubs-new-authentication-token-formats/
  'ghp_[A-Za-z0-9]{36}', 'gho_[A-Za-z0-9]{36}', 'ghu_[A-Za-z0-9]{36}', 'ghs_[A-Za-z0-9]{36}', 'ghr_[A-Za-z0-9]{36}',
  'github_pat_\w{82}',
  # GitLab personal access tokens [gitlab-pat]
  'glpat-[\w-]{20,200}',
  # AWS access key IDs, long-term and temporary [aws-access-token]:
  # https://docs.aws.amazon.com/IAM/latest/UserGuide/reference_identifiers.html
  'AKIA[A-Z2-7]{16}', 'ASIA[A-Z2-7]{16}',
  # Slack bot, user and app-level tokens [slack-bot-token, slack-user-token, slack-app-token]:
  # https://api.slack.com/authentication/token-types
  'xoxb-[0-9]{10,13}-[0-9]{10,13}[A-Za-z0-9-]{0,64}', 'xoxp(?:-[0-9]{10,13}){3}-[A-Za-z0-9-]{28,34}',
  'xoxe(?:-[0-9]{10,13}){3}-[A-Za-z0-9-]{28,34}', 'xapp-[0-9]-[A-Z0-9]{1,32}-[0-9]{1,32}-[a-z0-9]{1,128}',
  # Anthropic API and admin keys [anthropic-api-key, anthropic-admin-api-key]
  'sk-ant-api03-[\w-]{93}AA', 'sk-ant-admin01-[\w-]{93}AA',
  # OpenAI project, service-account, admin and older user keys [openai-api-key]; T3BlbkFJ is "OpenAI" in base64
  'sk-proj-[\w-]{58,74}T3BlbkFJ[\w-]{58,74}', 'sk-svcacct-[\w-]{58,74}T3BlbkFJ[\w-]{58,74}',
  'sk-admin-[\w-]{58,74}T3BlbkFJ[\w-]{58,74}', 'sk-[A-Za-z0-9]{20}T3BlbkFJ[A-Za-z0-9]{20}',
  # Stripe live secret and restricted keys [stripe-access-token]: https://docs.stripe.com/keys. Test keys stay out:
  # Stripe's documentation prints one in its examples.
  'sk_live_[A-Za-z0-9]{24,99}', 'rk_live_[A-Za-z0-9]{24,99}',
  # npm access tokens [npm-access-token]
  'npm_[A-Za-z0-9]{36}',
  # SendGrid API keys [sendgrid-api-token]
  'SG\.[\w-]{22}\.[\w-]{43}',
  # DigitalOcean personal access tokens [digitalocean-pat]
  'dop_v1_[a-f0-9]{64}',
  # Shopify access tokens and shared secrets [shopify-access-token, shopify-custom-access-token,
  # shopify-private-app-access-token, shopify-shared-secret]
  'shpat_[a-fA-F0-9]{32}', 'shpca_[a-fA-F0-9]{32}', 'shppa_[a-fA-F0-9]{32}', 'shpss_[a-fA-F0-9]{32}',
);
my $TOKEN = do { my $alts = join '|', @TOKENS; qr/(?:$alts)(?![A-Za-z0-9_])/ };
sub token_kind {  # TOKEN — its kind, as the results name it
  local $_ = shift;
  return /^gh|^github_pat_/ ? 'GitHub token' : /^glpat-/ ? 'GitLab token' : /^A[KS]IA/ ? 'AWS access key ID'
    : /^x(?:ox|app)/ ? 'Slack token' : /^sk-ant-/ ? 'Anthropic API key' : /^sk-/ ? 'OpenAI API key'
    : /^[sr]k_live_/ ? 'Stripe secret key' : /^npm_/ ? 'npm token' : /^SG\./ ? 'SendGrid API key'
    : /^dop_/ ? 'DigitalOcean token' : 'Shopify token';
}

# The body of a PEM private key [private-key; RFC 7468], written on one line as JSON writes it (\n between lines). The
# BEGIN and END lines stay, the body is replaced. Only 64 characters or more count, so a cut-down example doesn't.
my $PEM = qr/-----BEGIN[ A-Z0-9_-]{0,100}PRIVATE KEY(?: BLOCK)?-----\K[A-Za-z0-9+\/=\\ \t]{64,16384}?(?=-----END[ A-Z0-9_-]{0,100}PRIVATE KEY)/;

# An HTTP bearer token, `Authorization: Bearer TOKEN` (RFC 6750, section 2.1: https://www.rfc-editor.org/rfc/rfc6750),
# also as a JSON or nested-JSON header ("Authorization": "Bearer TOKEN"). Only the token is replaced.
my $BEARER = qr/(?:Authorization|authorization|AUTHORIZATION)(?:\\{0,7}["'])?[ \t]{0,5}[:=][ \t]{0,5}(?:\\{0,7}["'])?(?:Bearer|bearer|BEARER)[ \t]{1,5}\K[A-Za-z0-9._~+\/-]{20,4096}=*/;

# KEY=value and KEY: value, where the name holds a word that names a secret: only the value is replaced. The value may
# sit in quotes, escaped once or more when the line is JSON inside JSON. The name is spelled out in each case it is
# written in, so perl searches for the words at once instead of trying a case-insensitive pattern at every position.
# A suffix is _WORD parts only, so `tokenizer:` or `tokens:` never count. Every part before the value is bounded: an
# unbounded part before the separator made the match quadratic on 400K-character lines.
my $WORDS = 'API_KEY|api_key|apiKey|ApiKey|APIKEY|apikey|SECRET|secret|Secret|TOKEN|token|Token|PASSWORD|password'
  . '|Password|PASSWD|passwd|_PAT|_pat|PRIVATE_KEY|private_key';
my $KV = qr/($WORDS)((?:_[A-Za-z0-9]{1,24}){0,4})[ \t]{0,3}[=:][ \t]{0,3}(?:\\{0,7}["'])?\K[A-Za-z0-9_\-.\/+=:]{16,}/;
# Redaction is for good, so a name or value in doubt doesn't count. A name that says the value describes a secret
# rather than being one (TOKEN_ID, secret_hash, token_url), or a position in a list or a form's anti-forgery value
# (page_token, NextToken, resumeToken, csrf_token).
my $NOT_SECRET_SUFFIX = qr/_(?:ID|ADDRESS|CONTRACT|ARN|URL|URI|NAME|PATH|FILE|TYPE|HASH|DIGEST|SHA|SHA1|SHA256|CHECKSUM|FINGERPRINT|LEN|LENGTH|COUNT|EXPIRY|TTL)$/i;
my $NOT_SECRET_PREFIX = qr/(?:page|next|cursor|continuation|sync|resume|last|csrf|xsrf)_?$/i;
sub kv_kind {  # NAME_WORD — the kind, as the results name it
  my $w = uc shift; $w =~ s/^_//; $w =~ s/^APIKEY$/API_KEY/; $w =~ s/^PASSWD$/PASSWORD/;
  return "value named like $w";
}

# Never counted: placeholders, values already redacted and documentation examples (AWS documents its keys with ones
# ending in EXAMPLE).
sub placeholder {
  $_[0] =~ /example|xxxx|redacted|placeholder|dummy|sample|changeme|your|fake|(.)\1{5}|0123456|123456789|abcdef/i;
}
# A value must look generated, not written by hand: an unbroken run of 12 or more letters and digits with both in it,
# so a name such as process.env.API_TOKEN, a date or a test value such as dev-secret-1 doesn't count. Nor does a URL,
# a path, a UUID, 40 hex digits (the shape of a git commit id), a blockchain address, or a key that is public by design
# (Google's browser keys start AIza, Mapbox's and Stripe's publishable ones pk.). 64 hex digits do count:
# `openssl rand -hex 32` makes secrets of exactly that shape; a name ending in _HASH or _SHA256 says it is a digest.
sub secret_like {
  my $v = shift;
  return 0 if $v =~ m{://} || $v =~ m{^[/.~]} || $v =~ /^(?:AIza|pk[._])/;
  return 0 if $v =~ /^(?:0x[0-9a-fA-F]{40}|[0-9a-fA-F]{40}|[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12})$/;
  return scalar grep { length >= 12 && /[0-9]/ && /[A-Za-z]/ } split /[^A-Za-z0-9]+/, $v;
}

sub spans {  # LINE — [start, end, kind] of each value to redact, in order, overlapping ones merged
  my @s;
  while ($_[0] =~ /$TOKEN/g) {
    my ($b, $e) = ($-[0], $+[0]);
    # A token starts a word, or follows an escaped newline or tab in JSON.
    if ($b > 0 && substr($_[0], $b - 1, 1) =~ /\w/ && !($b > 1 && substr($_[0], $b - 2, 2) =~ /^\\[nrt]$/)) {
      pos($_[0]) = $b + 1; next;
    }
    my $v = substr($_[0], $b, $e - $b);
    push @s, [$b, $e, token_kind($v), 0] unless placeholder($v);
  }
  while ($_[0] =~ /$PEM/g) {
    push @s, [$-[0], $+[0], 'private key', 1] unless substr($_[0], $-[0], $+[0] - $-[0]) =~ /x{8}/i;
  }
  while ($_[0] =~ /$BEARER/g) {
    my $v = substr($_[0], $-[0], $+[0] - $-[0]);
    push @s, [$-[0], $+[0], 'bearer token', 2] if secret_like($v) && !placeholder($v);
  }
  while ($_[0] =~ /$KV/g) {
    my ($b, $e, $w, $sfx, $k) = ($-[0], $+[0], $1, $2, $-[1]);
    next if $sfx =~ $NOT_SECRET_SUFFIX || substr($_[0], $k > 13 ? $k - 13 : 0, $k > 13 ? 13 : $k) =~ $NOT_SECRET_PREFIX;
    my $v = substr($_[0], $b, $e - $b);
    push @s, [$b, $e, kv_kind($w), 3] if secret_like($v) && !placeholder($v);
  }
  # Where two overlap (GITHUB_TOKEN=<a GitHub token>), the value is counted once, by its most specific kind.
  my @m;
  for my $x (sort { $a->[0] <=> $b->[0] || $a->[3] <=> $b->[3] } @s) {
    if (@m && $x->[0] < $m[-1][1]) { $m[-1][1] = $x->[1] if $x->[1] > $m[-1][1] } else { push @m, [@$x] }
  }
  return @m;
}

sub late { $deadline && time > $deadline }

# A file inside a private folder is never read, whatever spelling the walk reached it by: compared as APFS compares
# names, case and Unicode form aside (the repo's fortkeep_fold).
my (@private, @private_raw);
sub fold { my $s = decode('UTF-8', shift); NFC(lc(uc(NFC($s)))) }
sub is_private { my $p = fold(shift); for (@private) { return 1 if $p eq $_ || index($p, "$_/") == 0 } 0 }

# Whether a program has the file open: 0 no, 1 yes, undef couldn't tell (lsof failed or printed something else).
# Untested: /usr/sbin/lsof is called by its full path, so the tests can't make it fail.
sub in_use {
  my $f = shift;
  my $pid = open(my $p, '-|') // return undef;
  if (!$pid) { open(STDERR, '>&', \*STDOUT); exec '/usr/sbin/lsof', '-w', '-t', '--', $f; exit 127 }
  my ($pids, $other) = (0, 0);
  while (<$p>) { /^\d+$/ ? $pids++ : $other++ }
  close $p;
  my $rc = $? >> 8;
  return undef if $other || ($? & 127);
  return 1 if $pids && $rc == 0;
  return 0 if !$pids && $rc == 1;
  return undef;
}

# A rewrite stopped from outside leaves no temporary file behind; one killed outright leaves one, which a later run
# removes.
our $TMP;
$SIG{$_} = sub { unlink $TMP if defined $TMP; exit 1 } for qw(INT TERM HUP);

# What a transcript is, by its path under its folder; nothing else there is read. Claude Code: a session, a subagent's
# session and a tool's saved output. Codex: a session, compressed or not.
my %IS = (
  claude => qr{^[^/]+/[0-9a-fA-F-]{36}(?:\.jsonl|/subagents/agent-[\w-]+\.jsonl|/tool-results/[^/]+\.txt)$},
  codex => qr{^(?:\d{4}/\d\d/\d\d/)?rollout-[^/]+\.jsonl(?:\.zst)?$},
  file => qr{^$},
);

my (@order, %t, @files, $private, @temps, %found_kind);
{
  local $/ = "\0";
  my ($store, $kind, $root);
  while (my $r = <STDIN>) {
    chomp $r;
    if ($r eq "\003") { $private = 1; next }
    if ($r =~ s/^\005//) { push @private_raw, $r; push @private, fold($r); next }
    if ($r =~ s/^\001//) {
      $kind = $r; chomp($store = <STDIN> // ''); chomp($root = <STDIN> // '');
      # A private folder inside it is pruned from the walk: say that one was left out.
      my $fr = fold($root);
      for my $i (0 .. $#private) { $private = 1 if index($private[$i], "$fr/") == 0 && -e $private_raw[$i] }
      next if $t{$store};
      push @order, $store; $t{$store} = { map { $_ => 0 } qw(found with read unread zst) }; next;
    }
    next unless defined $store;
    if ($r eq "\002") { $t{$store}{unread}++; next }
    my $rel = $r eq $root ? '' : substr($r, 0, length($root) + 1) eq "$root/" ? substr($r, length($root) + 1) : next;
    # This tool's own temporary file, left by a run that was killed, beside a transcript: removed in apply mode once
    # its process is gone. A look-alike anywhere else is not this tool's.
    if (my ($dir, $name, $pid) = $rel =~ m{^((?:.*/)?)\.([^/]+)\.fortkeep-(\d+)$}) {
      push @temps, [$r, $pid] if "$dir$name" =~ ($IS{$kind} // qr/(?!)/);
      next;
    }
    next unless $rel =~ ($IS{$kind} // qr/(?!)/);
    if ($r =~ /\.zst$/) { $t{$store}{zst}++; next }
    push @files, [$store, $r];
  }
}

if ($apply) {
  for (@temps) {
    my ($f, $pid) = @$_;
    my @st = lstat $f;
    next unless @st && -f _ && $st[4] == $>;
    unlink $f unless kill(0, $pid) || !$!{ESRCH};
  }
}

my ($done, $gone, $excluded, $red, $fixed) = (0, 0, 0, 0, 0);
my (%left, %red_kind);
FILE: for my $x (@files) {
  last if late();
  my ($store, $f) = @$x;
  my $c = $t{$store};
  # Left out, not unread: it counts neither as read nor as one the time didn't reach.
  if (is_private($f)) { $private = 1; $excluded++; next }
  my @st = lstat $f;
  unless (@st && -f _) { $gone++; next }  # gone since it was listed (an agent tidied it away), or not a plain file now
  my $h;
  unless (open $h, '<:raw', $f) { $c->{unread}++; $done++; next }
  my ($n, $line, %k) = (0, 0);
  while (my $l = <$h>) {
    for (spans($l)) { $n++; $k{$_->[2]}++ }
    next if ++$line % 1000;
    if (late()) { close $h; last FILE }
  }
  close $h;
  $c->{read}++; $done++;
  next unless $n;
  $c->{found} += $n; $c->{with}++; $found_kind{$_} += $k{$_} for keys %k;
  next unless $apply;
  if ($st[9] > time - 600) { $left{active}++; next }
  if ($st[3] > 1) { $left{linked}++; next }
  if ($st[4] != $>) { $left{foreign}++; next }  # untested: making a file another user owns needs root
  my ($dir, $base) = $f =~ m{^(.*)/([^/]+)$} or next;
  my $tmp = $TMP = "$dir/.$base.fortkeep-$$";
  my ($in, $out);
  unless (open($in, '<:raw', $f) && sysopen($out, $tmp, O_WRONLY | O_CREAT | O_EXCL, 0600) && binmode($out)) {
    unlink $tmp if $out; $left{unwritable}++; next;
  }
  my ($ok, $r, $cut, $bytes, %rk) = (1, 0, 0, 0);
  while (my $l = <$in>) {
    $bytes += length $l;
    for my $s (reverse spans($l)) { substr($l, $s->[0], $s->[1] - $s->[0]) = '[REDACTED]'; $r++; $rk{$s->[2]}++ }
    print {$out} $l or do { $ok = 0; last };
    if (late()) { $cut = 1; last }
  }
  close $in;
  $ok = 0 unless $out->flush && $out->sync;
  close $out or $ok = 0;
  if ($cut) { unlink $tmp; last FILE }
  # A read that ended early would cut the transcript short: only a whole copy replaces it. Untested: the reads are raw
  # bytes with perl's environment cleared, so the tests can't make one come up short.
  unless ($ok && $bytes == $st[7]) { unlink $tmp; $left{unwritable}++; next }
  # Renamed over the original only if no program holds it open (a session left idle keeps its file open and would go
  # on writing to the replaced one, losing every later turn) and it is still the file that was read.
  my $use = in_use($f);
  unless (defined $use) { unlink $tmp; $left{unchecked}++; next }
  my @now = lstat $f;
  if ($use || !@now || $now[1] != $st[1] || $now[7] != $st[7] || $now[9] != $st[9]) { unlink $tmp; $left{active}++; next }
  # Known gap: a line appended between this check and the rename (well under a millisecond here) is lost. It takes a
  # file left alone for 10 minutes and a write landing in that instant; the prompt history, which every session
  # appends to, is the likeliest place, and the cost is one line of it.
  if (chmod($st[2] & 07777, $tmp) && utime($st[8], $st[9], $tmp) && rename($tmp, $f)) {
    $red += $r; $fixed++; $red_kind{$_} += $rk{$_} for keys %rk;
  } else { unlink $tmp; $left{unwritable}++ }
}
undef $TMP;

sub kinds {  # HASH — "2 GitHub token(s), 3 value(s) named like TOKEN", most first
  my $h = shift;
  join ', ', map { my $n = $h->{$_}; /^value/ ? "$n $_" =~ s/^(\d+) value/$1 value(s)/r : "$n $_(s)" }
    sort { $h->{$b} <=> $h->{$a} || $a cmp $b } keys %$h;
}
my $total = @files - $gone - $excluded;
for my $s (@order) { print join("\t", 'STORE', $s, @{$t{$s}}{qw(found with read unread zst)}), "\n" }
for (sort { $found_kind{$b} <=> $found_kind{$a} || $a cmp $b } keys %found_kind) { print "KIND\t$_\t$found_kind{$_}\n" }
if ($apply) {
  print "LEFT\t$_\t$left{$_}\n" for sort keys %left;
  print "REDACTED\t$red\t$fixed\n";
}
print "PRIVATE\n" if $private;
print join("\t", 'DONE', $done, $total), "\n";
exit 0 unless $apply;
# The last line, for the fix and the weekly job: what was redacted and what was left, in words.
my %why = (active => 'a session may be using', linked => 'with other hard links, which would keep the secrets',
  foreign => "that aren't yours", unchecked => "that couldn't be checked for a program using them",
  unwritable => "that couldn't be read or rewritten");
my @said = ("Redacted $red value(s) in $fixed transcript file(s)" . ($red ? ': ' . kinds(\%red_kind) : ''));
push @said, 'left ' . join(', ', map { "$left{$_} file(s) $why{$_}" } sort keys %left) if %left;
my $zst = 0; $zst += $t{$_}{zst} for @order;
push @said, ($total - $done) . ' file(s) not reached in time' if $done < $total;
push @said, "$zst compressed Codex session(s) can't be read with macOS's own tools" if $zst;
print join('; ', @said), ".\n";
