#!/bin/bash -p
# Read-only facts about one thing on this Mac, for the /investigate skill and `fortkeep inspect`: a running process, a
# file or app, a launch item, the programs listening for connections, or what was added lately. Facts, never contents:
# a file is opened only to hash it or read its type, nothing is changed, and nothing goes over the network (codesign
# reads and verifies signatures offline; spctl is never run, as its assessment can ask Apple's servers).
# Usage: checks/inspect.sh process PID | file PATH | launch LABEL|PATH | listeners | recent [DAYS]
#   PATH is absolute or starts with ~/; DAYS is 1 to 90, 14 when left out.
# Exit: 0 facts printed; 1 couldn't answer (no such process, file or item, or a tool failed); 2 usage or a bad
#   argument; 3 refused: the path is in a private folder.
# The arguments come from an agent that text on this Mac may have misled, so each is checked strictly and passed to
# commands as one quoted word. Everything read from the Mac is printed through clean(), so a name can't forge a line or
# a terminal escape. It runs only stock programs, never a Command Line Tools stub such as /usr/bin/git, so Apple's
# install dialog never opens, and the slow ones under a time limit.
# Started as `bash inspect.sh`: start again in privileged mode, which ignores BASH_ENV, ENV and exported functions.
case $- in *p*) ;; *) exec /usr/bin/env -u BASH_ENV -u ENV /bin/bash -p "$0" "$@" ;; esac
case "$0" in */*) . "${0%/*}/lib/common.sh" ;; *) . ./lib/common.sh ;; esac
fortkeep_clean_start "$0" "$@"
. "$FORTKEEP_LIB_DIR/agents.sh"     # fortkeep_private_physical
. "$FORTKEEP_LIB_DIR/baselines.sh"  # fortkeep_listen_sockets
. "$FORTKEEP_LIB_DIR/launchd.sh"    # fortkeep_agent_script, fortkeep_agent_command

LIMIT=20  # seconds for one slow command (codesign, shasum, du); quick ones get 10
usage() { echo "usage: checks/inspect.sh process PID | file PATH | launch LABEL|PATH | listeners | recent [DAYS]" >&2; exit 2; }
bad() { echo "inspect: $1" >&2; usage; }
clean() { LC_ALL=C /usr/bin/perl -pe 's/[\x00-\x1f\x7f]|\xc2[\x80-\x9f]/?/g'; }  # stdin: each control character becomes ?
fail() { echo "inspect: $(printf '%s' "$1" | clean)" >&2; exit 1; }
fact() { printf '%s: %s\n' "$1" "$(printf '%s' "$2" | clean)"; }  # LABEL VALUE — one line of the answer
item() { printf '  %s\n' "$(printf '%s' "$1" | clean)"; }       # TEXT — one line of a list
one() { printf '%s' "$1" | clean; }  # TEXT — on one line, for a list that is sorted before it is shown
refuse_private() { echo "Refused: that is in a private folder. A private folder was excluded."; exit 3; }

private_path() {  # PATH — true when PATH, as spelled or where its links lead, is in a private folder or the fix backups
  # (copies of start-up files, which can hold keys), in any letter case and by physical path
  local c d b bp p
  b="$(printf '%s' "$FORTKEEP_BACKUPS" | fortkeep_fold)"; bp="$(fortkeep_physical "$FORTKEEP_BACKUPS" | fortkeep_fold)"
  for c in "$1" "$(fortkeep_realpath "$1")"; do
    [ -n "$c" ] || continue
    fortkeep_is_private "$c" && return 0
    d="$c"; [ -d "$d" ] || d="${d%/*}"; [ -n "$d" ] || d=/
    [ -d "$d" ] && fortkeep_private_physical "$d" && return 0
    for p in "$c" "$(fortkeep_physical "$d")"; do
      case "$(printf '%s' "$p" | fortkeep_fold)/" in "$b"/*|"${bp:-/nonexistent}"/*) return 0 ;; esac
    done
  done
  return 1
}
where() {  # PATH — as shown: ~/ for the home folder, or only that it is private
  if private_path "$1"; then echo "in a private folder (not shown)"; else fortkeep_tilde "$1"; fi
}
ps1() { ps -ww -o "$1=" -p "$2" 2>/dev/null | sed 's/^[[:space:]]*//; s/[[:space:]]*$//'; }  # FIELD PID
# The file a process runs. ps's comm is argv[0], which the process sets itself (exec -a can name any file), so it is
# trusted only for your own processes via lsof, whose first txt entry is the executable, or when its name matches the
# one the kernel took from the file it ran (ucomm, at most 16 characters). Prints nothing when neither holds.
real_exe() {  # PID
  local e u
  e="$(fortkeep_timeout 10 lsof -w -a -p "$1" -d txt -Fn 2>/dev/null | sed -n 's/^n//p' | head -1)"
  case "$e" in /*) printf '%s\n' "$e"; return 0 ;; esac
  e="$(ps1 comm "$1")"; u="$(ps1 ucomm "$1")"
  case "$e" in /*) ;; *) return 0 ;; esac
  u="${u:0:16}"; [ -z "$u" ] || [ "$(printf '%.16s' "${e##*/}")" != "$u" ] || printf '%s\n' "$e"
}
plist() { plutil -extract "$1" "${3:-raw}" -o - "$2" 2>/dev/null; }  # KEY PLIST [raw|json]
when() { date -r "$1" '+%Y-%m-%d %H:%M'; }  # EPOCH — local time

