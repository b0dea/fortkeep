#!/bin/bash
. "$(dirname "$0")/../lib/common.sh"
. "$(dirname "$0")/../lib/agents.sh"
. "$(dirname "$0")/../lib/baselines.sh"
ID=GD-RC-01
# The sweep reads every tracked file of every repo, and its untracked config, hook and agent files, so it runs in the weekly job only (and once, when there is no
# result yet); other runs report the stored result with its age.
# Kept beside the accepted baselines, where every agent guard refuses writes: a stored PASS mustn't be forgeable.
STORE="$HOME/.config/fortkeep/repo-sweep.json"
# Never read or write it through a symlink: a link could point the check at a PASS kept anywhere.
safe() { fortkeep_plain_store "${STORE%/*}" repo-sweep.json repo-sweep.json.tmp; }
# The repo copy of the scanner, not the installed one: an edited ~/.local/bin copy can't hide a finding here.
SCAN="$FORTKEEP_REPO/fixes/files/git-scan-new-files"
# A stored result counts only for the scanner that made it: after an update that changes what it flags, sweep again.
scanner="$(/usr/bin/shasum -a 256 < "$SCAN" 2>/dev/null | cut -d' ' -f1)"
r=""; only=""; weekly=""
if [ -z "${FORTKEEP_WEEKLY_RUN:-}" ] && { [ -e "$STORE" ] || [ -L "$STORE" ]; }; then
  safe || { fortkeep_result "$ID" ERROR "The stored result of the weekly repo sweep isn't a plain file in a plain folder" "$(fortkeep_tilde "$STORE") or its folder is a symlink or not a file: look at it, then delete it so the next review sweeps again"; exit 0; }
  r="$(jq -ce 'select((.status | IN("PASS", "FAIL", "NA", "ERROR")) and (.evidence | type == "string")
    and (.note | type == "string") and (.time | type == "number" and . == floor)
    and ((.findings // []) | type == "array" and all(.[]; type == "object" and (.id | type) == "string" and (.name | type) == "string")))' "$STORE" 2>/dev/null)" \
    || { fortkeep_result "$ID" ERROR "Could not read the stored result of the weekly repo sweep" "$(fortkeep_tilde "$STORE") is not a sweep result; the weekly security check (BL-AU-02) writes it again"; exit 0; }
  [ -n "$scanner" ] && [ "$(jq -r '.scanner // ""' <<<"$r")" = "$scanner" ] || r=""
  # A sweep that couldn't finish has no answer to reuse: sweep again, as a run with nothing stored does.
  [ -z "$r" ] || [ "$(jq -r '.status' <<<"$r")" != ERROR ] || r=""
fi
if [ -n "$r" ]; then
  age=$(( $(date +%s) - $(jq -r '.time' <<<"$r") ))
  # A day of clock skew is allowed; a result dated later than that would never go stale.
  [ "$age" -ge -86400 ] || { fortkeep_result "$ID" ERROR "The stored result of the weekly repo sweep is dated in the future" "$(fortkeep_tilde "$STORE") is not a result this Mac's clock could have made; the weekly security check (BL-AU-02) writes it again"; exit 0; }
  days=$(( age > 0 ? age / 86400 : 0 ))
  # It lists no finding, so no accept covers it: an accept can't stand in for a sweep that stopped running.
  [ "$days" -le 8 ] || { fortkeep_result "$ID" FAIL "The weekly sweep hasn't run: the last one is $days days old" "Check that the weekly security check runs (BL-AU-02)" "[]"; exit 0; }
  # The weekly job runs in the background, where macOS keeps it out of Desktop and Downloads. A sweep that found
  # nothing in the rest is completed here: this run sweeps only the code folders that one left out.
  only="$(jq -r 'select(.status != "FAIL") | .left // ""' <<<"$r")"; weekly="$r"
  if [ -z "$only" ]; then
    fortkeep_result "$ID" "$(jq -r '.status' <<<"$r")" "$(jq -r '.evidence' <<<"$r") (weekly sweep, $days day(s) ago)" "$(jq -r '.note + (.left_note // "")' <<<"$r")" \
      "$(jq -c '.findings // empty' <<<"$r")"
    exit 0
  fi
fi
finish() {  # STATUS EVIDENCE [NOTE [FINDINGS]] — report the sweep's result and keep it for the runs until the next weekly one
  local out note="${3:-}" fp="${4:-}"
  # Completing a weekly sweep: nothing in the folders it left out means its result stands, now for those folders too
  # (stored so, with its own date: later runs this week don't sweep them again). When the weekly run found no repo at
  # all, this run's answer is the one there is. A failure to sweep them is reported and the weekly result stays stored.
  # A finding goes on, as any other.
  if [ -n "$only" ]; then
    case "$1" in
      PASS|NA)
        local ws ev wn
        ws="$(jq -r '.status' <<<"$weekly")"; ev="$(jq -r '.evidence' <<<"$weekly")"; wn="$(jq -r '.note' <<<"$weekly")"
        # What this run found in those folders (lower-confidence findings, repos only partly read) is kept too.
        if [ "$ws" = NA ] && [ "$1" = PASS ]; then ws=PASS; ev="$2"; wn="$note"
        elif [ "$1" = PASS ] && [ -n "$note" ]; then wn="${wn:+$wn }$note"; fi
        case "$wn" in *"a private folder was excluded"*) ;; *) wn="$wn$skipped"; wn="${wn# }" ;; esac
        { safe && jq -c --arg s "$ws" --arg e "$ev" --arg n "$wn" '{status: $s, evidence: $e, note: $n, time, scanner}' <<<"$weekly" > "$STORE.tmp" \
          && mv -f "$STORE.tmp" "$STORE"; } 2>/dev/null || rm -f "$STORE.tmp" 2>/dev/null   # not stored: the next run sweeps them again
        fortkeep_result "$ID" "$ws" "$ev (weekly sweep, $days day(s) ago;$only swept now)" "$wn"; exit 0 ;;
      ERROR) fortkeep_result "$ID" ERROR "$2" "$note"; exit 0 ;;
    esac
  fi
  out="$(fortkeep_result "$ID" "$1" "$2" "$note" "$fp")" || exit 1
  if ! { safe && (umask 077; mkdir -p "${STORE%/*}") && jq -c --argjson t "$(date +%s)" --arg s "$scanner" --arg l "$roots" --arg ln "$left" '{status, evidence, note, time: $t, scanner: $s} + (if has("findings") then {findings} else {} end) + (if $ln != "" then {left: $l, left_note: $ln} else {} end)' <<<"$out" > "$STORE.tmp" \
    && mv -f "$STORE.tmp" "$STORE"; } 2>/dev/null; then
    rm -f "$STORE.tmp" 2>/dev/null
    out="$(fortkeep_result "$ID" "$1" "$2" "${note:+$note }Could not store this result in $(fortkeep_tilde "$STORE"), so the next review sweeps again." "$fp")"
  fi
  [ -z "$left" ] || out="$(jq -c --arg l "$left" '.note = ((.note + $l) | ltrimstr(" "))' <<<"$out")"
  printf '%s\n' "$out"
  exit 0
}
depth=5; [ -z "${FORTKEEP_WEEKLY_RUN:-}${FORTKEEP_LONG_RUN:-}" ] || depth=12
skipped=""; looked=""; repos=(); blocked=""; roots=""; left=""
# Desktop and Downloads too: cloned or unzipped repos often land there.
for d in dev Developer code src Projects work git repos workspace Development source Documents/GitHub Desktop Downloads; do
  d="$HOME/$d"
  [ -d "$d" ] || continue
  case "$only" in '') ;; *" $(fortkeep_tilde "$d") "*|*" $(fortkeep_tilde "$d")") ;; *) continue ;; esac
  if fortkeep_is_private "$d"; then skipped=" (a private folder was excluded)"; continue; fi
  # Desktop, Downloads and Documents need macOS privacy permission: a folder it hides would look empty.
  if ! ls "$d" >/dev/null 2>&1; then
    if fortkeep_kept_out_of "$d"; then roots="$roots $(fortkeep_tilde "$d")"; else blocked="$blocked $(fortkeep_tilde "$d")"; fi
    continue
  fi
  looked="$looked $(fortkeep_tilde "$d")"
  while IFS= read -r p; do case "$p" in "$d"/*) [ ! -e "$p" ] || skipped=" (a private folder was excluded)" ;; esac; done <<EOF
$(fortkeep_private_list)
EOF
  # A repo is a folder with .git in it (a folder, or a file for worktrees and submodules). The runs with three times
  # the time (the weekly job, a check typed at a keyboard) look up to 11 levels down, so repos nested in another
  # (submodules, vendored clones, a harness's checkouts) are targets of their own; a normal run, which an agent
  # waits for, looks 4 down.
  # Hidden folders (caches, .claude, .worktrees) and node_modules hold copies, not repos of yours.
  # NUL-separated, as a folder name can hold a newline; a repo folder that can't be opened is reported, not skipped.
  while IFS= read -r -d '' g; do
    if r="$(cd "${g%/.git}" 2>/dev/null && pwd -P && echo .)"; then r="${r%.}"; repos+=("${r%$'\n'}")
    else blocked="$blocked $(fortkeep_tilde "${g%/.git}")"; fi
  done < <(fortkeep_walk "$d" -maxdepth "$depth" \( -name node_modules -o \( -name '.*' ! -name .git \) \) -prune -o -name .git -prune -print0)
done
# The weekly job runs in the background, where macOS keeps it out of Desktop and Downloads whatever a terminal may
# read. It sweeps the rest and names what it left out: held to every folder, no weekly sweep would ever finish.
# Its result is stored with them, so the next review from a terminal sweeps those folders itself.
if [ -z "${FORTKEEP_WEEKLY_RUN:-}" ]; then blocked="$roots$blocked"
elif [ -n "$roots" ]; then left=" Not looked in, as macOS keeps the weekly job out:$roots (fortkeep scan FOLDER, typed in the Terminal app, sweeps one)."; fi
blk=""; [ -z "$blocked" ] || blk=" macOS privacy settings blocked reading:$blocked."
none() {  # the result when there is no repo to sweep
  [ -z "$blocked" ] || finish ERROR "Could not read every code folder" "${blk# }$skipped"
  # In the weekly job every code folder there is may be one macOS keeps it out of: then it looked in none.
  local where="Looked in:${looked:- none of ~/dev, ~/Developer, ~/code, ~/src, ~/Projects, ~/work, ~/git, ~/repos, ~/workspace, ~/Development, ~/source, ~/Documents/GitHub, ~/Desktop or ~/Downloads exist}"
  [ -n "$looked" ] || [ -z "$left" ] || where="Looked in: none it could read."
  finish NA "No git repos found in your code folders" "$where$skipped"
}
# Beyond repos: the editors' extension folders, where a trojanized extension carries the same loader markers.
trees=()
for e in "$HOME"/.vscode*/extensions "$HOME"/.cursor*/extensions "$HOME"/.windsurf*/extensions; do
  [ -d "$e" ] || continue
  if fortkeep_is_private "$e" || fortkeep_private_physical "$(fortkeep_realpath "$e")"; then skipped=" (a private folder was excluded)"; else trees+=(--tree "$e"); fi
