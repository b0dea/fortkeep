#!/bin/bash
# Builds posture-summary.md and posture-summary.html next to results.json: ids, titles, levels and statuses, the
# person's written reason for each ACCEPTED item, and which fortkeep and which controls produced them. --detail builds
# posture-report.md and .html instead, for the person and people they trust: the same, plus what the check found
# (evidence and note) for each FAIL, ERROR and ACCEPTED, and how each is fixed. Then a PDF of the page, when
# summary/pdf.sh can make one. Prints the .md's path, then the PDF's when there is one.
# Usage: summary/build.sh [--detail] --name "Full Name" [results.json]
. "$(dirname "$0")/../checks/lib/common.sh"
. "$(dirname "$0")/../checks/lib/repo.sh"
usage() { echo "usage: $0 [--detail] --name \"Full Name\" [results.json]" >&2; exit 2; }
fail() { echo "$1" >&2; rm -f "${tmp:-}" "${htmp:-}"; exit 1; }
name=""; detail=""; res="$FORTKEEP_REPORTS/latest/results.json"
while [ $# -gt 0 ]; do
  case "$1" in
    --name) [ $# -ge 2 ] || usage; name="$2"; shift 2 ;;
    --detail) detail=1; shift ;;
    *) res="$1"; shift ;;
  esac
done
[ -n "$name" ] || usage
[ -f "$res" ] || { echo "no results yet: run checks/run.sh first" >&2; exit 2; }
jq -e '(.run | type == "string") and (.macos | type == "string") and (.overlays | type == "array") and (.results | type == "array")' "$res" >/dev/null 2>&1 \
  || { echo "results.json is not a valid fortkeep report" >&2; exit 2; }
CONTROLS="${FORTKEEP_CONTROLS:-$FORTKEEP_REPO/controls/controls.json}"
want="$(jq -r --slurpfile r "$res" '($r[0].overlays | map("overlay:" + .)) as $ov
  | map(select(.layer == "baseline" or .layer == "gold" or (.layer as $l | $ov | index($l) != null)))
  | map(.id) | sort | join(" ")' "$CONTROLS" 2>/dev/null)" \
  || { echo "controls file missing or unreadable: $CONTROLS" >&2; exit 2; }
have="$(jq -r '.results | map(.id) | sort | join(" ")' "$res")"
[ "$have" = "$want" ] || { echo "results are incomplete: run /posture again" >&2; exit 2; }
dir="$(cd "$(dirname "$res")" && pwd -P)"
# The order checks/lib/results.jq sets: an urgent FAIL first, then MUST, SHOULD, NICE. Each result gets its group
# and how its control is fixed, for the detailed report.
SORTED="$(jq -c -L "$FORTKEEP_LIB_DIR" --slurpfile c "$CONTROLS" \
  'include "results"; ($c[0] | controls_by_id) as $ctl | .results | ordered($ctl)
   | map(. + {group: group($ctl),
       fix_by: ($ctl[.id] | if .fix then "script" elif .fix_needs_admin then "admin step" else "guided" end)})' "$res")" \
  || fail "could not order the results"
if [ -n "$detail" ]; then
  out=posture-report; TITLE="Posture report (self-reported)"
  NOTICE="Unlike the posture summary, this report holds file names and paths from this Mac, in what each check found. It is meant for the person and the people they trust, such as their IT team; to show this Mac's status to anyone else, share the posture summary."
  CONTAINS="It holds file names, paths and other details from this Mac in what each check found."
else
  out=posture-summary; TITLE="Posture summary (self-reported)"; NOTICE=""
  CONTAINS="It contains no file names, paths, hostnames or secrets, apart from the reasons the person wrote for ACCEPTED items."