# Command lines and launch arguments can carry secrets: a token given as an option, a password in a URL. GD-RT-03
# never prints them; the agent here needs to see what runs, so the rule is to show the program, option names, numbers,
# paths outside private folders, URLs cut to scheme, host and path, and short plain words, and to hide everything else
# as [hidden: N characters]: the value of an option, header or KEY=VALUE whose name suggests a secret (token, secret,
# pass, key, auth, cred, bearer, session, cookie, signature), anything that looks like a token (a known token prefix,
# or 20 or more letters and digits in a row), and anything with spaces, quotes or other punctuation, inline code
# included. ps joins a command's arguments with spaces, so its words are judged one by one.
MASK='
use strict; use warnings; use Unicode::Normalize; use JSON::PP; use Cwd ();
my ($mode, $exe) = @ARGV; my $in = do { local $/; <STDIN> } // "";
my $home = $ENV{HOME} // ""; utf8::decode($home);
my @priv = map { my $e = $_; utf8::decode($e); $e } grep { length } split /\n/, ($ENV{FK_PRIVATE} // "");
our $rel = $ENV{FK_HIDE_RELATIVE} ? 1 : 0;  # the process works in a private folder: a relative name may be inside it
my $secret = qr/token|secret|pass|pwd|key|auth|cred|bearer|session|cookie|signature/i;
my $prefix = qr/^(?:gh[pousr]_|github_pat_|glpat-|xox[abprs]-|sk-|sk_|rk_|pk_live|AKIA|ASIA|AIza|eyJ|npm_|hf_|ya29\.|shpat_|SG\.)/;
sub hidden { "[hidden: " . length($_[0]) . " characters]" }
sub tokenish { my $w = shift; return 1 if $w =~ $prefix;
  for my $r ($w =~ /([A-Za-z0-9+_=-]{20,})/g) { return 1 if $r =~ /[A-Za-z]/ && $r =~ /[0-9]/ } 0 }
sub private { my $p = shift; $p =~ s{^~/}{$home/}; my $b = $p; utf8::encode($b); my $r = Cwd::abs_path($b);
  my @c = ($p); if (defined $r) { utf8::decode($r); push @c, $r; (my $q = $r) =~ s{^/System/Volumes/Data(?=/)}{}; push @c, $q }
  for my $c (@c) { my $f = NFC(lc(uc(NFC($c)))); for my $e (@priv) { return 1 if $f eq $e || index($f, "$e/") == 0 } } 0 }
sub url { my ($s, $rest) = $_[0] =~ m{^([A-Za-z][A-Za-z0-9+.-]*)://(.*)\z}s; $rest =~ s/[?#].*//s;
  my ($host, $path) = $rest =~ m{^([^/]*)(.*)\z}s; $host =~ s/.*\@//s;
  lc($s) . "://" . $host . join "/", map { tokenish($_) || length($_) > 64 ? "[hidden]" : $_ } split m{/}, $path, -1 }
sub value { my ($w, $sec) = @_;
  return "" if $w eq "";
  return hidden($w) if $sec;
  return url($w) if $w =~ m{^[A-Za-z][A-Za-z0-9+.-]*://};
  return hidden($w) if $rel && $w !~ m{^(?:/|~/)} && $w !~ /^[0-9][0-9.:,*x-]{0,39}\z/;
  if ($w =~ m{^(?:/|~/|\./|\.\./)}) { return "[a private folder]" if private($w);
    $w =~ s{^\Q$home\E(?=/|\z)}{~} if length $home; return length($w) > 300 ? substr($w, 0, 300) . "..." : $w }
  if (my ($k, $v) = $w =~ /^([A-Za-z_][A-Za-z0-9_.-]*)=(.*)\z/s) { return "$k=" . value($v, $k =~ $secret) }
  # A colon only as host:port: user:password is hidden. (\@: a bare @ in a pattern would interpolate an array.)
  return $w if $w =~ m{^[A-Za-z0-9*\@][A-Za-z0-9._\@:,+*/-]{0,39}\z} && !tokenish($w) && ($w !~ /:/ || $w =~ /^[A-Za-z0-9.*-]+:[0-9]{1,5}\z/);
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
for my $i (0 .. $#w) {
  my $w = $w[$i];
  if ($i >= 60) { push @out, "... and " . (@w - 60) . " more"; last }
  # The scheme after an Authorization header (Basic, Bearer) is shown, and the credential after it hidden.
  if ($hide) { if ($w =~ /^(?:basic|bearer|token|digest)\z/i) { push @out, $w; next } push @out, hidden($w); $hide = 0; next }
  if ($i == 0) { local $rel = 0; push @out, value($w, 0); next }
  if (my ($d, $n, $v) = $w =~ /^(--?)([A-Za-z0-9][A-Za-z0-9_.-]*)=(.*)\z/s) { push @out, "$d$n=" . value($v, $n =~ $secret); next }
  if ($w =~ /^--([A-Za-z0-9][A-Za-z0-9_.-]*)\z/) { push @out, $w; $hide = 1 if $1 =~ $secret; next }
  if ($w =~ /^-[A-Za-z0-9]{1,3}\z/) { push @out, $w; next }
  if ($w =~ /^-[A-Za-z0-9]/) { push @out, substr($w, 0, 2) . hidden(substr($w, 2)); next }
  if ($w =~ /^[A-Za-z-]*(?:authorization|token|cookie|api-key|bearer|basic)[:=]?\z/i) { push @out, $w; $hide = 1; next }
  push @out, value($w, 0);
}
my $s = join " ", @out; $s =~ s/[\x00-\x1f\x7f\x{80}-\x{9f}]/?/g;
binmode STDOUT, ":encoding(UTF-8)"; print "$s\n";
'
mask() {  # json | words [EXE] | wherefrom — stdin: the arguments (or mdls output); prints them masked by the rule above.
  # HIDE_RELATIVE set: the process works in a private folder, so a relative name is hidden too.
  FK_PRIVATE="$({ fortkeep_private_list; printf '%s\n' "$FORTKEEP_BACKUPS"; } | while IFS= read -r e; do
      [ -n "$e" ] || continue; printf '%s\n' "$e"; fortkeep_physical "$e"; fortkeep_realpath "$e"; done | fortkeep_fold)" \
    FK_HIDE_RELATIVE="${HIDE_RELATIVE:-}" /usr/bin/perl -e "$MASK" "$@"
}

signature() {  # PATH [deep] — its code signature, read and verified offline by codesign
  local out rc
  out="$(fortkeep_timeout $LIMIT codesign -dv --verbose=2 "$1" 2>&1)"; rc=$?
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
  fortkeep_timeout $LIMIT codesign --verify --strict ${2:+--deep} "$1" >/dev/null 2>&1; rc=$?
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
  if q="$(fortkeep_timeout 10 xattr -p com.apple.quarantine "$1" 2>/dev/null)" && [ -n "$q" ]; then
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
$(fortkeep_timeout 10 mdls -raw -name kMDItemWhereFroms "$1" 2>/dev/null | mask wherefrom)
EOF
  [ "$n" -gt 0 ] || [ "$other" -gt 0 ] || fact "Downloaded from" "not recorded"
  [ "$other" -eq 0 ] || fact "Other origins" "$other, such as a mail message (not shown)"
}

sha() {  # PATH — its SHA-256, unless its name says it may hold a secret (a hash of a short secret can be guessed)
  local h
  case "${1##*/}" in .env|.env.*|*.pem|*.key|id_*) fact SHA-256 "not shown: its name says it may hold a secret"; return ;; esac
  h="$(fortkeep_timeout $LIMIT shasum -a 256 "$1" 2>/dev/null)"
  case "$?:$h" in
    0:[0-9a-f]*) fact SHA-256 "${h%% *}" ;;
    142:*) fact SHA-256 "not computed (timed out after ${LIMIT}s)" ;;
    *) fact SHA-256 "couldn't read the file" ;;
  esac
}

