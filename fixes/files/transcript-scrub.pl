#!/usr/bin/perl
# The rules BL-SE-10 counts by and its fix redacts by, in one place: transcript-scrub.sh (beside this file) feeds it the
# files, and both the check and the fix run that. Never prints a value, a line or a file name: counts only.
#
# Usage: transcript-scrub.pl count|apply SECONDS. Reads NUL-separated records on stdin: "\001FOLDER" starts the
# transcript folder the next paths belong to, "\002" says its listing was incomplete, "\003" that a private folder was
# left out, any other record is a file. Prints, per folder, tab-separated: STORE FOLDER FOUND FILES_WITH READ
# UNREADABLE ACTIVE COMPRESSED REDACTED; then PRIVATE if one was left out; then DONE FILES_DONE FILES_IN_ALL; and in
# apply mode a last line that says in words what was redacted and left. SECONDS (0: none) is the time budget: no file
# is started after it, and a file cut short is never rewritten.
#
# apply rewrites each file that holds a value through a temporary file beside it, renamed over it only when the file
# didn't change meanwhile, with the file's mode and times. A file modified in the last 10 minutes is left alone: a
# session that is open appends to it.
use strict;
use warnings;
use Fcntl qw(O_WRONLY O_CREAT O_EXCL);

my ($mode, $budget) = @ARGV;
die "usage: transcript-scrub.pl count|apply SECONDS\n" unless defined $budget && $mode =~ /^(count|apply)$/ && $budget =~ /^\d+$/;
my $apply = $mode eq 'apply';
my $deadline = $budget ? time + $budget : 0;

# Whole tokens: formats each issuer made distinctive on purpose, and each a rule of gitleaks' default set (rule id in
# brackets; https://github.com/gitleaks/gitleaks/blob/master/config/gitleaks.toml). Every alternative starts with a
# literal, so perl searches for all of them at once; the boundary before a token is checked in code, as a lookbehind
# here would make perl try the whole pattern at every position.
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

# KEY=value and KEY: value, where the name holds a word that names a secret: only the value is replaced. The name is
# spelled out in each case it is written in, so perl searches for the words at once instead of trying a
# case-insensitive pattern at every position. A suffix is _WORD parts only, so `tokenizer:` or `tokens:` never count.
# Every part is bounded: an unbounded part before the separator made the match quadratic on 400K-character lines.
my $WORDS = 'API_KEY|api_key|apiKey|ApiKey|APIKEY|apikey|SECRET|secret|Secret|TOKEN|token|Token|PASSWORD|password'
  . '|Password|PASSWD|passwd|_PAT|_pat|PRIVATE_KEY|private_key';
