#!/bin/bash -p
# Read-only facts about one thing on this Mac, for the /investigate skill and `fortkeep inspect`: a running process, a
# file or app, a launch item, the programs listening for connections, or what was added lately. Facts, never contents:
# a file is opened only to read its type and, for programs, scripts, installers and archives, its SHA-256. Nothing is
# changed and nothing goes over the network (codesign reads and verifies signatures offline; spctl is never run, as its
# assessment can ask Apple's servers). A file kept in the cloud and not downloaded is left unread, as reading it would
# download it.
# Usage: checks/inspect.sh process PID | file PATH | launch LABEL|PATH | listeners | recent [DAYS]
#   PATH is absolute or starts with ~/; DAYS is 1 to 90, 14 when left out.
# Exit: 0 facts printed; 1 couldn't answer (no such process, file or item, or a tool failed); 2 usage or a bad
#   argument; 3 refused: the path is private (a private folder, or a fortkeep file the agent may not read).
# The arguments come from an agent that text on this Mac may have misled, so each is checked strictly and passed to
# commands as one quoted word. Everything read from the Mac is printed through clean(), so a name can't forge a line, a
# terminal escape or reversed text. It runs only stock programs, never a Command Line Tools stub such as /usr/bin/git,
# so Apple's install dialog never opens, and the slow ones under a time limit.
# Started as `bash inspect.sh`: start again in privileged mode, which ignores BASH_ENV, ENV and exported functions.
case $- in *p*) ;; *) exec /usr/bin/env -u BASH_ENV -u ENV /bin/bash -p "$0" "$@" ;; esac
case "$0" in */*) . "${0%/*}/lib/common.sh" ;; *) . ./lib/common.sh ;; esac
fortkeep_clean_start "$0" "$@"
. "$FORTKEEP_LIB_DIR/agents.sh"     # fortkeep_private_physical
. "$FORTKEEP_LIB_DIR/baselines.sh"  # fortkeep_listen_sockets

# Seconds for one slow command (codesign, hashing, du) and for a quick one; the tests shorten each on its own.
LIMIT="${FORTKEEP_INSPECT_LIMIT:-20}"
QUICK="${FORTKEEP_INSPECT_QUICK:-10}"
usage() { echo "usage: checks/inspect.sh process PID | file PATH | launch LABEL|PATH | listeners | recent [DAYS]" >&2; exit 2; }
bad() { echo "inspect: $1" >&2; usage; }
# stdin: invalid UTF-8 becomes U+FFFD; every control, format (text direction, zero-width, BOM), line and paragraph
# separator character and the invisible Hangul fillers become ?; a run of combining marks is cut to 4, so none can
# stack over the lines around it.
clean() { /usr/bin/perl -CO -MEncode -pe '$_ = Encode::decode("UTF-8", $_);
  s/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}\x{115F}\x{1160}\x{3164}\x{FFA0}]/?/g; s/(\p{M}{4})\p{M}+/$1/g'; }
fail() { echo "inspect: $(printf '%s' "$1" | clean)" >&2; exit 1; }
fact() { printf '%s: %s\n' "$1" "$(printf '%s' "$2" | clean)"; }  # LABEL VALUE — one line of the answer
item() { printf '  %s\n' "$(printf '%s' "$1" | clean)"; }       # TEXT — one line of a list
one() { printf '%s' "$1" | clean; }  # TEXT — on one line, for a list that is sorted before it is shown
refuse_private() { echo "Refused: that path is private (a private folder, or a fortkeep file the agent may not read)."; exit 3; }
tilde() { case "$1" in \~/*) printf '%s\n' "$HOME/${1#\~/}" ;; *) printf '%s\n' "$1" ;; esac; }  # PATH — ~/ expanded

under_folder() {  # PATH TARGET — true when PATH, folded, is TARGET (a folder or a file) or inside it, by spelling or
  # by physical path
  local a f d
  [ -n "$2" ] || return 1
  a="$(printf '%s' "$1" | fortkeep_fold)"
  d="$(fortkeep_physical "${2%/*}")" && d="$d/${2##*/}"
  for f in "$2" "$(fortkeep_physical "$2")" "$d"; do
    [ -n "$f" ] || continue
    f="$(printf '%s' "$f" | fortkeep_fold)"
    case "$a/" in "$f"/*) return 0 ;; esac
  done
  return 1
}
private_path() {  # PATH — true when PATH, as spelled or where its links lead, is somewhere the agent may not look: a
  # private folder; the fix backups (copies of start-up files, which can hold keys); or a file of this checkout that a
  # person's session may not read (.claude/hooks/lib.sh's read_ok: the private list, the approval tokens, .git and files
  # named as secrets), wherever the private list and the tokens are kept. In any letter case and by physical path.
  local c d p rp
  for c in "$1" "$(fortkeep_realpath "$1")"; do
    [ -n "$c" ] || continue
    fortkeep_is_private "$c" && return 0
    d="$c"; [ -d "$d" ] || d="${d%/*}"; [ -n "$d" ] || d=/
    [ -d "$d" ] && fortkeep_private_physical "$d" && return 0
    for p in "$c" "$(fortkeep_physical "$d")${c#"$d"}"; do
      under_folder "$p" "$FORTKEEP_BACKUPS" || under_folder "$p" "$FORTKEEP_PRIVATE_PATHS" \
        || under_folder "$p" "$FORTKEEP_REPORTS/.approvals" && return 0
    done
  done
  rp="$(fortkeep_physical "$FORTKEEP_REPO")"; c="$(fortkeep_realpath "$1")"
  case "$c/" in "$rp"/*)
    # shellcheck source=.claude/hooks/lib.sh
    ( CLAUDE_PROJECT_DIR="$FORTKEEP_REPO"; . "$FORTKEEP_REPO/.claude/hooks/lib.sh"; cwd="$rp"; read_ok "$c" file ) \
      >/dev/null 2>&1 || return 0 ;;
  esac
  return 1
}
where() {  # PATH — as shown: ~/ for the home folder, or only that it is private
  if private_path "$1"; then echo "in a private folder (not shown)"; else fortkeep_tilde "$1"; fi
}
answers() {  # PATH — true when PATH answers within the quick limit; a path on a network volume that is gone can hang
  fortkeep_timeout "$QUICK" stat -f %d "$1" >/dev/null 2>&1
  [ $? -ne 142 ] || fail "$(fortkeep_tilde "$1") didn't answer within ${QUICK}s (perhaps a network volume that is gone)"
}
dataless() { case "$(stat -f %Sf "$1" 2>/dev/null)" in *dataless*) return 0 ;; esac; return 1; }  # PATH — kept in the cloud, not on this Mac
ps1() { ps -ww -o "$1=" -p "$2" 2>/dev/null | LC_ALL=C sed 's/^[[:space:]]*//; s/[[:space:]]*$//'; }  # FIELD PID
# The file a process runs, as "INODE<TAB>PATH": lsof's first txt entry. ps's comm is argv[0], which the process sets
# itself (exec -a can name any file), and the kernel's ucomm is only a 16-letter name, so neither confirms a file. lsof
# reads only your own processes without admin: for another account's process this prints nothing.
real_exe() {  # PID
  fortkeep_timeout "$QUICK" lsof -w -a -p "$1" -d txt -Fin 2>/dev/null \
    | awk '/^i/ { i = substr($0, 2) } /^n/ { if (substr($0, 2, 1) == "/") { print i "\t" substr($0, 2); exit } }'
}
plist() {  # KEY PLIST [raw|json] — the value, or nothing when the key isn't there
  # Only a successful answer is a value: on macOS 15, plutil prints its "no value at that key path" error on stdout.
  local v
  v="$(plutil -extract "$1" "${3:-raw}" -o - "$2" 2>/dev/null)" || return 1
  printf '%s\n' "$v"
}
when() { date -r "$1" '+%Y-%m-%d %H:%M'; }  # EPOCH — local time
json1() { jq -cn --arg v "$1" '[$v]'; }  # WORD — as a one-word JSON array, for mask json