done
nx=$(( ${#trees[@]} / 2 ))
# And npm's own lib/cli.js, which the loader appends itself to: each install a version manager keeps, and each npm
# on the person's PATH, found as `npm root -g` would find it, without running npm. Safe Chain's shims aren't npm.
clis=""
for c in "$(fortkeep_path /opt/homebrew/lib/node_modules/npm/lib/cli.js)" "$(fortkeep_path /usr/local/lib/node_modules/npm/lib/cli.js)" \
  "$HOME"/.nvm/versions/node/*/lib/node_modules/npm/lib/cli.js "$HOME"/.volta/tools/image/node/*/lib/node_modules/npm/lib/cli.js \
  "$HOME"/.volta/tools/image/npm/*/lib/cli.js "$HOME"/.asdf/installs/nodejs/*/lib/node_modules/npm/lib/cli.js \
  "$HOME"/.local/share/mise/installs/node/*/lib/node_modules/npm/lib/cli.js "$(fortkeep_path /usr/local/n/versions/node)"/*/lib/node_modules/npm/lib/cli.js \
  "$HOME"/.local/share/fnm/node-versions/*/installation/lib/node_modules/npm/lib/cli.js "$HOME"/.fnm/node-versions/*/installation/lib/node_modules/npm/lib/cli.js \
  "$HOME/Library/Application Support/fnm/node-versions/"*/installation/lib/node_modules/npm/lib/cli.js; do
  [ -f "$c" ] && clis="$clis$(fortkeep_realpath "$c")"$'\n'
done
IFS=: read -r -a pdirs <<<"$FORTKEEP_USER_PATH"
for p in ${pdirs[@]+"${pdirs[@]}"}; do
  case "$p" in ''|"$HOME"/.safe-chain*) continue ;; esac
  [ -e "$p/npm" ] || continue
  r="$(fortkeep_realpath "$p/npm")"; c="${r%/*/*}/lib/cli.js"
  [ -n "$r" ] && [ -f "$c" ] && clis="$clis$(fortkeep_realpath "$c")"$'\n'
done
npms=()
while IFS= read -r c; do
  [ -n "$c" ] || continue
  if fortkeep_private_physical "$c"; then skipped=" (a private folder was excluded)"; else npms+=(--npm-cli "$c"); fi
done <<EOF
$(printf '%s' "$clis" | awk '!s[$0]++')
EOF
nn=$(( ${#npms[@]} / 2 ))
[ -z "$only" ] || { trees=(); npms=(); nx=0; nn=0; }  # the weekly sweep covered these
[ ${#repos[@]} -gt 0 ] || [ $((nx + nn)) -gt 0 ] || none
# Repos are physical paths: one that is private under another spelling is never opened. Inside the rest, the
# scanner leaves out every file under a private folder, by either spelling of it.
args=(); priv=()
while IFS= read -r -d '' r; do
  [ -n "$r" ] || continue
  if fortkeep_private_physical "$r"; then skipped=" (a private folder was excluded)"; else args+=("$r"); fi
done < <(printf '%s\0' ${repos[@]+"${repos[@]}"} | sort -zu)
while IFS= read -r p; do
  [ -n "$p" ] || continue
  priv+=(--private "$p"); r="$(fortkeep_physical "$p")" && [ "$r" != "$p" ] && priv+=(--private "$r")
done <<EOF
$(fortkeep_private_list)
EOF
[ ${#args[@]} -gt 0 ] || [ $((nx + nn)) -gt 0 ] || none
# Without Command Line Tools, /usr/bin/python3 opens an install dialog. Not stored: the next run checks again.
if ! xcode-select -p >/dev/null 2>&1 || [ ! -x /usr/bin/python3 ]; then
  fortkeep_result "$ID" ERROR "The repo sweep needs Apple's Command Line Tools, which aren't installed" "Run xcode-select --install in the Terminal app, then run the check again$skipped"
  exit 0
fi
# Time for the repos there are: with a fixed limit, a Mac with many repos could never finish its sweep.
t="${FORTKEEP_SWEEP_TIMEOUT:-$(fortkeep_sweep_seconds $(( ${#args[@]} + nx + nn )) "${FORTKEEP_WEEKLY_RUN:-}${FORTKEEP_LONG_RUN:-}")}"
# A repo too large to read in full has only its config, hook and agent files read. The runs with three times the
# time (the weekly job, a check typed at a keyboard) read larger ones in full.
big=5000; [ -z "${FORTKEEP_WEEKLY_RUN:-}${FORTKEEP_LONG_RUN:-}" ] || big=20000
budget=$(( t > 20 ? t - 15 : t / 2 ))  # the scanner stops itself first, so a slow sweep still reports what it found
# npm first (quick), the extension folders last (slow): a sweep cut short still covers the repos.
out="$(fortkeep_timeout "$t" /usr/bin/python3 -I "$SCAN" --sweep --budget "$budget" --max-files "$big" ${priv[@]+"${priv[@]}"} ${npms[@]+"${npms[@]}"} \
  ${args[@]+"${args[@]}"} ${trees[@]+"${trees[@]}"} 2>/dev/null)"; rc=$?
[ "$rc" -ne 142 ] || finish ERROR "The repo sweep timed out after ${t}s" "Run the check again when the Mac is less busy$skipped"
done_line="$(printf '%s\n' "$out" | grep '^DONE	' | tail -n 1)"
{ [ "$rc" -eq 0 ] && [ -n "$done_line" ]; } || finish ERROR "The repo scanner failed (exit $rc)" "fixes/files/git-scan-new-files --sweep gave no summary$skipped"
printf '%s\n' "$out" | grep -q '^PRIVATE	' && skipped=" (a private folder was excluded)"
swept="$(printf '%s' "$done_line" | cut -f2)"; total="$(printf '%s' "$done_line" | cut -f3)"
common_of() {  # REPO — the git folder its worktrees share, worked out from the words of its .git file alone
  # Nothing that file names is opened, entered or looked at: a hostile repo can name a network mount or a private
  # folder there. A worktree's .git file says `gitdir: MAIN/.git/worktrees/NAME`; any other repo is its own. A repo
  # that claims another's git folder only merges its counts with that one's: a finding that differs still shows.
  local d="$1/.git" g
  if [ ! -L "$d" ] && [ -f "$d" ]; then
    g="$(head -c 4096 "$d" | sed -n '1s/^gitdir: //p;q')"
    case "$g" in
      */../*|*/./*|*//*) ;;
      /*/.git/worktrees/*) g="${g%/worktrees/*}"; case "$g" in */.git) printf '%s\n' "$g"; return 0 ;; esac ;;
    esac
  fi
  printf '%s\n' "$d"
}
map=""  # REPO<TAB>its shared git folder, per repo with a finding
while IFS= read -r t; do
  k="$(common_of "$t")" || continue
  case "$k" in ''|*$'\t'*|*$'\n'*) continue ;; esac
  map="$map$t"$'\t'"$k"$'\n'
done <<EOF
$(printf '%s\n' "$out" | awk -F'\t' '$1 == "HIGH" || $1 == "WARN" || $1 == "ERROR" {print $2}' | sort -u)
EOF
findings() {  # SEVERITY — each finding once (one file and what was found, in one repo's worktrees), in the order found:
  # its repo's git folder, how many worktrees it was found in, the repo to name (the main checkout when it has one), file, what
  printf '%s\n' "$out" | MAP="$map" awk -F'\t' -v s="$1" '
    BEGIN { n = split(ENVIRON["MAP"], m, "\n"); for (i = 1; i <= n; i++) if ((t = index(m[i], "\t")) > 0) k[substr(m[i], 1, t - 1)] = substr(m[i], t + 1) }
    $1 == s { g = ($2 in k) ? k[$2] : $2; f = g SUBSEP $3 SUBSEP $4
      if (!(f in c)) { o[++u] = f; at[f] = $2 } else if (g == $2 "/.git") at[f] = $2
      if (!((f, $2) in seen)) { seen[f, $2] = 1; c[f]++ } }
    END { for (i = 1; i <= u; i++) { split(o[i], p, SUBSEP); print p[1] "\t" c[o[i]] "\t" at[o[i]] "\t" p[2] "\t" p[3] } }'
}
show() {  # SEVERITY — up to three findings as repo:file (what), and how many more there are
  local all n
  all="$(findings "$1")"; n="$(fortkeep_count "$all")"
  fortkeep_join "$(printf '%s\n' "$all" | head -3 | while IFS=$'\t' read -r _ wt repo file what; do
    printf '%s:%s (%s)' "$(fortkeep_tilde "$repo")" "$file" "$what"
    [ "$wt" -lt 2 ] || printf ', in %d worktrees of one repo' "$wt"
    printf '\n'
  done)" '; ' | tr -d '\n'
  [ "$n" -le 3 ] || printf ' and %d more: fortkeep scan FOLDER lists every one' $((n - 3))
}
count() { fortkeep_count "$(findings "$1")"; }
repos_of() { fortkeep_join "$(printf '%s\n' "$out" | awk -F'\t' -v s="$1" '$1 == s {print $2}' | head -3 | while IFS= read -r r; do fortkeep_tilde "$r"; done)" ', '; }
nh="$(count HIGH)"; nw="$(count WARN)"; nu="$(count UNREAD)"; np="$(count INFO)"; ne="$(count ERROR)"
lower=""; [ "$nw" -eq 0 ] || lower=" $nw lower-confidence finding(s) to look at: $(show WARN)."
unread=""; [ "$nu" -eq 0 ] || unread=" Could not list the files of $nu repo(s): $(repos_of UNREAD)."
[ "$ne" -eq 0 ] || unread="$unread Could not read $ne part(s) of the repos: $(show ERROR)."
part=""; [ "$np" -eq 0 ] || part=" $np repo(s) over $big files had only their config, hook and agent files scanned: $(repos_of INFO)."
what="repo(s)"; [ "$nx" -eq 0 ] || what="repo(s) and extension folder(s)"
partly=""
if [ $((swept + nu)) -lt "$total" ]; then
  partly=" The time ran out after $swept of $total ${what//(s)/s}: fortkeep scan FOLDER sweeps one folder at a time"
  [ -n "${FORTKEEP_WEEKLY_RUN:-}${FORTKEEP_LONG_RUN:-}" ] || partly="$partly, and fortkeep check typed in the Terminal app, or the weekly security check (BL-AU-02), gives the whole sweep three times as long"
  partly="$partly."
fi
if [ "$nh" -gt 0 ]; then
  nr="$(fortkeep_count "$(findings HIGH | cut -f1 | sort -u)")"  # worktrees of one repo are one repo
  where="repo(s)"; printf '%s\n' "$out" | awk -F'\t' '$1 == "HIGH" {print $2}' | grep -q '/extensions$' && where="repo(s) or extension folder(s)"
  printf '%s\n' "$out" | awk -F'\t' '$1 == "HIGH" {print $2}' | grep -q '/lib/cli\.js$' && where="$where or npm install(s)"
  # Each finding as an id and the name accept.sh shows the person: the id a fingerprint of the repo's shared git folder
  # (so every worktree of it gives the same one), file:line and what was found, from the scanner's words alone (no file
  # in a swept repo is read for it). Perl's Unicode settings are dropped: they would end the hashing at a wide character.
  # A list that doesn't hold every finding is left empty, which no accept covers, never partial.
  fps="$(findings HIGH | /usr/bin/env -u PERL_UNICODE -u PERL5OPT -u PERL5LIB /usr/bin/perl -MDigest::SHA=sha256_hex -ne '
      chomp; my @f = split /\t/, $_, -1; my $n = "$f[2]:$f[3] ($f[4])";
      $n =~ s/^\Q$ENV{HOME}\E(?=[\/:])/~/; $n =~ s/[\x00-\x1f\x7f]//g;
      print sha256_hex("$f[0]\t$f[3]\t$f[4]"), "\t$n\n"' \
    | jq -Rsc 'split("\n") | map(select(. != "") | split("\t") | {id: .[0], name: .[1]})')"
  [ "$(jq length <<<"${fps:-[]}" 2>/dev/null)" = "$nh" ] || fps="[]"
  finish FAIL "$nh repo-poisoning indicator(s) in $nr $where" \
    "$(show HIGH). Don't install, build, run or open these in an agent or editor; type /if-red.$partly$unread$blk$part$lower$skipped" "$fps"
elif [ -n "$partly" ] || [ "$nu" -gt 0 ] || [ "$ne" -gt 0 ] || [ -n "$blocked" ]; then
  note="${partly# }$unread$blk$part$lower$skipped"
  finish ERROR "Swept $swept of $total $what, none flagged so far" "${note# }"
else
  note="${part# }$lower$skipped"
  ext=""; [ "$nx" -eq 0 ] || ext=" and $nx editor extension folder(s)"
  [ "$nn" -eq 0 ] || ext="$ext and $nn npm install(s)"
  finish PASS "${#args[@]} repo(s)$ext swept, none flagged" "${note# }"
fi
