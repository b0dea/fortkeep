#!/bin/bash -p
# Counts, or redacts, values that look like secrets in the transcripts coding agents keep: Claude Code's projects
# folders, Claude Desktop's local agent mode sessions, Codex's sessions and history, OpenCode's JSON storage. BL-SE-10's
# check runs `count`; its fix, and the weekly job once the person opted in, run `apply`.
# Usage: transcript-scrub.sh count|apply [SECONDS]. SECONDS is the time budget (default none).
# Prints transcript-scrub.pl's lines (a STORE line per transcript folder, then DONE), plus PRIVATE when a private
# folder was left out. Never a value, a line or a file name.
# Not covered: Codex's SQLite stores and OpenCode's database (macOS's sqlite3 can't even open a database the agent
# keeps in WAL mode read-only without writing beside it), and Codex's zstd-compressed sessions (counted as COMPRESSED:
# macOS has no zstd). Credential stores (auth.json, .credentials.json) are never listed.
here="$(cd "$(dirname "$0")" && pwd -P)"
. "$here/../../checks/lib/common.sh"
. "$here/../../checks/lib/agents.sh"
case "${1:-}" in count|apply) ;; *) echo "usage: transcript-scrub.sh count|apply [SECONDS]" >&2; exit 2 ;; esac
case "${2:-0}" in *[!0-9]*) echo "usage: transcript-scrub.sh count|apply [SECONDS]" >&2; exit 2 ;; esac

roots() {  # KIND<TAB>PATH for each transcript folder or file; "!" for one left out as private
  local d
  while IFS= read -r d; do
    [ "$d" = '!skipped' ] && { echo '!'; continue; }
    [ -n "$d" ] && printf 'claude\t%s\n' "$d/projects"
  done <<EOF
$(fortkeep_claude_scan)
EOF
  printf 'json\t%s\n' "$HOME/Library/Application Support/Claude/local-agent-mode-sessions"
  while IFS= read -r d; do
    [ "$d" = '!skipped' ] && { echo '!'; continue; }
    [ -n "$d" ] && printf 'json\t%s\n' "$d/sessions" "$d/archived_sessions" "$d/history.jsonl"
  done <<EOF
$(fortkeep_codex_dirs)
EOF
  printf 'json\t%s\n' "$HOME/.local/share/opencode/storage"
}

list() {  # the engine's input: each transcript folder once (compared by its physical path), then its files
  local kind p r d w seen="" names home
  # Claude Code's config folders come as physical paths: named from the home folder in that spelling too.
  home="$(cd "$HOME" 2>/dev/null && pwd -P)" || home="$HOME"
  # fortkeep_walk prunes the private folders as the list spells them; a folder walked by its physical path (Claude
  # Code's config folders come that way) needs their physical spellings pruned too.
  local e ph prune=() priv=""
  while IFS= read -r e; do
    [ -n "$e" ] || continue
    priv="$priv$e"$'\n'
    ph="$(fortkeep_physical "$e")" && [ "$ph" != "$e" ] || continue
    priv="$priv$ph"$'\n'
    prune+=(-ipath "$(printf '%s' "$ph" | sed 's/[][*?\\]/\\&/g')" -prune -o)
  done <<EOF
$(fortkeep_private_list)
EOF
  while IFS="$(printf '\t')" read -r kind p; do
    [ "$kind" = '!' ] && { printf '\003\0'; continue; }
    [ -e "$p" ] || continue
    if fortkeep_is_private "$p"; then printf '\003\0'; continue; fi
    if [ -d "$p" ]; then r="$(cd "$p" 2>/dev/null && pwd -P)" || r="$p"
    else r="$(fortkeep_realpath "$p")"; [ -n "$r" ] || r="$p"; fi
    d="$r"; [ -d "$r" ] || d="$(dirname "$r")"
    if fortkeep_private_physical "$d" || fortkeep_is_private "$r"; then printf '\003\0'; continue; fi
    case "|$seen|" in *"|$r|"*) continue ;; esac
    seen="$seen|$r"
    case "$p" in "$home"/*) d="~${p#"$home"}" ;; *) d="$(fortkeep_tilde "$p")" ;; esac
    printf '\001%s\0' "$d"
    if [ -f "$r" ]; then printf '%s\0' "$r"; continue; fi
    names=(-name '*.jsonl' -o -name '*.json' -o -name '*.zst')
    [ "$kind" = claude ] && names+=(-o -name '*.txt')  # tool output Claude Code kept beside a transcript
    # Walked as spelled, so the private list prunes inside it; find doesn't enter a symlink it starts at.
    w="$p"; [ ! -L "$p" ] || w="$r"
    # The walk's exit code says whether every folder in it could be read.
    fortkeep_walk "$w" ${prune[@]+"${prune[@]}"} -type f \( "${names[@]}" \) ! -name auth.json ! -name .credentials.json -print0 || printf '\002\0'
    # A private folder inside it was left out: say so.
    while IFS= read -r e; do case "$e" in "$w"/*) [ ! -e "$e" ] || { printf '\003\0'; break; } ;; esac; done <<EOF
$priv
EOF
  done <<EOF
$(roots)
EOF
}

out="$(list | /usr/bin/perl "$here/transcript-scrub.pl" "$1" "${2:-0}")" || { echo "transcript-scrub.sh: the scan failed" >&2; exit 1; }
printf '%s\n' "$out"