# Command lines and launch arguments can carry secrets, and what this prints lands in the agent's transcript, so values
# are hidden unless they are clearly not secret. Shown: the program, option names and `--`, numbers of at most 5
# digits (ports), versions and IPv4 addresses, host:port and user@host, words of letters (with a version number at
# most at the end), paths outside private folders, and URLs cut to scheme, host and path. Hidden, as
# [hidden: N characters]: anything else, and always the value given to an option, header or KEY=VALUE whose name
# suggests a secret (token, secret, pass, pwd, key, auth, cred, bearer, session, cookie, signature, or a whole pw, pin,
# otp), the word after a short option that often takes one (-p -P -a -k -K -u -U -w -W), and any part of a path or URL
# that looks like a token. A colon is shown only in host:port, so user:password, pass: and env: values are hidden. A
# KEY=VALUE shows its name and hides its value unless that is a path, a number of at most 5 digits or a plain word. A
# file:// URL or an @path is a path. ps joins a command's arguments with spaces, so its words are judged one by one.
MASK='
use strict; use warnings; use Unicode::Normalize; use JSON::PP; use Cwd ();
my ($mode, $exe) = @ARGV; my $in = do { local $/; <STDIN> } // "";
my $home = $ENV{HOME} // ""; utf8::decode($home);
my @priv = map { my $e = $_; utf8::decode($e); $e } grep { length } split /\n/, ($ENV{FK_PRIVATE} // "");
our $rel = $ENV{FK_HIDE_RELATIVE} ? 1 : 0;  # the process works in a private folder: a relative name may be inside it
my $secret = qr/token|secret|pass|pwd|key|auth|cred|bearer|session|cookie|signature|(?:^|[-_.])(?:pw|pin|otp)(?:$|[-_.])/i;
my %credopt = map { $_ => 1 } qw(-p -P -a -k -K -u -U -w -W);
my $prefix = qr/(?:^|[^A-Za-z0-9])(?:gh[pousr]_|github_pat_|glpat-|xox[abprs]-|sk-|sk_|rk_|pk_live|AKIA|ASIA|AIza|eyJ|npm_|hf_|ya29\.|shpat_|SG\.)/;
sub hidden { "[hidden: " . length($_[0]) . " characters]" }
sub tokenish { my ($w, $min) = @_; return 1 if $w =~ $prefix;
  for my $r ($w =~ /([A-Za-z0-9+_=-]+)/g) { return 1 if length($r) >= $min && $r =~ /[A-Za-z]/ && $r =~ /[0-9]/ } 0 }
sub private { my $p = shift; $p =~ s{^~/}{$home/}; my $b = $p; utf8::encode($b); my $r = Cwd::abs_path($b);
  my @c = ($p); if (defined $r) { utf8::decode($r); push @c, $r; (my $q = $r) =~ s{^/System/Volumes/Data(?=/)}{}; push @c, $q }
  for my $c (@c) { my $f = NFC(lc(uc(NFC($c)))); for my $e (@priv) { return 1 if $f eq $e || index($f, "$e/") == 0 } } 0 }
sub pathv { my $p = shift;  # a path: shown outside private folders, with any part that looks like a token hidden
  return "[a private folder]" if private($p);
  $p =~ s{^\Q$home\E(?=/|\z)}{~} if length $home;
  $p = join "/", map { tokenish($_, 16) ? "[hidden]" : $_ } split m{/}, $p, -1;
  length($p) > 300 ? substr($p, 0, 300) . "..." : $p }
sub url { my ($s, $rest) = $_[0] =~ m{^([A-Za-z][A-Za-z0-9+.-]*)://(.*)\z}s; $rest =~ s/[?#].*//s;
  my ($host, $path) = $rest =~ m{^([^/]*)(.*)\z}s; $host =~ s/.*\@//s;
  if (lc $s eq "file") { (my $d = $path) =~ s/%([0-9A-Fa-f]{2})/chr hex $1/ge; return "file://" . pathv($d) }
  lc($s) . "://" . $host . join "/", map { tokenish($_, 8) || /[A-Za-z]{24}/ || length($_) > 64 ? "[hidden]" : $_ } split m{/}, $path, -1 }
sub word { my $w = shift;  # clearly not a secret on its own
  return 1 if $w =~ /^[0-9]{1,5}\z/ || $w =~ /^v?[0-9]{1,4}(?:\.[0-9]{1,3}){1,3}\z/;
  return 1 if $w =~ /^[A-Za-z][A-Za-z._-]{0,23}\z/ || ($w =~ /^[a-z][a-z_-]*[0-9]{1,2}(?:\.[0-9]{1,2})?\z/ && length $w <= 24);
  if (my ($h) = $w =~ /^([A-Za-z0-9.-]+|\*):[0-9]{1,5}\z/) {
    return 1 if $h eq "*" || $h eq "localhost" || ($h =~ /\./ && $h =~ /[A-Za-z]/) || $h =~ /^[0-9]{1,3}(?:\.[0-9]{1,3}){3}\z/ }
  if (my ($u, $h) = $w =~ /^([A-Za-z][A-Za-z0-9._-]{0,31})\@([A-Za-z0-9.-]+)\z/) { return 1 if ($h =~ /\./ || $h eq "localhost") && !tokenish($u, 12) }
  0 }
sub value { my ($w, $sec) = @_;
  return "" if $w eq "";
  return hidden($w) if $sec;
  return url($w) if $w =~ m{^[A-Za-z][A-Za-z0-9+.-]*://};
  return "\@" . value(substr($w, 1), 0) if $w =~ m{^\@(?:/|~/)};
  return hidden($w) if $rel && $w !~ m{^(?:/|~/)} && $w !~ /^[0-9]{1,5}\z/;
  return pathv($w) if $w =~ m{^(?:/|~/|\./|\.\./)};
  if (my ($k, $v) = $w =~ /^([A-Za-z_][A-Za-z0-9_.-]*)=(.*)\z/s) {
    return "$k=" if $v eq "";
    return "$k=" . hidden($v) if $k =~ $secret;
    return "$k=" . value($v, 0) if $v =~ m{^\@?(?:/|~/)} || $v =~ m{^[A-Za-z][A-Za-z0-9+.-]*://} || $v =~ /^[A-Za-z_][A-Za-z0-9_.-]*=/;
    return "$k=" . ($v =~ /^[0-9]{1,5}\z/ || $v =~ /^[A-Za-z][A-Za-z._-]{0,23}\z/ ? $v : hidden($v)) }
  return $w if word($w);
  hidden($w) }
if ($mode eq "wherefrom") {  # mdls -raw output: one line per recorded origin, a URL cut down or "other"
  utf8::decode($in);
  for my $s ($in =~ /"((?:[^"\\]|\\.)*)"/g) { print $s =~ m{^(?:https?|ftp)://}i ? url($s) : "other", "\n" }
  exit 0 }
my @w;
if ($mode eq "json") { @w = map { defined $_ ? "$_" : "" } @{ JSON::PP->new->utf8->decode($in) } }
else { utf8::decode($in); $in =~ s/\s+\z//; $exe //= ""; utf8::decode($exe);
  @w = length $exe && index($in, $exe) == 0 ? ($exe, split " ", substr($in, length $exe)) : split " ", $in }
my (@out, $hide);
my $at = $ENV{FK_INLINE_AT} // 0;  # the word where the inline code of a shell or interpreter starts: hidden as one block
for my $i (0 .. $#w) {
  my $w = $w[$i];
  if ($i >= 60) { push @out, "... and " . (@w - 60) . " more"; last }
  # The scheme after an Authorization header (Basic, Bearer) is shown, and the credential after it hidden. After a
  # short option from the list, a path or URL still shows (curl -k https://..., python3 -u job.py), as a path or URL.
  if ($hide) {
    if ($w =~ /^(?:basic|bearer|token|digest)\z/i) { push @out, $w; next }
    if ($hide eq "short" && $w =~ m{^(?:/|~/|[A-Za-z][A-Za-z0-9+.-]*://)}) { push @out, value($w, 0); $hide = 0; next }
    push @out, hidden($w); $hide = 0; next }
  if ($i == 0) { local $rel = 0; push @out, value($w, 0); next }
  if ($mode eq "words" && $at && $i == $at) { push @out, "[inline code: " . (@w - $i) . " words, not shown]"; last }
  if ($w eq "--") { push @out, $w; next }
  if (my ($d, $n, $v) = $w =~ /^(--?)([A-Za-z0-9][A-Za-z0-9_.-]*)=(.*)\z/s) { push @out, "$d$n=" . value($v, $n =~ $secret); next }
  if ($w =~ /^--([A-Za-z0-9][A-Za-z0-9_.-]*)\z/) { push @out, $w; $hide = 1 if $1 =~ $secret; next }
  if ($credopt{$w}) { push @out, $w; $hide = $w eq "-p" ? 1 : "short"; next }  # after -p, even a path-shaped value
  if ($w =~ /^-[A-Za-z0-9]{1,3}\z/) { push @out, $w; next }
  if ($w =~ /^-[A-Za-z0-9]/) { push @out, substr($w, 0, 2) . hidden(substr($w, 2)); next }
  if ($w =~ /^[A-Za-z-]*(?:authorization|token|cookie|api-key|bearer|basic)[:=]?\z/i) { push @out, $w; $hide = 1; next }
  push @out, value($w, 0);
}
my $s = join " ", @out; $s =~ s/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}\x{115F}\x{1160}\x{3164}\x{FFA0}]/?/g; $s =~ s/(\p{M}{4})\p{M}+/$1/g;
binmode STDOUT, ":encoding(UTF-8)"; print "$s\n";
'
mask() {  # json | words [EXE] | wherefrom — stdin: the arguments (or mdls output); prints them masked by the rule above.
  # HIDE_RELATIVE set: the process works in a private folder, so a relative name is hidden too.
  FK_PRIVATE="$({ fortkeep_private_list; printf '%s\n' "$FORTKEEP_BACKUPS"; } | while IFS= read -r e; do
      [ -n "$e" ] || continue; printf '%s\n' "$e"; fortkeep_physical "$e"; fortkeep_realpath "$e"; done | fortkeep_fold)" \
    FK_HIDE_RELATIVE="${HIDE_RELATIVE:-}" FK_INLINE_AT="${INLINE_AT:-}" /usr/bin/perl -e "$MASK" "$@"
}

# What a program's arguments say it runs. A wrapper (env, nohup, caffeinate, arch, nice, timeout, sudo, xargs, open)
# runs another program, so its options are skipped and that program is judged instead; when its options can't be told
# apart from the program, it stops there. An interpreter or shell's signature only says the interpreter is genuine:
# its inline code (after -c or -e, or awk's program text) and the script file it runs are what count. Prints
# "wrapper<TAB>NAME<TAB>PROGRAM" (PROGRAM empty when unknown), "interp<TAB>NAME", "inline<TAB>COUNT<TAB>CHARACTERS"
# (characters empty for ps's words), "inlineat<TAB>WORD" (ps's words: the word where the code starts) and
# "script<TAB>given|unsure<TAB>PATH".
RUNS='
use strict; use warnings; use JSON::PP;
my ($mode, $prog) = @ARGV; my $in = do { local $/; <STDIN> } // "";
my @w = $mode eq "json" ? @{ JSON::PP->new->utf8->decode($in) } : split " ", $in;
sub base { (my $n = shift // "") =~ s{.*/}{}; $n }
my $none = qr/(?!)/;
# interpreter => [its inline-code option in any spelling, an option with the code in the same word, options that take
# a value, options known to take none, options naming the script]
my $shell = [qr/^-[A-Za-z]*c[A-Za-z]*\z/, $none, qr/^(?:-[oO]|--rcfile|--init-file)\z/, qr/^-[A-Za-z]+\z|^--[a-z-]+\z/, $none];
my %by = (osascript => [qr/^-e\z/, $none, qr/^-[lsi]\z/, $none, $none],
  python => [qr/^-[A-Za-z]*c[A-Za-z]*\z/, $none, qr/^-[WXm]\z/, qr/^-[uBEsSOqvbiIPd]+\z/, $none],
  perl => [qr/^-[A-Za-z]*[eE][A-Za-z]*\z/, $none, qr/^-[IMm]\z/, qr/^-[wWTtlnpasxc]+\z/, $none],
  ruby => [qr/^-[A-Za-z]*e[A-Za-z]*\z/, $none, qr/^-[Ir]\z/, qr/^-[wWvdn]+\z/, $none],
  node => [qr/^(?:-[A-Za-z]*[ep][A-Za-z]*|--eval|--print)\z/, qr/^--(?:eval|print)=/, qr/^(?:-r|--require|--import|--loader)\z/, qr/^--[a-z][a-z-]*\z/, $none],
  php => [qr/^-r\z/, $none, qr/^-[cdz]\z/, qr/^-[aqHnes]\z/, qr/^-f\z/], lua => [qr/^-e\z/, $none, qr/^-l\z/, qr/^-[iEvW]\z/, $none],
  expect => [qr/^-c\z/, $none, $none, qr/^-[dDinN]\z/, qr/^-f\z/], awk => [$none, $none, qr/^-[Fv]\z/, $none, qr/^-f\z/],
  java => [$none, $none, qr/^-(?:cp|classpath|-class-path|p|-module-path)\z/, qr/^-[A-Za-z]/, qr/^-jar\z/],
  pwsh => [qr/^-(?:c|Command)\z/i, $none, $none, qr/^-(?:NoProfile|NonInteractive|NoLogo)\z/i, qr/^-File\z/i],
  Rscript => [qr/^-e\z/, $none, $none, qr/^--[a-z-]+\z/, $none], tclsh => [$none, $none, $none, $none, $none],
  swift => [$none, $none, $none, $none, $none]);
sub fam_of { my $n = shift;
  return $shell if $n =~ /^(?:sh|bash|zsh|dash|ksh|csh|tcsh|fish)\z/;
  return $by{$1} if $n =~ /^(python|perl|ruby)[0-9.]*\z/;
  return $by{node} if $n =~ /^(?:node|nodejs|deno|bun)\z/;
  return $by{awk} if $n =~ /^[gnm]?awk\z/;
  return $by{$n} }
my @out;
# ps gives one line of words, so its inline code is found without relying on any wrapper being understood: from the
# first word naming a shell or interpreter, the first later word that is its inline-code option, in any spelling,
# ends what may be shown (awk: its program text). Everything after is one hidden block.
my $rat = 0;
if ($mode ne "json") {
  for my $k (0 .. $#w) {
    my $nm = base($k ? $w[$k] : $prog); my $f = fam_of($nm) or next;  # word 0: the program itself
    my ($inl, $same, $val) = @$f;
    for (my $j = $k + 1; $j < @w; $j++) {
      my $o = $w[$j];
      if ($o =~ $same) { $rat = $j; last }
      if ($o =~ $inl) { $rat = $j + 1 if $j + 1 < @w; last }
      next unless $nm =~ /awk\z/;
      last if $o =~ /^-f/;
      if ($o =~ $val) { $j++; next }
      next if $o =~ /^-/;
      $rat = $j; last }
    last }
}
# wrapper => [options that take a value, options that take none]; a value may also be attached (-n10, -uroot)
my %wrap = (env => [qr/^-[uPC]\z/, qr/^-[i0v]\z|^-\z/], nohup => [$none, $none],
  caffeinate => [qr/^-[tw]\z/, qr/^-[dimsu]+\z/], arch => [qr/^-(?:arch|e|d)\z/, qr/^-(?:x86_64|arm64e?|i386|c|32|64)\z/],
  nice => [qr/^-n\z/, qr/^-[0-9]+\z/], timeout => [qr/^-[sk]\z/, qr/^--(?:signal|kill-after)=|^--(?:preserve-status|foreground|verbose)\z|^-[fpv]\z/],
  sudo => [qr/^-[ugUCDhprtTR]\z/, qr/^-[AbEHKklnPSVv]+\z/], xargs => [qr/^-[EIJLnPRsS]\z/, qr/^-[0oprtx]+\z/]);
my ($i, $name, $stop) = (1, base($prog), 0);
for my $depth (1 .. 4) {
  if ($name eq "open") { $stop = 1; last }
  my $wr = $wrap{$name} or last;
  my ($val, $flag) = @$wr; my $unsure = 0;
  while ($i < @w) {
    my $o = $w[$i];
    if ($name eq "env" && $o =~ /^[A-Za-z_][A-Za-z0-9_]*=/) { $i++; next }
    if ($name eq "env" && $o eq "-S" && $mode eq "json" && $i + 1 < @w) { splice @w, $i, 2, split(" ", $w[$i + 1]); next }
    if ($o eq "--") { $i++; last }
    last unless $o =~ /^-/;
    if ($o =~ $val) { $i += 2; next }
    if ($o =~ $flag) { $i++; next }
    if ($o =~ /^(-[A-Za-z])./ && $1 =~ $val) { $i++; next }
    $unsure = 1; last }
  $i++ if $name eq "timeout" && !$unsure;  # its duration
  if ($unsure || $i >= @w) { $stop = 1; last }
  push @out, "wrapper\t$name\t$w[$i]";
  $name = base($w[$i]); $i++ }
# Stopped at a wrapper it could not read through, or still a wrapper after four: it runs a program not named here.
$stop = 1 if $wrap{$name} || $name eq "open";
push @out, "wrapper\t$name\t" if $stop;
my $f = $stop ? undef : fam_of($name);
if ($f) {
  my ($inl, $same, $val, $flag, $sopt) = @$f;
  my $awk = $name =~ /awk\z/; my $java = $name eq "java";
  push @out, "interp\t$name";
  my ($n, $len, $script, $how, $prev) = (0, 0, undef, "given", "");
  $i++ if $name =~ /^(?:deno|bun)\z/ && ($w[$i] // "") =~ /^(?:run|x)\z/;  # deno run x.ts, bun run x.ts
  for (; $i < @w; $i++) {
    last if $rat && $i >= $rat;  # inline code: never a script file
    my $o = $w[$i];
    if ($o =~ $same) { $n++; $len += length $o; next }
    if ($o =~ $inl && $i + 1 < @w) { $n++; $len += length $w[$i + 1]; $i++; next }
    if ($o =~ $sopt && $i + 1 < @w) { ($script, $how) = ($w[$i + 1], "given"); last }
    if ($o =~ $val) { $i++; $prev = ""; next }
    if ($o eq "--") { $prev = ""; next }
    if ($o =~ /^-/) { $prev = $o =~ $flag ? "" : $o; next }
    if ($awk) { $n++; $len += length $o; last }
    last if $java;  # a class name, not a file
    ($script, $how) = ($o, $prev ? "unsure" : "given") unless $n;
    last }
  push @out, "inline\t$n\t$len" if $n && $mode eq "json";
  push @out, "script\t$how\t$script" if defined $script && !$n && !$rat;
}
push @out, "inline\t1\t", "inlineat\t$rat" if $rat;
print "$_\n" for @out;
'
runs() {  # FACTS — prints what RUNS found, as facts; HIDE_RELATIVE set: the working folder is private
  local k a b
  while IFS=$'\t' read -r k a b; do
    case "$k" in
      wrapper)
        if [ -z "$b" ]; then fact Wrapper "$a runs another program; its signature says nothing about that program"
        else
          case "$b" in /*|\~/*) b="$(where "$(tilde "$b")")" ;; *) b="$(json1 "$b" | mask json)" ;; esac
          fact Wrapper "$a runs $b; its signature says nothing about that program"
        fi ;;
      interp) fact Interpreter "$a: its signature only says the interpreter is genuine, not what it runs" ;;
      inline) fact "Inline code" "$a argument(s)${b:+, $b characters} (not shown): code the shell or interpreter runs" ;;
      script)
        case "$b" in
          /*|\~/*) b="$(where "$(tilde "$b")")" ;;
          *) if [ -n "${HIDE_RELATIVE:-}" ]; then b="a relative name, not shown: its working folder is private"
             else b="$(json1 "$b" | mask json) (relative to its working folder)"; fi ;;
        esac
        if [ "$a" = unsure ]; then fact "Script file" "first file argument (may be an option's value): $b; inspect it next"
        else fact "Script file" "$b; inspect it next"; fi ;;
    esac
  done <<EOF
$1
EOF
}

signature() {  # PATH [deep] — its code signature, read and verified offline by codesign
  local out rc
  if dataless "$1"; then fact Signature "not read: the file is kept in the cloud and isn't on this Mac"; return; fi
  out="$(fortkeep_timeout "$LIMIT" codesign -dv --verbose=2 "$1" 2>&1)"; rc=$?
  [ "$rc" -ne 142 ] || { fact Signature "couldn't read (codesign timed out after ${LIMIT}s)"; return; }
  case "$out" in
    *"not signed at all"*) fact Signature "not signed"; return ;;
    *Identifier=*) ;;
    *) fact Signature "none that codesign can read (exit $rc)"; return ;;
  esac
  case "$out" in
    *Signature=adhoc*) fact Signature "ad hoc: no certificate names a maker" ;;
    *) fact Signature signed ;;
  esac
  fact "Signed by" "$(printf '%s\n' "$out" | awk '/^Authority=/ { sub(/^Authority=/, ""); a = a (a == "" ? "" : " > ") $0 } END { print (a == "" ? "no certificate" : a) }')"
  fact "Team ID" "$(printf '%s\n' "$out" | sed -n 's/^TeamIdentifier=//p' | head -1)"
  fact Identifier "$(printf '%s\n' "$out" | sed -n 's/^Identifier=//p' | head -1)"
  out="$(printf '%s\n' "$out" | sed -n 's/^Notarization Ticket=//p' | head -1)"
  [ -z "$out" ] || fact "Notarization ticket" "$out"
  fortkeep_timeout "$LIMIT" codesign --verify --strict ${2:+--deep} "$1" >/dev/null 2>&1; rc=$?
  case "$rc" in
    0) fact "Signature verifies" yes ;;
    1) fact "Signature verifies" "no: the code was changed after it was signed, or the signature is broken" ;;
    142) fact "Signature verifies" "couldn't tell (codesign timed out after ${LIMIT}s)" ;;
    *) fact "Signature verifies" "couldn't tell (codesign exit $rc)" ;;
  esac
}

stamps() {  # PATH — owner, permissions, flags, created and modified, of PATH itself (a link, not where it leads)
  local s o m f b t
  s="$(stat -f '%Su:%Sg|%Sp|%Sf|%SB|%Sm' -t '%Y-%m-%d %H:%M' "$1" 2>/dev/null)" || { fact Owner "couldn't read"; return; }
  IFS='|' read -r o m f b t <<EOF
$s
EOF
  fact Owner "$o"; fact Permissions "$m"; [ "$f" = - ] || fact Flags "$f"; fact Created "$b"; fact Modified "$t"
}

origin() {  # PATH — the quarantine mark (which app downloaded it, when) and the download's recorded origin
  local q flags t app line n=0 other=0
  if q="$(fortkeep_timeout "$QUICK" xattr -p com.apple.quarantine "$1" 2>/dev/null)" && [ -n "$q" ]; then
    IFS=';' read -r flags t app _ <<EOF
$q
EOF
    case "$t" in *[!0-9a-fA-F]*|'') t="an unknown time" ;; *) t="$(when "$((16#$t))")" ;; esac
    fact Quarantine "set by ${app:-an unnamed app} on $t (flags $flags): macOS marked it as downloaded"
  else
    fact Quarantine "none: macOS hasn't marked it as downloaded, or the mark was removed"
  fi
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    if [ "$line" = other ]; then other=$((other + 1)); continue; fi
    n=$((n + 1))
    if [ "$n" -eq 1 ]; then fact "Downloaded from" "$line"; else fact "Download page" "$line"; fi
  done <<EOF
$(fortkeep_timeout "$QUICK" mdls -raw -name kMDItemWhereFroms "$1" 2>/dev/null | mask wherefrom)
EOF
  [ "$n" -gt 0 ] || [ "$other" -gt 0 ] || fact "Downloaded from" "not recorded"
  [ "$other" -eq 0 ] || fact "Other origins" "$other, such as a mail message (not shown)"
}

# A regular file is read only through an open handle, in two steps, so swapping a link in at any moment can't make it
# read a private file: "open" opens the path and asks the handle for the path it really is (F_GETPATH), which must
# pass the private check before anything about the file is said; "read" opens that checked path again and reads only
# if it is still the same file (device and inode). The type is printed before the hash, so a time limit costs only
# the hash. A file with other names (hard links), one of which may be private, gets neither. The hash is given only for
# what a person would look up (programs, scripts, installers, archives): the hash of a short secret file can be guessed.
CONTENT='
use strict; use warnings; use Fcntl qw(O_RDONLY O_NOFOLLOW O_NONBLOCK S_ISREG); use Digest::SHA;
my ($mode, $path, $dev, $ino) = @ARGV; $| = 1;
sysopen(my $fh, $path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK) or do { print "err\tcouldn\x27t open it\n"; exit 0 };
my @s = stat $fh;
@s && S_ISREG($s[2]) or do { print "err\tnot a regular file\n"; exit 0 };
if ($mode eq "open") {
  my $buf = "\0" x 1024;  # MAXPATHLEN
  fcntl($fh, 50, $buf) or do { print "err\tcouldn\x27t tell which file it opened\n"; exit 0 };  # 50: F_GETPATH (sys/fcntl.h)
  print "$s[0]\t$s[1]\t", unpack("Z*", $buf), "\n"; exit 0 }
unless ($s[0] == $dev && $s[1] == $ino) { print "changed\n"; exit 0 }
if ($s[3] > 1) { print "linked\n"; exit 0 }
binmode $fh; my $head = ""; sysread($fh, $head, 2);
open(STDIN, "<&", $fh) or do { print "err\tcouldn\x27t read it\n"; exit 0 };
sub filecmd { sysseek($fh, 0, 0); open(my $p, "-|", "/usr/bin/file", "-b", @_, "-") or return ""; my $l = <$p> // ""; close $p; chomp $l; $l }
my $mime = filecmd("--mime-type");
my $desc = ""; if ($mime eq "application/x-mach-binary") { ($desc = filecmd()) =~ s/[,\[].*//; $desc =~ s/[:\s]*\z//; $desc = substr($desc, 0, 80) }
print "type\t$mime", (length $desc ? ", $desc" : ""), "\n";
my $kind = $mime =~ m{^application/(?:x-mach-binary|x-executable|x-sharedlib|zip|java-archive|x-xar|x-apple-diskimage|x-iso9660-image|gzip|x-bzip2|x-xz|x-tar|x-7z-compressed)\z}
  || ($s[2] & 0111) || $head eq "#!" || $path =~ /\.(?:dmg|pkg|mpkg|zip|jar|xip|app)\z/i;
unless ($kind) { print "nohash\tnot given for this kind of file (only programs, scripts, installers and archives)\n"; exit 0 }
sysseek($fh, 0, 0); print "sha\t", Digest::SHA->new(256)->addfile($fh)->hexdigest, "\n";
'
opened() {  # PATH — opens a regular file and sets OPENED to "DEV<TAB>INO<TAB>PATH", PATH being the file it really is;
  # status 1, with OPENED empty, when it doesn't open as a regular file
  OPENED="$(fortkeep_timeout "$QUICK" /usr/bin/perl -e "$CONTENT" open "$1")"
  case "$OPENED" in err*|'') OPENED=""; return 1 ;; esac
}
content() {  # OPENED NAME — Type and SHA-256 lines for the file opened() checked; NAME is the name it was asked by.
  # Status 3: the file has other names (hard links), so nothing more is read from it.
  local dev ino path k v out rc type=""
  IFS=$'\t' read -r dev ino path <<EOF
$1
EOF
  out="$(fortkeep_timeout "$LIMIT" /usr/bin/perl -e "$CONTENT" read "$path" "$dev" "$ino")"; rc=$?
  while IFS=$'\t' read -r k v; do
    case "$k" in
      type) type="$v" ;;
      changed) fact Type "not read: the file changed while it was being read"; return ;;
      linked) v="not given: the file has other names (hard links), and one may be private"
        fact Type "$v"; fact SHA-256 "$v"; return 3 ;;
      err) fact Type "$v"; return ;;
    esac
  done <<EOF
$out
EOF
  fact Type "${type:-not read (timed out after ${LIMIT}s)}"
  [ -n "$type" ] || return 0
  case "${2##*/}" in .env|.env.*|*.pem|*.key|id_*|*.p12|*.pfx|*.keychain|*.keychain-db)
    fact SHA-256 "not given: its name says it may hold a secret"; return ;;
  esac
  [ "$rc" -ne 142 ] || { fact SHA-256 "not computed (timed out after ${LIMIT}s)"; return; }
  v="$(printf '%s\n' "$out" | sed -n 's/^sha	//p')"
  if [ -n "$v" ]; then fact SHA-256 "$v"; else fact SHA-256 "$(printf '%s\n' "$out" | sed -n 's/^nohash	//p')"; fi
}

