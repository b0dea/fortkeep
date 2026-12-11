#!/bin/bash
# Prints an HTML file to a PDF beside it (same name, .pdf) with a browser installed on this Mac. The browser runs
# headless, with a throwaway profile in a temporary folder deleted on every exit, so the person's own profile,
# extensions and sign-ins are never opened; every host name and address it tries is set to fail, so it sends nothing.
# Prints the PDF's path. When it can't make one, it says why and how to get one, removes any older PDF beside the page
# so none is left that doesn't match it, and exits 3: no browser it can use, or 4: each one it tried failed.
# Usage: summary/pdf.sh HTML_FILE
. "$(dirname "$0")/../checks/lib/common.sh"
. "$(dirname "$0")/../checks/lib/apps.sh"
[ $# -eq 1 ] && [ "${1%.html}" != "$1" ] || { echo "usage: $0 HTML_FILE" >&2; exit 2; }
[ -f "$1" ] || { echo "no such page: $1" >&2; exit 2; }
html="$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")" || { echo "could not find the folder of $1" >&2; exit 2; }
pdf="${html%.html}.pdf"
limit="${FORTKEEP_PDF_TIMEOUT:-60}"
case "$limit" in ''|*[!0-9]*|0*|?????*) limit=60 ;; esac  # 1 to 9999 seconds; perl's alarm sets no limit for 0 or a number too big for it
by_hand="open $html in any browser, then File → Print → Save as PDF"
# The command that makes this page again outside any agent, in the person's own Terminal, where no sandbox stops the
# browser.
case "${html##*/}" in posture-report.html) again="fortkeep summary --detail" ;; *) again="fortkeep summary" ;; esac
none() {  # EXIT_CODE REASON
  [ -d "$pdf" ] || rm -f "$pdf"
  echo "No PDF was made: $2." >&2
  if [ "$1" -eq 4 ]; then echo "To get it, run $again in the Terminal app, outside your coding agent, or $by_hand." >&2
  else echo "To get it, $by_hand." >&2; fi
  exit "$1"
}
[ ! -d "$pdf" ] || { echo "No PDF was made: $pdf is a folder. Move it away, then build again." >&2; exit 4; }
# Inside an agent's sandbox the browser is stopped every time, after seconds, leaving a crash report: don't start it.
# Codex marks its sandbox with CODEX_SANDBOX.
[ -z "${CODEX_SANDBOX:-}" ] || none 4 "this runs inside a coding agent's sandbox, which stops the browser"

# Only browsers seen to print with these flags. Brave is left out: headless, it starts its own services and never
# prints. Arc's own shell may not honour --headless or --user-data-dir, and would then open the person's profile.
# Each one's program has the app's own name; when one fails, the next one installed is tried.
BROWSERS=("Google Chrome")
tried=""; why=""
for n in "${BROWSERS[@]}"; do
  if ! app="$(fortkeep_app "$n")" || [ ! -x "$app/Contents/MacOS/$n" ]; then continue; fi
  tried=1
  profile="$(mktemp -d "${TMPDIR:-/tmp}/fortkeep-pdf.XXXXXX")" || none 4 "could not create a temporary folder for $n"
  trap 'rm -rf "$profile"' EXIT
  # Stopped from outside: the EXIT trap removes the profile, then the script dies of the same signal, so its caller
  # stops too.
  trap 'trap - HUP; kill -HUP $$' HUP; trap 'trap - INT; kill -INT $$' INT; trap 'trap - TERM; kill -TERM $$' TERM
  url="file://$(printf '%s' "$html" | perl -pe 's/([^A-Za-z0-9\/._~-])/sprintf("%%%02X", ord $1)/ge')"
  # fortkeep_timeout ends the browser's whole process group when it returns or is stopped, so no helper outlives it.
  fortkeep_timeout "$limit" "$app/Contents/MacOS/$n" --headless --disable-gpu --user-data-dir="$profile" \
    --no-first-run --no-default-browser-check --disable-background-networking --disable-component-update \
    --disable-sync --disable-extensions --use-mock-keychain --host-resolver-rules='MAP * ~NOTFOUND' \
    --no-pdf-header-footer --print-to-pdf="$profile/out.pdf" "$url" </dev/null >/dev/null 2>&1
  rc=$?
  out="$profile/out.pdf"
  # A whole PDF: the browser finished, and the file has both the header and the end-of-file trailer.
  if [ "$rc" -eq 0 ] && [ "$(head -c 5 "$out" 2>/dev/null)" = "%PDF-" ] && tail -c 1024 "$out" | LC_ALL=C grep -aq '%%EOF'; then
    if ! { chmod 600 "$out" && mv -f -- "$out" "$pdf"; }; then none 4 "could not write $pdf"; fi
    rm -rf "$profile"; trap - EXIT
    echo "$pdf"
    exit 0
  fi
  if sig="$(fortkeep_signal_name "$rc")"; then
    why="$n was stopped (signal $sig)$([ "$sig" = ABRT ] && echo ": a coding agent's sandbox can do that")"
  elif [ "$rc" -eq 142 ]; then why="$n did not finish within the time limit ($limit s)"
  elif [ "$rc" -ne 0 ]; then why="$n stopped with exit $rc"
  elif [ -s "$out" ]; then why="what $n wrote is not a whole PDF"
  else why="$n wrote no PDF"; fi
  rm -rf "$profile" || echo "could not remove the browser's temporary profile: $profile" >&2
  trap - EXIT
done
[ -n "$tried" ] || none 3 "no browser fortkeep can print with is installed (it uses Google Chrome)"
none 4 "$why"