inspect_file() {
  local p r t mime desc info exe kb
  { [ "${#1}" -le 1024 ] && p="$(fortkeep_private_folder "$1")"; } || bad "give an absolute path, or one starting with ~/, without . or .. in it"
  ! private_path "$p" || refuse_private
  [ -e "$p" ] || [ -L "$p" ] || fail "no such file or folder: $(fortkeep_tilde "$p")"
  fact Path "$(fortkeep_tilde "$p")"
  if [ -L "$p" ]; then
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
  r="$(fortkeep_realpath "$p")"; [ -z "$r" ] || [ "$r" = "$p" ] || fact "Real path" "$(fortkeep_tilde "$r")"
  if [ -d "$p" ] && [ -f "$p/Contents/Info.plist" ]; then
    info="$p/Contents/Info.plist"
    case "$p" in *.app) fact Kind app ;; *) fact Kind bundle ;; esac
    fact "Bundle ID" "$(plist CFBundleIdentifier "$info")"
    fact Version "$(plist CFBundleShortVersionString "$info") ($(plist CFBundleVersion "$info"))"
    kb="$(fortkeep_timeout $LIMIT du -sk "$p" 2>/dev/null)" && fact Size "${kb%%[[:space:]]*} KB"
    stamps "$p"
    signature "$p" deep
    origin "$p"
    exe="$(plist CFBundleExecutable "$info")"
    case "$exe" in ''|*/*) ;; *)
      if [ -f "$p/Contents/MacOS/$exe" ]; then fact Program "Contents/MacOS/$exe"; sha "$p/Contents/MacOS/$exe"; fi ;;
    esac
    return 0
  fi
  if [ -d "$p" ]; then fact Kind folder; stamps "$p"; origin "$p"; return 0; fi
  if [ ! -f "$p" ]; then fact Kind "$(stat -f %HT "$p" 2>/dev/null)"; stamps "$p"; return 0; fi
  fact Kind file
  mime="$(fortkeep_timeout 10 file -b --mime-type "$p" 2>/dev/null | head -1)"
  if [ "$mime" = application/x-mach-binary ]; then
    desc="$(fortkeep_timeout 10 file -b "$p" 2>/dev/null | head -1 | sed 's/[,[].*//; s/[:[:space:]]*$//')"
    mime="$mime, ${desc:0:80}"
  fi
  fact Type "${mime:-unknown}"
  fact Size "$(stat -f %z "$p" 2>/dev/null) bytes"
  stamps "$p"
  sha "$p"
  signature "$p"
  origin "$p"
}