inspect_file() {
  local p r t info="" exe="" prog="" kb main="" whole=1
  { [ "${#1}" -le 1024 ] && p="$(fortkeep_private_folder "$1")"; } || bad "give an absolute path, or one starting with ~/, without . or .. in it"
  answers "$p"
  ! private_path "$p" || refuse_private
  [ -e "$p" ] || [ -L "$p" ] || fail "no such file or folder: $(fortkeep_tilde "$p")"
  if [ -L "$p" ]; then
    fact Path "$(fortkeep_tilde "$p")"
    fact Kind "symbolic link"
    r="$(fortkeep_realpath "$p")"
    if [ -n "$r" ] && [ -e "$r" ]; then fact "Leads to" "$(where "$r")"
    else
      t="$(readlink "$p")"; case "$t" in /*) ;; *) t="${p%/*}/$t" ;; esac
      fact "Leads to" "nothing: $(where "$t") doesn't exist"
    fi
    stamps "$p"
    fact Next "inspect where it leads as its own path; nothing was read through the link"
    return 0
  fi
  r="$(fortkeep_realpath "$p")"; [ -n "$r" ] || r="$p"
  # Nothing is said about a bundle whose own files lead into a private folder: its Info.plist is checked before it is
  # read, and its program before anything about it is read.
  if [ -d "$p" ] && [ -f "$p/Contents/Info.plist" ]; then
    info="$p/Contents/Info.plist"
    ! private_path "$info" || refuse_private
    if dataless "$info"; then whole=""
    else
      exe="$(plist CFBundleExecutable "$info")"; case "$exe" in */*) exe="" ;; esac
      [ -z "$exe" ] || prog="$p/Contents/MacOS/$exe"
      [ -z "$prog" ] || ! private_path "$prog" || refuse_private
      if [ -n "$prog" ] && [ -f "$prog" ]; then
        if dataless "$prog"; then whole=""
        elif opened "$prog"; then ! private_path "${OPENED##*	}" || refuse_private; main="$OPENED"; fi
      fi
    fi
  elif [ -f "$p" ] && ! dataless "$p"; then
    if opened "$p"; then ! private_path "${OPENED##*	}" || refuse_private; main="$OPENED"; fi
  fi
  fact Path "$(fortkeep_tilde "$p")"
  [ "$r" = "$p" ] || fact "Real path" "$(fortkeep_tilde "$r")"
  if dataless "$p"; then
    fact Kind "a placeholder: the file is kept in the cloud and isn't on this Mac, so its type, hash and signature were not read (reading it would download it)"
    stamps "$p"; origin "$p"; return 0
  fi
  if [ -n "$info" ]; then
    case "$p" in *.app) fact Kind app ;; *) fact Kind bundle ;; esac
    if [ -z "$whole" ]; then
      fact Contents "not fully on this Mac: part of it is kept in the cloud, so its details, size and signature were not read (reading them would download it)"
      stamps "$p"; origin "$p"; return 0
    fi
    fact "Bundle ID" "$(plist CFBundleIdentifier "$info")"
    fact Version "$(plist CFBundleShortVersionString "$info") ($(plist CFBundleVersion "$info"))"
    kb="$(fortkeep_timeout "$LIMIT" du -sk "$p" 2>/dev/null)" && fact Size "${kb%%[[:space:]]*} KB"
    stamps "$p"
    # The program has other names (hard links), one of which may be private: codesign would read it.
    if [ -n "$prog" ] && [ "$(stat -f %l "$prog" 2>/dev/null || echo 1)" -gt 1 ]; then
      fact Signature "not given: the program has other names (hard links), and one may be private"
    else signature "$p" deep; fi
    origin "$p"
    if [ -n "$prog" ] && [ -f "$prog" ]; then
      fact Program "Contents/MacOS/$exe"
      if [ -n "$main" ]; then content "$main" "$prog" | grep -v '^Type: '; else fact SHA-256 "couldn't open the program"; fi
    fi
    return 0
  fi
  if [ -d "$p" ]; then fact Kind folder; stamps "$p"; origin "$p"; return 0; fi
  if [ ! -f "$p" ]; then fact Kind "$(stat -f %HT "$p" 2>/dev/null)"; stamps "$p"; return 0; fi
  fact Kind file
  fact Size "$(stat -f %z "$p" 2>/dev/null) bytes"
  stamps "$p"
  if [ -n "$main" ]; then
    content "$main" "$p"
    if [ $? -eq 3 ]; then fact Signature "not given: the file has other names (hard links), and one may be private"
    else signature "${main##*	}"; fi
  else fact Type "couldn't open it"; fi
  origin "$p"
}