fi
INTRO="Each control not met or not checked, urgent first, then MUST, SHOULD and NICE, with what its check found. Fix: script = fortkeep fixes it after the person approves it in their agent (/fix); admin step = a command the person types in the Terminal app; guided = steps the person follows, from the control's lesson."
NOTHING="Nothing needs attention: every control is met or does not apply."
# The detailed report's results, grouped: jq filters that the Markdown and HTML builders below share.
DETAIL_JQ='include "results";
  def heading: if . == "URGENT" then "Urgent" else . end;
  def note: (if .status == "ACCEPTED" then "Reason: " else "" end) + (.note // "");
  def groups: [.[] | select(.status | IN("FAIL", "ERROR", "ACCEPTED"))] | group_by(.group | group_rank);'
TABLE="$(jq -r '.[] | "| \(.id) | \(.title) | \(.level) | \(.status) |"' <<<"$SORTED")" || fail "could not read controls from results.json"
ACCEPTED="$(jq -r '
  [.results[] | select(.status == "ACCEPTED")] | sort_by(.id)
  | if length == 0 then "" else
      "## Accepted decisions\n\n| Control | Reason |\n|---|---|\n"
      + (map("| \(.id) | \((.note // "") | gsub("[\r\n]+"; " ") | gsub("\\|"; "/")) |") | join("\n")) + "\n"
    end' "$res")" || fail "could not read accepted reasons"
DETAIL=""
if [ -n "$detail" ]; then
  DETAIL="$(INTRO="$INTRO" NOTHING="$NOTHING" jq -r -L "$FORTKEEP_LIB_DIR" "$DETAIL_JQ"'
    def cell: tostring | gsub("[\r\n]+"; " ") | gsub("\\|"; "/");
    groups | "## Details\n\n"
    + if length == 0 then env.NOTHING else env.INTRO + "\n" + (map(
        "\n### \(.[0].group | heading)\n\n| Control | Title | Status | Fix | Evidence | Note |\n|---|---|---|---|---|---|\n"
        + (map("| \(.id) | \(.title | cell) | \(.status) | \(.fix_by) | \(.evidence // "" | cell) | \(note | cell) |") | join("\n"))
        + "\n") | join("")) end' <<<"$SORTED")" || fail "could not build the details"
fi
SUMMARY="$(jq -r -L "$FORTKEEP_LIB_DIR" 'include "results"; .results | tally_text' "$res")" || fail "could not summarise results.json"
MACOS="$(jq -r '.macos | split(".")[0]' "$res")" || fail "could not read macOS version"
RUN="$(jq -r .run "$res")" || fail "could not read run id"
LAYERS="$(jq -r '(["baseline", "gold"] + (.overlays | map("overlay:" + .))) | join(", ")' "$res")" || fail "could not read overlays"
# Which fortkeep wrote it: the release, only when this copy is exactly one with a signature this Mac trusts.
VERSION="unknown (git is not available)"; COMMIT="unknown"
if ! fortkeep_needs_clt "$(command -v git || echo /usr/bin/git)" && fortkeep_has git; then
  if COMMIT="$(fortkeep_git "$FORTKEEP_REPO" rev-parse -q --verify 'HEAD^{commit}' 2>/dev/null)"; then
    if fortkeep_verify_release "$FORTKEEP_REPO"; then VERSION="$FORTKEEP_RELEASE_TAG"
    else VERSION="not a signed release: $FORTKEEP_RELEASE_PROBLEM"; fi
  else
    COMMIT="unknown"; VERSION="unknown (not a git checkout)"
  fi
fi
CTLHASH="$(shasum -a 256 "$CONTROLS" 2>/dev/null | cut -d' ' -f1)"
[ -n "$CTLHASH" ] || fail "could not hash the controls file: $CONTROLS"
# HTML fragments for templates/posture-summary.html: every value goes through esc, the page has no other input.
ESC='def esc: tostring | gsub("&"; "&amp;") | gsub("<"; "&lt;") | gsub(">"; "&gt;") | gsub("\""; "&quot;") | gsub([39] | implode; "&#39;");
  def pill: "<span class=\"pill \(.|ascii_downcase|esc)\">\(.|esc)</span>";'
H_ROWS="$(jq -r "$ESC"'
  .[]
  | (.id | esc) as $id
  | "<tr><td class=\"id\">\($id)</td><td>\(.title | esc)</td><td><span class=\"lvl\">\(.level | esc)</span></td><td>"
    + (if .status == "ACCEPTED" and ((.note // "") != "")
       then "<button type=\"button\" class=\"pill accepted tog\" aria-expanded=\"false\" aria-controls=\"r-\($id)\">ACCEPTED<span class=\"car\" aria-hidden=\"true\"></span></button></td></tr>"
            + "<tr class=\"why-row\" id=\"r-\($id)\" hidden><td></td><td colspan=\"3\"><span class=\"why-l\">Reason</span>\(.note | esc)</td></tr>"
       else "\(.status | pill)</td></tr>" end)' <<<"$SORTED")" || fail "could not build the HTML rows"
H_TALLY="$(jq -r -L "$FORTKEEP_LIB_DIR" 'include "results"; '"$ESC"'.results | tally | map("\(.status | pill) <span>\(.count)</span>&nbsp;&nbsp;") | join("")' "$res")" || fail "could not build the HTML summary"
H_META="$(NAME="$name" RUN="$RUN" MACOS="$MACOS" LAYERS="$LAYERS" VERSION="$VERSION" COMMIT="$COMMIT" CTLHASH="$CTLHASH" jq -rn "$ESC"'
  [["Person", env.NAME], ["Checked (UTC)", env.RUN], ["macOS", env.MACOS], ["Standard", env.LAYERS],
   ["fortkeep version", env.VERSION], ["fortkeep commit", env.COMMIT], ["Controls (SHA-256)", env.CTLHASH]]
  | map("<div><dt>\(.[0] | esc)</dt><dd>\(.[1] | esc)</dd></div>") | join("")')" || fail "could not build the HTML details"
H_TEXT="$(TITLE="$TITLE" NOTICE="$NOTICE" CONTAINS="$CONTAINS" jq -rn "$ESC"'
  env.TITLE, env.CONTAINS, if env.NOTICE == "" then "" else "<p class=\"notice\">\(env.NOTICE | esc)</p>" end')" \
  || fail "could not build the HTML text"
H_DETAIL=""
if [ -n "$detail" ]; then
  H_DETAIL="$(INTRO="$INTRO" NOTHING="$NOTHING" jq -r -L "$FORTKEEP_LIB_DIR" "$DETAIL_JQ$ESC"'
    groups | "<section class=\"detail\"><h2>Details</h2><p class=\"legend\">"
    + if length == 0 then "\(env.NOTHING | esc)</p>" else "\(env.INTRO | esc)</p>" + (map(
        "<h3>\(.[0].group | heading | esc)</h3><div class=\"wrap\"><table><thead><tr><th>Control</th><th>Title</th><th>Status</th><th>Fix</th><th>Evidence</th><th>Note</th></tr></thead><tbody>"
        + (map("<tr><td class=\"id\">\(.id | esc)</td><td>\(.title | esc)</td><td>\(.status | pill)</td><td>\(.fix_by | esc)</td><td class=\"ev\">\(.evidence // "" | esc)</td><td class=\"nt\">\(note | esc)</td></tr>") | join(""))
        + "</tbody></table></div>") | join("")) end + "</section>"' <<<"$SORTED")" || fail "could not build the HTML details"
fi
htmp="$(mktemp "$dir/.$out.XXXXXX")" || fail "could not create temporary file"
{ IFS= read -r H_TITLE; IFS= read -r H_CONTAINS; IFS= read -r H_NOTICE; } <<<"$H_TEXT"
TITLE="$H_TITLE" NOTICE="$H_NOTICE" CONTAINS="$H_CONTAINS" DETAIL="$H_DETAIL" META="$H_META" TALLY="$H_TALLY" ROWS="$H_ROWS" \
  perl -0pe 's/\{\{(TITLE|NOTICE|CONTAINS|DETAIL|META|TALLY|ROWS)\}\}/$ENV{$1}/g' "$FORTKEEP_REPO/templates/posture-summary.html" > "$htmp" \
  || { rm -f "$htmp"; fail "could not render $out.html"; }
tmp="$(mktemp "$dir/.$out.XXXXXX")" || fail "could not create temporary file"
MDNAME="$(printf '%s' "$name" | tr '\r\n|' '  /')"  # one table cell
# A placeholder that is empty takes the blank line after it along.
TITLE="$TITLE" NOTICE="${NOTICE:+> $NOTICE}" CONTAINS="$CONTAINS" DETAIL="$DETAIL" \
  NAME="$MDNAME" RUN="$RUN" MACOS="$MACOS" LAYERS="$LAYERS" SUMMARY="$SUMMARY" TABLE="$TABLE" ACCEPTED="$ACCEPTED" \
  VERSION="$VERSION" COMMIT="$COMMIT" CTLHASH="$CTLHASH" \
  perl -0pe 's{\{\{(TITLE|NOTICE|CONTAINS|DETAIL|NAME|RUN|MACOS|LAYERS|SUMMARY|TABLE|ACCEPTED|VERSION|COMMIT|CTLHASH)\}\}(\n\n)?}{length $ENV{$1} ? $ENV{$1} . (defined $2 ? $2 : "") : ""}ge' \
  "$FORTKEEP_REPO/templates/posture-summary.md" > "$tmp" \
  || fail "could not render the $out"
mv -f "$tmp" "$dir/$out.md" || fail "could not write $out.md"
mv -f "$htmp" "$dir/$out.html" || fail "could not write $out.html"
# No PDF is not a failure: pdf.sh has said why, and how to make one by hand.
pdf="$("$FORTKEEP_REPO/summary/pdf.sh" "$dir/$out.html")" || pdf=""
echo "$dir/$out.md"
[ -z "$pdf" ] || echo "$pdf"
