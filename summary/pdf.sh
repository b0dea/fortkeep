#!/bin/bash
# Prints an HTML file to a PDF beside it (same name, .pdf) with a Chromium-family browser installed on this Mac. The
# browser runs headless, with a throwaway profile in a temporary folder it deletes afterwards, so the person's own
# profile, extensions and sign-ins are never opened; its background services are off and no host name resolves, so
# it sends nothing. Prints the PDF's path. When it can't make one, it says why and how to make one by hand, removes
# any older PDF beside the page so none is left that doesn't match it, and exits 3.
# Usage: summary/pdf.sh HTML_FILE
. "$(dirname "$0")/../checks/lib/common.sh"
. "$(dirname "$0")/../checks/lib/apps.sh"
[ $# -eq 1 ] && [ "${1%.html}" != "$1" ] || { echo "usage: $0 HTML_FILE" >&2; exit 2; }
[ -f "$1" ] || { echo "no such page: $1" >&2; exit 2; }
html="$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")" || { echo "could not find the folder of $1" >&2; exit 2; }
pdf="${html%.html}.pdf"
by_hand="To make one, open $html in any browser, then File → Print → Save as PDF."
none() { rm -f "$pdf"; echo "No PDF was made: $1. $by_hand" >&2; exit 3; }

# Each one's program has the app's own name. Arc is left out: its own shell may not honour --headless or
# --user-data-dir, and would then open a window with the person's profile.
browser=""
for n in "Google Chrome" "Brave Browser" "Microsoft Edge" "Chromium" "Vivaldi"; do
  app="$(fortkeep_app "$n")" && [ -x "$app/Contents/MacOS/$n" ] && { browser="$n"; break; }
done
[ -n "$browser" ] || none "no Chrome, Brave, Edge, Chromium or Vivaldi is installed, and macOS has nothing else that prints a web page to PDF"

profile="$(mktemp -d "${TMPDIR:-/tmp}/fortkeep-pdf.XXXXXX")" || none "could not create a temporary folder for $browser"
url="file://$(printf '%s' "$html" | perl -pe 's/([^A-Za-z0-9\/._~-])/sprintf("%%%02X", ord $1)/ge')"
# fortkeep_timeout ends the browser's whole process group when it returns, so no helper process outlives it.
fortkeep_timeout 60 "$app/Contents/MacOS/$browser" --headless --disable-gpu --user-data-dir="$profile" \
  --no-first-run --no-default-browser-check --disable-background-networking --disable-component-update \
  --disable-sync --disable-extensions --use-mock-keychain --host-resolver-rules='MAP * ~NOTFOUND' \
  --no-pdf-header-footer --print-to-pdf="$profile/out.pdf" "$url" </dev/null >/dev/null 2>&1
rc=$?
made=""
if [ -s "$profile/out.pdf" ] && [ "$(head -c 5 "$profile/out.pdf")" = "%PDF-" ]; then made=1
  mv -f "$profile/out.pdf" "$pdf" || made=moved
elif [ -s "$profile/out.pdf" ]; then made=bad
fi
rm -rf "$profile" || echo "could not remove the browser's temporary profile: $profile" >&2
case "$made:$rc" in
  1:*) echo "$pdf" ;;
  moved:*) none "could not write $pdf" ;;
  bad:*) none "what $browser wrote is not a PDF" ;;
  :0) none "$browser wrote no PDF" ;;
  :142) none "$browser did not finish within 60 seconds" ;;
  *) none "$browser stopped with exit $rc and wrote no PDF" ;;
esac
