#!/bin/bash -p
# Counts, or redacts, values that look like secrets in the transcripts coding agents keep, and nothing else in their
# folders: Claude Code's prompt history and its sessions, subagent sessions and saved tool output in each config
# folder (`history.jsonl` and `projects`), the sessions inside each Claude Desktop local agent mode session, and
# Codex's sessions and history. BL-SE-10's check runs `count`; its fix, and the weekly job once the person opted in,
# run `apply`.
# Usage: transcript-scrub.sh count|apply [SECONDS] | roots. SECONDS is the time budget (default none). `roots` prints the
# transcript folders that would be read, one per line, so a stored result can say which folders it answers for.
# Prints transcript-scrub.pl's lines; never a value, a line or a file name.
# Not covered: the SQLite databases Codex and OpenCode keep (rewriting an app's own database in place, with no backup,
# isn't safe), and Codex's zstd-compressed sessions (counted as COMPRESSED: macOS has no zstd).
here="$(cd "$(dirname "$0")" && pwd -P)"
. "$here/../../checks/lib/common.sh"
. "$here/../../checks/lib/agents.sh"
usage() { echo "usage: transcript-scrub.sh count|apply [SECONDS] | roots" >&2; exit 2; }
case "${1:-}" in count|apply|roots) ;; *) usage ;; esac
case "${2:-0}" in *[!0-9]*) usage ;; esac

DESKTOP="$HOME/Library/Application Support/Claude/local-agent-mode-sessions"
roots() {  # KIND<TAB>PATH for each transcript folder or file; "!" for one left out as private
  local d s
  while IFS= read -r d; do
    [ "$d" = '!skipped' ] && { echo '!'; continue; }
    # Its sessions, and history.jsonl: every prompt the person typed or pasted, one JSON object a line.
    [ -n "$d" ] && printf 'claude\t%s\n' "$d/projects" && printf 'file\t%s\n' "$d/history.jsonl"
  done <<EOF
$(fortkeep_claude_scan)
EOF
  # Claude Desktop's local agent mode: each session keeps a Claude Code config folder of its own. Only its `projects`
  # holds transcripts; the rest of the session (settings, plugins, the person's output files) is never read.
  for s in "$DESKTOP"/*/*/local_*/.claude; do
    [ -d "$s/projects" ] && printf 'desktop\t%s\n' "$s/projects"
  done
  while IFS= read -r d; do
    [ "$d" = '!skipped' ] && { echo '!'; continue; }
    [ -n "$d" ] && printf 'codex\t%s\n' "$d/sessions" "$d/archived_sessions" && printf 'file\t%s\n' "$d/history.jsonl"
  done <<EOF
$(fortkeep_codex_dirs)
EOF
}

list() {  # the engine's input: each transcript folder once (compared by its physical path), then its files
  local kind p r d w seen="" home e ph prune=()
  # Claude Code's config folders come as physical paths: named from the home folder in that spelling too.
  home="$(cd "$HOME" 2>/dev/null && pwd -P)" || home="$HOME"
  # The private folders, each in both spellings: fortkeep_walk prunes them as the list spells them, a folder walked by
  # its physical path needs the physical one too, and the engine re-checks every file against both.
  while IFS= read -r e; do
    [ -n "$e" ] || continue
    [ "$1" = roots ] || printf '\005%s\0' "$e"
    ph="$(fortkeep_physical "$e")" && [ "$ph" != "$e" ] || continue
    [ "$1" = roots ] || printf '\005%s\0' "$ph"
    prune+=(-ipath "$(printf '%s' "$ph" | sed 's/[][*?\\]/\\&/g')" -prune -o)
  done <<EOF
$(fortkeep_private_list)
EOF
  # Claude Desktop starts a session folder per task: they are named, and a stored result keyed, by the one folder that
  # holds them, so a new task doesn't make the next review read everything again.
  [ "$1" != roots ] || [ ! -d "$DESKTOP" ] || fortkeep_tilde "$DESKTOP"
  while IFS="$(printf '\t')" read -r kind p; do
    [ "$kind" = '!' ] && { [ "$1" = roots ] || printf '\003\0'; continue; }
    [ -e "$p" ] || continue
    if fortkeep_is_private "$p"; then [ "$1" = roots ] || printf '\003\0'; continue; fi
    if [ -d "$p" ]; then r="$(cd "$p" 2>/dev/null && pwd -P)" || r="$p"
    else r="$(fortkeep_realpath "$p")"; [ -n "$r" ] || r="$p"; fi
    d="$r"; [ -d "$r" ] || d="$(dirname "$r")"
    if fortkeep_private_physical "$d" || fortkeep_is_private "$r"; then [ "$1" = roots ] || printf '\003\0'; continue; fi
    case "|$seen|" in *"|$r|"*) continue ;; esac
    seen="$seen|$r"
    case "$p" in "$home"/*) d="~${p#"$home"}" ;; *) d="$(fortkeep_tilde "$p")" ;; esac
    if [ "$kind" = desktop ]; then [ "$1" != roots ] || continue; kind=claude; d="$(fortkeep_tilde "$DESKTOP")"; fi
    if [ "$1" = roots ]; then printf '%s\n' "$d"; continue; fi
    if [ -f "$r" ]; then printf '\001%s\0%s\0%s\0%s\0' "$kind" "$d" "$r" "$r"; continue; fi
    # Walked as spelled, so the private list prunes inside it; find doesn't enter a symlink it starts at.
    w="$p"; [ ! -L "$p" ] || w="$r"
    printf '\001%s\0%s\0%s\0' "$kind" "$d" "$w"
    # Candidates by name; the engine keeps only the transcripts among them, by their place in the folder. The walk's
    # exit code says whether every folder in it could be read.
    fortkeep_walk "$w" ${prune[@]+"${prune[@]}"} -type f \( -name '*.jsonl' -o -name '*.txt' -o -name '*.jsonl.zst' \
      -o -name '.*.fortkeep-*' \) -print0 || printf '\002\0'
  done <<EOF
$(roots)
EOF
}

if [ "$1" = roots ]; then list roots; exit 0; fi
# Nothing from the environment changes how perl reads the files: they are bytes.
out="$(list "$1" | /usr/bin/env -u PERL5OPT -u PERL5LIB -u PERLLIB -u PERL_UNICODE /usr/bin/perl "$here/transcript-scrub.pl" "$1" "${2:-0}")" \
  || { echo "transcript-scrub.sh: the scan failed" >&2; exit 1; }
printf '%s\n' "$out"