inspect_process() {
  local pid="$1" user exe ino argv0 args me n p2 name chain="" i=0 out cwd rel="" ok=""
  [[ $pid =~ ^[1-9][0-9]{0,6}$ ]] || bad "a process id is digits only, such as 812"
  user="$(ps1 user "$pid")"
  [ -n "$user" ] || fail "no running process with id $pid"
  argv0="$(ps1 comm "$pid")"; args="$(ps1 args "$pid")"; me="$(id -un)"
  exe=""; ino=""; cwd=""
  if [ "$user" = "$me" ]; then
    IFS=$'\t' read -r ino exe <<EOF
$(real_exe "$pid")
EOF
    cwd="$(fortkeep_timeout "$QUICK" lsof -w -a -p "$pid" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p' | head -1)"
  fi
  [ -z "$cwd" ] || ! private_path "$cwd" || rel=1
  fact Process "$pid"
  if [ -n "$exe" ]; then
    fact Program "$(where "$exe")"
    # Confirmed only when the file now at that path is the one the process runs (same inode).
    if ! private_path "$exe"; then
      if [ "$(stat -f %i "$exe" 2>/dev/null)" = "$ino" ]; then ok=1
      else fact "Program file" "the file at that path now is not the one running (replaced or deleted since it started), so no signature is given for it"; fi
    fi
  elif [ "$user" != "$me" ]; then
    fact Program "not confirmed: it runs as $user, and without admin macOS's own tools can't show which file another account's process runs. It calls itself $(json1 "$argv0" | mask json); the kernel names its file $(ps1 ucomm "$pid") (first 16 letters)"
  else
    fact Program "couldn't read (lsof gave no program file); it calls itself $(json1 "$argv0" | mask json)"
  fi
  # A path it gives itself that isn't the file it runs (links resolved): what a program posing as another shows.
  case "$argv0" in /*)
    [ -z "$exe" ] || [ "$(fortkeep_realpath "$argv0")" = "$(fortkeep_realpath "$exe")" ] || fact "Name it gives itself" "$(where "$argv0")" ;;
  esac
  # What it runs, read from its arguments (argv[0] taken off whole: a program's path can hold spaces). A shell's or
  # interpreter's inline code is hidden in the command line as one block.
  case "$args" in "$argv0"*) out="x${args#"$argv0"}" ;; *) out="$args" ;; esac
  out="$(printf '%s' "$out" | /usr/bin/perl -e "$RUNS" words "${exe:-$argv0}")"
  fact "Command line" "$(printf '%s' "$args" | HIDE_RELATIVE="$rel" INLINE_AT="$(printf '%s\n' "$out" | sed -n 's/^inlineat	//p')" mask words "$argv0")"
  HIDE_RELATIVE="$rel" runs "$out"
  fact User "$user"
  fact Started "$(ps1 lstart "$pid") (running for $(ps1 etime "$pid"))"
  case "$(ps1 tty "$pid")" in '??'|'') fact Terminal "none: it runs in the background" ;; *) fact Terminal "$(ps1 tty "$pid")" ;; esac
  n="$pid"
  while [ "$i" -lt 40 ]; do
    p2="$(ps1 ppid "$n")"
    case "$p2" in ''|*[!0-9]*) break ;; esac
    [ "$p2" -gt 0 ] || break
    name="$(ps1 comm "$p2")"; case "$name" in /*) ! private_path "$name" || name="a program in a private folder" ;; esac
    chain="$chain${chain:+ < }${name##*/} ($p2)"
    [ "$p2" -gt 1 ] || break
    n="$p2"; i=$((i + 1))
  done
  fact "Started by" "${chain:-nothing: it is launchd, which starts everything else}"
  if [ "$user" != "$me" ]; then
    fact Folder "not readable: it runs as $user, and only your own processes' folders and connections can be read without admin"
    fact Network "not readable (listeners shows what any program listens on)"
  else
    if [ -n "$cwd" ]; then fact Folder "$(where "$cwd")"; else fact Folder "couldn't read"; fi
    out="$(fortkeep_timeout "$QUICK" lsof -w -a -p "$pid" -i -nP -FPnT 2>/dev/null | awk '
      /^f/ { if (n != "") print p " " n (s == "" ? "" : " (" s ")"); p = ""; n = ""; s = "" }
      /^P/ { p = substr($0, 2) } /^n/ { n = substr($0, 2) } /^TST=/ { s = substr($0, 5) }
      END { if (n != "") print p " " n (s == "" ? "" : " (" s ")") }' | awk '!seen[$0]++')"
    if [ -z "$out" ]; then fact Network "no open connections or listening sockets"
    else
      fact Network "$(fortkeep_count "$out") socket(s)"
      printf '%s\n' "$out" | head -30 | while IFS= read -r i; do item "$i"; done
    fi
  fi
  [ -z "$ok" ] || signature "$exe"
}