my $KV = qr/($WORDS)(?:_[A-Za-z0-9]{1,24}){0,4}[ \t]{0,3}[=:][ \t]{0,3}(?:\\?["'])?\K[A-Za-z0-9_\-.\/+=:]{16,}/;

# Never counted: placeholders, values already redacted and documentation examples (AWS documents its keys with ones
# ending in EXAMPLE). Missing a real secret is better than a false FAIL, so this errs wide.
sub placeholder {
  $_[0] =~ /example|xxxx|redacted|placeholder|dummy|sample|changeme|your|fake|(.)\1{5}|0123456|123456789|abcdef/i;
}
# A KEY=value value must look generated, not written by hand: an unbroken run of 12 or more letters and digits with
# both in it, so a name such as process.env.API_TOKEN, a date or a test value such as dev-secret-1 doesn't count.
# Nor does a URL or a path.
sub secret_like {
  my $v = shift;
  return 0 if $v =~ m{://} || $v =~ m{^[/.~]};
  return scalar grep { length >= 12 && /[0-9]/ && /[A-Za-z]/ } split /[^A-Za-z0-9]+/, $v;
}

sub spans {  # LINE — [start, end] of each value to redact, in order, overlapping ones merged
  my @s;
  while ($_[0] =~ /$TOKEN/g) {
    my ($b, $e) = ($-[0], $+[0]);
    # A token starts a word, or follows an escaped newline or tab in JSON.
    if ($b > 0 && substr($_[0], $b - 1, 1) =~ /\w/ && !($b > 1 && substr($_[0], $b - 2, 2) =~ /^\\[nrt]$/)) {
      pos($_[0]) = $b + 1; next;
    }
    push @s, [$b, $e] unless placeholder(substr($_[0], $b, $e - $b));
  }
  while ($_[0] =~ /$KV/g) {
    # A pagination token (page_token, NextToken) is a position in a list, not a secret.
    next if substr($_[0], $-[1] > 12 ? $-[1] - 12 : 0, $-[1] > 12 ? 12 : $-[1]) =~ /(?:page|next|cursor|continuation|sync)_?$/i;
    my $v = substr($_[0], $-[0], $+[0] - $-[0]);
    push @s, [$-[0], $+[0]] if secret_like($v) && !placeholder($v);
  }
  my @m;
  for my $x (sort { $a->[0] <=> $b->[0] } @s) {
    if (@m && $x->[0] < $m[-1][1]) { $m[-1][1] = $x->[1] if $x->[1] > $m[-1][1] } else { push @m, [@$x] }
  }
  return @m;
}

sub late { $deadline && time > $deadline }

# A rewrite stopped from outside leaves no temporary file behind.
our $TMP;
$SIG{$_} = sub { unlink $TMP if defined $TMP; exit 1 } for qw(INT TERM HUP);

my (@order, %t, @files, $private);
{
  local $/ = "\0";
  my $store;
  while (my $r = <STDIN>) {
    chomp $r;
    if ($r eq "\003") { $private = 1; next }
    if ($r =~ s/^\001//) { $store = $r; next if $t{$store}; push @order, $store; $t{$store} = { map { $_ => 0 } qw(found with read unread active zst redacted fixed) }; next }
    next unless defined $store;
    if ($r eq "\002") { $t{$store}{unread}++; next }
    if ($r =~ /\.zst$/) { $t{$store}{zst}++; next }
    push @files, [$store, $r];
  }
}

my ($done, $gone) = (0, 0);
FILE: for my $x (@files) {
  last if late();
  my ($store, $f) = @$x;
  my $c = $t{$store};
  my @st = lstat $f;
  unless (@st && -f _) { $gone++; next }  # gone since it was listed (an agent tidied it away), or not a plain file now
  my $h;
  unless (open $h, '<', $f) { $c->{unread}++; $done++; next }
  my ($n, $line) = (0, 0);
  while (my $l = <$h>) {
    $n += () = spans($l);
    next if ++$line % 1000;
    if (late()) { close $h; last FILE }
  }
  close $h;
  $c->{read}++; $done++;
  next unless $n;
  $c->{found} += $n; $c->{with}++;
  next unless $apply;
  if ($st[9] > time - 600) { $c->{active}++; next }
  my ($dir, $base) = $f =~ m{^(.*)/([^/]+)$} or next;
  my $tmp = $TMP = "$dir/.$base.fortkeep-$$";
  my ($in, $out);
  unless (open($in, '<', $f) && sysopen($out, $tmp, O_WRONLY | O_CREAT | O_EXCL, 0600)) { $c->{unread}++; next }
  my ($ok, $r, $cut, $bytes) = (1, 0, 0, 0);
  while (my $l = <$in>) {
    $bytes += length $l;
    for my $s (reverse spans($l)) { substr($l, $s->[0], $s->[1] - $s->[0]) = '[REDACTED]'; $r++ }
    print {$out} $l or do { $ok = 0; last };
    if (late()) { $cut = 1; last }
  }
  close $in;
  close $out or $ok = 0;
  if ($cut) { unlink $tmp; last FILE }
  # A read that ended early would cut the transcript short: only a whole copy replaces it.
  unless ($ok && $bytes == $st[7]) { unlink $tmp; $c->{unread}++; next }
  # Renamed over the original only if it is still the file that was read, and no program holds it open: a session
  # left idle keeps its file open and would go on writing to the replaced one, losing every later turn. Such a file
  # is left for the next run.
  my $open = 1;  # unless lsof says otherwise: it exits 1 when no process has the file open
  if (open(my $p, '-|', '/usr/sbin/lsof', '-w', '-t', '--', $f)) { 1 while <$p>; close $p; $open = $? >> 8 != 1 }
  my @now = lstat $f;
  if ($open || !@now || $now[1] != $st[1] || $now[7] != $st[7] || $now[9] != $st[9]) { unlink $tmp; $c->{active}++; next }
  if (chmod($st[2] & 07777, $tmp) && utime($st[8], $st[9], $tmp) && rename($tmp, $f)) { $c->{redacted} += $r; $c->{fixed}++ }
  else { unlink $tmp; $c->{unread}++ }
}

for my $s (@order) {
  my $c = $t{$s};
  print join("\t", 'STORE', $s, @$c{qw(found with read unread active zst redacted)}), "\n";
}
print "PRIVATE\n" if $private;
print join("\t", 'DONE', $done, @files - $gone), "\n";
exit 0 unless $apply;
# The last line, for the fix and the weekly job: what was redacted and what was left, in words.
my %all;
for my $c (values %t) { $all{$_} += $c->{$_} for keys %$c }
my @said = ("Redacted $all{redacted} value(s) in $all{fixed} transcript file(s)");
push @said, "left $all{active} file(s) a session is using (written to in the last 10 minutes, or held open) for the next run" if $all{active};
push @said, "could not read or rewrite $all{unread} file(s) or folder(s)" if $all{unread};
push @said, "the time ran out after $done of " . (@files - $gone) . " file(s); the weekly run reads them all" if $done < @files - $gone;
push @said, "$all{zst} compressed Codex session(s) can't be read with macOS's own tools" if $all{zst};
print join('; ', @said), ".\n";