inspect_process() {
  local pid="$1" user exe argv0 args me n p2 name chain="" i=0 out cwd rel=""
  [[ $pid =~ ^[1-9][0-9]{0,6}$ ]] || bad "a process id is digits only, such as 812"
  user="$(ps1 user "$pid")"
  [ -n "$user" ] || fail "no running process with id $pid"
  argv0="$(ps1 comm "$pid")"; args="$(ps1 args "$pid")"; me="$(id -un)"; exe="$(real_exe "$pid")"
  cwd=""; [ "$user" != "$me" ] || cwd="$(fortkeep_timeout 10 lsof -w -a -p "$pid" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p' | head -1)"
  [ -z "$cwd" ] || ! private_path "$cwd" || rel=1
  fact Process "$pid"
  if [ -n "$exe" ]; then fact Program "$(where "$exe")"
  else fact Program "unknown: it calls itself $(printf '[%s]' "$(jq -cn --arg v "$argv0" '$v')" | mask json), but the kernel names the file it runs $(ps1 ucomm "$pid")"; fi
  # A path it gives itself that isn't the file it runs (links resolved): what a program posing as another shows.
  case "$argv0" in /*)
    [ -z "$exe" ] || [ "$(fortkeep_realpath "$argv0")" = "$(fortkeep_realpath "$exe")" ] || fact "Name it gives itself" "$(where "$argv0")" ;;
  esac
  fact "Command line" "$(printf '%s' "$args" | HIDE_RELATIVE="$rel" mask words "$argv0")"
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
    out="$(fortkeep_timeout 10 lsof -w -a -p "$pid" -i -nP -FPnT 2>/dev/null | awk '
      /^f/ { if (n != "") print p " " n (s == "" ? "" : " (" s ")"); p = ""; n = ""; s = "" }
      /^P/ { p = substr($0, 2) } /^n/ { n = substr($0, 2) } /^TST=/ { s = substr($0, 5) }
      END { if (n != "") print p " " n (s == "" ? "" : " (" s ")") }' | awk '!seen[$0]++')"
    if [ -z "$out" ]; then fact Network "no open connections or listening sockets"
    else
      fact Network "$(fortkeep_count "$out") socket(s)"
      printf '%s\n' "$out" | head -30 | while IFS= read -r i; do item "$i"; done
    fi
  fi
  case "$exe" in /*)
    if private_path "$exe"; then :
    elif [ -e "$exe" ]; then signature "$exe"
    else fact "Program file" "missing: deleted or replaced since the process started"; fi ;;
  esac
}

launch_dirs() {  # the folders launch items live in, one per line
  printf '%s\n' "$HOME/Library/LaunchAgents" "$(fortkeep_path /Library/LaunchAgents)" "$(fortkeep_path /Library/LaunchDaemons)" \
    "$(fortkeep_path /System/Library/LaunchAgents)" "$(fortkeep_path /System/Library/LaunchDaemons)"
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
  local a="$1" p="" label d ok="" v domain out found="" prog s
  # shellcheck disable=SC2088 # a literal ~/: fortkeep_private_folder expands it
  case "$a" in
    /*|'~/'*)
      { [ "${#a}" -le 1024 ] && p="$(fortkeep_private_folder "$a")"; } || bad "give an absolute path, or one starting with ~/, without . or .. in it"
      ! private_path "$p" || refuse_private
      case "$p" in *.plist) ;; *) bad "a launch item is a .plist file in a LaunchAgents or LaunchDaemons folder" ;; esac
      [ -f "$p" ] || fail "no such file: $(fortkeep_tilde "$p")"
      d="$(fortkeep_physical "${p%/*}")" || fail "could not open the folder of $(fortkeep_tilde "$p")"
      while IFS= read -r v; do [ "$d" = "$(fortkeep_physical "$v" 2>/dev/null)" ] && ok=1; done <<EOF
$(launch_dirs)
EOF
      # Other plists hold app settings and logins: only launch items are read.
      [ -n "$ok" ] || bad "only a plist in a LaunchAgents or LaunchDaemons folder is read"
      label="$(plist Label "$p")" ;;
    *)
      [[ $a =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$ ]] || bad "a label is letters, digits, dots, dashes and underscores, such as com.example.agent"
      label="$a"; find_plist "$label"; p="$FOUND" ;;
  esac
  fact Label "${label:-none}"
  if [ -n "$p" ]; then
    fact Plist "$(fortkeep_tilde "$p")"
    stamps "$p"
    v="$(plist Program "$p")"; [ -z "$v" ] || fact Program "$(printf '[%s]' "$(jq -cn --arg v "$v" '$v')" | mask json)"
    v="$(plist ProgramArguments "$p" json)"; [ -z "$v" ] || fact Arguments "$(printf '%s' "$v" | mask json)"
    v="$(plist BundleProgram "$p")"; [ -z "$v" ] || fact "Bundle program" "$v"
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
      out="$(fortkeep_timeout 10 launchctl print "$domain/$label" 2>/dev/null)" || continue
      found=1
      fact Loaded "yes, in $domain"
      # Only these lines of launchctl's answer: the rest holds the job's environment, whose values can be secrets.
      printf '%s\n' "$out" | /usr/bin/perl -ne 'print "$1\t$2\n" if /^\t(state|pid|runs|last exit code|last terminating signal) = (.*)$/' \
        | while IFS=$'\t' read -r v s; do fact "$v" "$s"; done
      if [ -z "$p" ]; then
        s="$(printf '%s\n' "$out" | /usr/bin/perl -ne 'print "$1\n" if /^\tprogram = (.*)$/' | head -1)"
        [ -z "$s" ] || fact Program "$(printf '[%s]' "$(jq -cn --arg v "$s" '$v')" | mask json)"
        s="$(printf '%s\n' "$out" | /usr/bin/perl -ne '$a = 1, next if /^\targuments = \{$/; $a = 0 if /^\t\}/; print "$1\n" if $a && /^\t\t(.*)$/' \
          | jq -Rnc '[inputs]')"
        [ "$s" = '[]' ] || fact Arguments "$(printf '%s' "$s" | mask json)"
      fi
      launchctl print-disabled "${domain}" 2>/dev/null | grep -Fq "\"$label\" => disabled" && fact "Turned off" "yes, launchd won't start it"
      break
    done
    [ -n "$found" ] || fact Loaded "no: launchd has no job with this label in your session or the system"
  fi
  [ -n "$p" ] || [ -n "$found" ] || fail "no launch item with label $label: no plist in the LaunchAgents or LaunchDaemons folders, and launchd has no such job${SKIPPED:+. A private folder was excluded.}"
  if [ -n "$p" ]; then
    s="$(fortkeep_agent_command "$p")"
    [ -z "$s" ] || fact "Inline shell code" "yes, ${#s} characters (not shown)"
    prog="$(fortkeep_agent_script "$p")"
    case "$prog" in /*)
      fact "Program file" "$(where "$prog")"
      if private_path "$prog"; then :
      elif [ -e "$prog" ]; then signature "$prog"
      else fact "Program file" "missing: it doesn't exist"; fi ;;
    esac
  fi
  [ -z "$SKIPPED" ] || echo "A private folder was excluded."
  return 0
}

inspect_listeners() {
  local socks addr port name pid exe scope out="" n=0 net=0 seen=""
  socks="$(fortkeep_listen_sockets all)" || fail "could not list the listening sockets: netstat -anv gave no table"
  while IFS=$'\t' read -r addr port name pid; do
    [ -n "$port" ] || continue
    case "$addr" in 127.*|::1|*%lo0) scope="this Mac only" ;; *) scope="reachable from the network"; net=$((net + 1)) ;; esac
    [ "$addr" != '*' ] || addr="every address"
    # One look-up per program: a server often listens on several addresses and ports.
    exe=""
    if [ -n "$pid" ]; then
      case "$seen" in *"|$pid="*) exe="${seen#*"|$pid="}"; exe="${exe%%|*}" ;; *) exe="$(real_exe "$pid")"; seen="$seen|$pid=$exe|" ;; esac
    fi
    case "$exe" in /*) exe="$(where "$exe")" ;; *) exe="path unknown" ;; esac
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
      a="$(fortkeep_timeout 10 mdls -raw -name kMDItemDateAdded "$f" 2>/dev/null)"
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