launch_dirs() {  # the folders launch items live in, one per line
  printf '%s\n' "$HOME/Library/LaunchAgents" "$(fortkeep_path /Library/LaunchAgents)" "$(fortkeep_path /Library/LaunchDaemons)" \
    "$(fortkeep_path /System/Library/LaunchAgents)" "$(fortkeep_path /System/Library/LaunchDaemons)"
}
launch_folder() {  # FOLDER — true when FOLDER is one of the launch folders, by physical path
  local d v
  d="$(fortkeep_physical "$1")" || return 1
  while IFS= read -r v; do [ "$d" = "$(fortkeep_physical "$v" 2>/dev/null)" ] && return 0; done <<EOF
$(launch_dirs)
EOF
  return 1
}
SKIPPED=""
FOUND=""
find_plist() {  # LABEL — sets FOUND to the plist that holds this Label (or is named after it and holds none), from the
  # launch folders outside private ones; a plist that links into a private folder is skipped too
  local d f l
  while IFS= read -r d; do
    [ -d "$d" ] || continue
    if private_path "$d"; then SKIPPED=1; continue; fi
    f="$d/$1.plist"; [ -f "$f" ] || continue
    if private_path "$f"; then SKIPPED=1; continue; fi
    l="$(plist Label "$f")"
    [ -z "$l" ] || [ "$l" = "$1" ] && { FOUND="$f"; return 0; }
  done <<EOF
$(launch_dirs)
EOF
  # Not named after its label: read every Label, except Apple's own folders, where each file is named after its label.
  while IFS= read -r d; do
    case "$d" in */System/Library/*) continue ;; esac
    { [ -d "$d" ] && ! private_path "$d"; } || continue
    for f in "$d"/*.plist; do
      [ -f "$f" ] || continue
      if [ -L "$f" ] && private_path "$f"; then SKIPPED=1; continue; fi
      [ "$(plist Label "$f")" = "$1" ] && { FOUND="$f"; return 0; }
    done
  done <<EOF
$(launch_dirs)
EOF
  return 1
}

inspect_launch() {
  local a="$1" p="" label v domain out found="" prog args s
  case "$a" in
    /*|\~/*)
      { [ "${#a}" -le 1024 ] && p="$(fortkeep_private_folder "$a")"; } || bad "give an absolute path, or one starting with ~/, without . or .. in it"
      answers "$p"
      ! private_path "$p" || refuse_private
      case "$p" in *.plist) ;; *) bad "a launch item is a .plist file in a LaunchAgents or LaunchDaemons folder" ;; esac
      [ -f "$p" ] || fail "no such file: $(fortkeep_tilde "$p")"
      launch_folder "${p%/*}" || bad "only a plist in a LaunchAgents or LaunchDaemons folder is read" ;;
    *)
      [[ $a =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$ ]] || bad "a label is letters, digits, dots, dashes and underscores, such as com.example.agent"
      find_plist "$a"; p="$FOUND" ;;
  esac
  # Other plists hold app settings and logins: an item that is a link to a file outside the launch folders isn't read.
  if [ -n "$p" ] && [ -L "$p" ]; then
    s="$(fortkeep_realpath "$p")"
    if [ -z "$s" ] || ! launch_folder "${s%/*}"; then
      echo "inspect: this item is a link to $(one "$(where "${s:-$(readlink "$p")}")"), outside the launch folders: inspect that file" >&2
      exit 2
    fi
  fi
  case "$a" in /*|\~/*) label="$(plist Label "$p")" ;; *) label="$a" ;; esac
  fact Label "${label:-none}"
  if [ -n "$p" ]; then
    fact Plist "$(fortkeep_tilde "$p")"
    stamps "$p"
    # launchd runs Program when it is set, with ProgramArguments as the arguments; otherwise ProgramArguments' first.
    prog="$(plist Program "$p")"; args="$(plist ProgramArguments "$p" json)"
    [ -z "$prog" ] || fact Program "$(json1 "$prog" | mask json)"
    [ -z "$args" ] || fact Arguments "$(printf '%s' "$args" | mask json)"
    [ -n "$prog" ] || prog="$(plist ProgramArguments.0 "$p")"
    [ -n "$args" ] || args="$(json1 "$prog")"
    runs "$(printf '%s' "$args" | /usr/bin/perl -e "$RUNS" json "$prog")"
    v="$(plist BundleProgram "$p")"; [ -z "$v" ] || fact "Bundle program" "$(json1 "$v" | mask json)"
    v="$(plist AssociatedBundleIdentifiers "$p" json | jq -r 'if type == "array" then join(", ") else . end' 2>/dev/null)"
    [ -z "$v" ] || fact "Belongs to app" "$v"
    for v in RunAtLoad StartInterval StartOnMount Disabled UserName; do
      s="$(plist "$v" "$p")"; [ -z "$s" ] || fact "$v" "$s"
    done
    s="$(plist StartCalendarInterval "$p" json | jq -c . 2>/dev/null)"; [ -z "$s" ] || fact StartCalendarInterval "$s"
    # KeepAlive's conditions can name files (PathState) and other jobs: their names are counted, not shown.
    s="$(plist KeepAlive "$p" json | jq -r 'if type == "object" then to_entries | map(if (.value | type) == "boolean"
      then "\(.key)=\(.value)" else "\(.key): \(.value | length) condition(s)" end) | join(", ") else tostring end' 2>/dev/null)"
    [ -z "$s" ] || fact KeepAlive "$s"
    for v in WatchPaths QueueDirectories; do
      s="$(plist "$v" "$p" json)"; [ -z "$s" ] || fact "$v" "$(printf '%s' "$s" | jq -c '[""] + .' 2>/dev/null | mask json | sed 's/^ //')"
    done
    s="$(plist EnvironmentVariables "$p" json | jq -r 'keys | join(", ")' 2>/dev/null)"
    [ -z "$s" ] || fact "Environment variable names" "$s (values not shown)"
    for v in StandardOutPath StandardErrorPath; do
      s="$(plist "$v" "$p")"; case "$s" in /*) fact "$v" "$(where "$s")" ;; esac
    done
  fi
  if [ -n "$label" ]; then
    case "$p" in */LaunchDaemons/*) set -- system ;; '') set -- "gui/$(id -u)" system ;; *) set -- "gui/$(id -u)" ;; esac
    for domain in "$@"; do
      out="$(fortkeep_timeout "$QUICK" launchctl print "$domain/$label" 2>/dev/null)" || continue
      found=1
      fact Loaded "yes, in $domain"
      # Only these lines of launchctl's answer: the rest holds the job's environment, whose values can be secrets.
      printf '%s\n' "$out" | /usr/bin/perl -ne 'print "$1\t$2\n" if /^\t(state|pid|runs|last exit code|last terminating signal) = (.*)$/' \
        | while IFS=$'\t' read -r v s; do fact "$v" "$s"; done
      if [ -z "$p" ]; then
        prog="$(printf '%s\n' "$out" | /usr/bin/perl -ne 'print "$1\n" if /^\tprogram = (.*)$/' | head -1)"
        [ -z "$prog" ] || fact Program "$(json1 "$prog" | mask json)"
        s="$(printf '%s\n' "$out" | /usr/bin/perl -ne '$a = 1, next if /^\targuments = \{$/; $a = 0 if /^\t\}/; print "$1\n" if $a && /^\t\t(.*)$/' \
          | jq -Rnc '[inputs]')"
        [ "$s" = '[]' ] || { fact Arguments "$(printf '%s' "$s" | mask json)"; runs "$(printf '%s' "$s" | /usr/bin/perl -e "$RUNS" json "$prog")"; }
      fi
      fortkeep_timeout "$QUICK" launchctl print-disabled "$domain" 2>/dev/null | grep -Fq "\"$label\" => disabled" \
        && fact "Turned off" "yes, launchd won't start it"
      break
    done
    [ -n "$found" ] || fact Loaded "no: launchd has no job with this label in your session or the system"
  fi
  [ -n "$p" ] || [ -n "$found" ] || fail "no launch item with label $label: no plist in the LaunchAgents or LaunchDaemons folders, and launchd has no such job${SKIPPED:+. A private folder was excluded.}"
  case "$prog" in
    /*|\~/*)
      prog="$(tilde "$prog")"
      fact "Program file" "$(where "$prog")"
      if private_path "$prog"; then :
      elif [ -e "$prog" ]; then signature "$prog"
      else fact "Program file" "missing: it doesn't exist"; fi ;;
    '') ;;
    *) fact "Program file" "a name, not a path: launchd looks for it on its default PATH" ;;
  esac
  [ -z "$SKIPPED" ] || echo "A private folder was excluded."
  return 0
}

inspect_listeners() {
  local socks addr port name pid exe scope out="" n=0 net=0 seen="" me u
  me="$(id -un)"
  socks="$(fortkeep_listen_sockets all)" || fail "could not list the listening sockets: netstat -anv gave no table"
  while IFS=$'\t' read -r addr port name pid; do
    [ -n "$port" ] || continue
    case "$addr" in 127.*|::1|*%lo0) scope="this Mac only" ;; *) scope="reachable from the network"; net=$((net + 1)) ;; esac
    [ "$addr" != '*' ] || addr="every address"
    # One look-up per program: a server often listens on several addresses and ports. Only your own processes' program
    # files can be confirmed (real_exe).
    exe="path unknown"
    if [ -n "$pid" ]; then
      case "$seen" in
        *"|$pid="*) exe="${seen#*"|$pid="}"; exe="${exe%%|*}" ;;
        *) u="$(ps1 user "$pid")"
          if [ -n "$u" ] && [ "$u" != "$me" ]; then exe="path unknown (runs as $u)"
          else exe="$(real_exe "$pid" | cut -f2)"; case "$exe" in /*) exe="$(where "$exe")" ;; *) exe="path unknown" ;; esac; fi
          seen="$seen|$pid=$exe|" ;;
      esac
    fi
    out="$out$port"$'\t'"$(one "Port $port on $addr: $name (pid ${pid:-unknown}), $exe, $scope")"$'\n'
    n=$((n + 1))
  done <<EOF
$socks
EOF
  fact "Listening TCP sockets" "$n ($net reachable from the network)"
  printf '%s' "$out" | sort -t$'\t' -k1,1n | cut -f2- | awk '!s[$0]++' | while IFS= read -r v; do item "$v"; done
}

inspect_recent() {
  local days="$1" cut capped="" d f s b m what list="" a t name apps
  [[ $days =~ ^[1-9][0-9]{0,2}$ ]] || bad "DAYS is a number of days, 1 to 90"
  [ "$days" -le 90 ] || { days=90; capped=", the most it looks back"; }
  cut=$(( $(date +%s) - days * 86400 ))
  fact Window "the last $days days$capped; times are this Mac's local time"
  # Launch items and privileged helpers: what can start by itself. Apple's own folders change only with macOS.
  for d in "$HOME/Library/LaunchAgents" "$(fortkeep_path /Library/LaunchAgents)" "$(fortkeep_path /Library/LaunchDaemons)" \
    "$(fortkeep_path /Library/PrivilegedHelperTools)"; do
    [ -d "$d" ] || continue
    if private_path "$d"; then SKIPPED=1; continue; fi
    for f in "$d"/*; do
      { [ -f "$f" ] || [ -L "$f" ]; } || continue
      s="$(stat -f '%B %m' "$f" 2>/dev/null)" || continue
      b="${s% *}"; m="${s#* }"
      if [ "$b" -ge "$cut" ]; then what="added  "; t="$b"; elif [ "$m" -ge "$cut" ]; then what="changed"; t="$m"; else continue; fi
      list="$list$t"$'\t'"$(one "$(when "$t")  $what  $(fortkeep_tilde "$f")")"$'\n'
    done
  done
  section "Launch items and helper tools added or changed" "$list"
  # Apps: a copy or update changes the bundle's status time; Spotlight records when it was added to the folder.
  list=""
  for d in "$(fortkeep_path /Applications)" "$HOME/Applications"; do
    [ -d "$d" ] || continue
    if private_path "$d"; then SKIPPED=1; continue; fi
    # The apps here and one folder down (Utilities, a vendor's folder); a private folder is never listed.
    apps=()
    for f in "$d"/*; do
      case "$f" in *.app) apps+=("$f"); continue ;; esac
      [ -d "$f" ] && [ ! -L "$f" ] || continue
      if private_path "$f"; then SKIPPED=1; else apps+=("$f"/*.app); fi
    done
    for f in ${apps[@]+"${apps[@]}"}; do
      [ -d "$f" ] || continue
      m="$(stat -f %c "$f" 2>/dev/null)" && [ "$m" -ge "$cut" ] || continue
      if private_path "$f"; then SKIPPED=1; continue; fi
      a="$(fortkeep_timeout "$QUICK" mdls -raw -name kMDItemDateAdded "$f" 2>/dev/null)"
      if a="$(date -j -f '%Y-%m-%d %H:%M:%S %z' "$a" +%s 2>/dev/null)" && [ "$a" -ge "$cut" ]; then what="added  "; t="$a"
      else what="changed"; t="$m"; fi
      name="$(plist CFBundleIdentifier "$f/Contents/Info.plist")"; s="$(plist CFBundleShortVersionString "$f/Contents/Info.plist")"
      list="$list$t"$'\t'"$(one "$(when "$t")  $what  $(fortkeep_tilde "$f")${name:+  ($name${s:+ $s})}")"$'\n'
    done
  done
  section "Apps added or changed" "$list"
  f="$(fortkeep_path /Library/Receipts/InstallHistory.plist)"
  if [ -f "$f" ]; then
    list="$(plutil -convert xml1 -o - "$f" 2>/dev/null | /usr/bin/perl -MTime::Local -MPOSIX=strftime -e '
      my $cut = shift; my $x = do { local $/; <STDIN> } // "";
      my %e = (amp => "&", lt => "<", gt => ">", quot => "\"", apos => "\x27");
      for my $d ($x =~ m{<dict>(.*?)</dict>}gs) {
        my %h; while ($d =~ m{<key>([^<]*)</key>\s*<(string|date)>([^<]*)</\2>}g) { my ($k, $v) = ($1, $3); $v =~ s/&(\w+);/$e{$1} \/\/ "?"/ge; $v =~ s/[\x00-\x1f\x7f]/?/g; $h{$k} = $v }
        my @t = ($h{date} // "") =~ /^(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)Z$/ or next;
        my $s = timegm($t[5], $t[4], $t[3], $t[2], $t[1] - 1, $t[0]); next if $s < $cut;
        print "$s\t", strftime("%Y-%m-%d %H:%M", localtime $s), "  ", $h{displayName} // "unnamed",
          (length($h{displayVersion} // "") ? " $h{displayVersion}" : ""), "  (installed by ", $h{processName} // "unknown", ")\n";
      }' "$cut")" || list=""
    section "Installs from the installer history" "$list"
  else
    fact "Installs from the installer history" "not found"
  fi
  [ -z "$SKIPPED" ] || echo "A private folder was excluded."
}
section() {  # TITLE LIST — "EPOCH<TAB>LINE" lines, newest first, at most 40
  local n v
  n="$(fortkeep_count "$2")"
  fact "$1" "$n"
  printf '%s' "$2" | sed '/^$/d' | sort -t$'\t' -k1,1nr | head -40 | cut -f2- | while IFS= read -r v; do item "$v"; done
  [ "$n" -le 40 ] || item "... and $((n - 40)) more"
}

[ $# -ge 1 ] || usage
kind="$1"; shift
case "$kind" in
  process) [ $# -eq 1 ] || usage; inspect_process "$1" ;;
  file) [ $# -eq 1 ] || usage; inspect_file "$1" ;;
  launch) [ $# -eq 1 ] || usage; inspect_launch "$1" ;;
  listeners) [ $# -eq 0 ] || usage; inspect_listeners ;;
  recent) [ $# -le 1 ] || usage; inspect_recent "${1:-14}" ;;
  *) usage ;;
esac
