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
    --*) usage ;;
    *) res="$1"; shift ;;
  esac
done
[ -n "$name" ] || usage
[ -f "$res" ] || { echo "no results yet: run checks/run.sh first" >&2; exit 2; }
jq -e '(.run | type == "string" and test("^[0-9]{8}T[0-9]{6}Z$")) and (.macos | type == "string") and (.overlays | type == "array") and (.results | type == "array")' "$res" >/dev/null 2>&1 \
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
# The detailed report's results, grouped: jq filters that the Markdown and HTML builders below share. A field is a
# label and a value; an empty one is left out.
DETAIL_JQ='include "results";
  def heading: if . == "URGENT" then "Urgent" else . end;
  def subhead: if . == "URGENT" then "may mean this Mac is compromised now" else "" end;
  def fields: [["Found", .evidence // ""], [if .status == "ACCEPTED" then "Reason" else "Note" end, .note // ""]]
    | map(select(.[1] != ""));
  def fixtag: if .status == "ERROR" then "Could not check" else "Fix: \(.fix_by)" end;
  def groups: [.[] | select(.status | IN("FAIL", "ERROR", "ACCEPTED"))] | group_by(.group | group_rank);'
# Every value from results.json, and the name, reaches the Markdown through md, which makes it inert: one line,
# direction marks shown, and each character Markdown or HTML would act on backslash-escaped, so a value can't become a
# tag, link, image, emphasis or table cell. nobidi shows each mark that reorders text, so none can disguise a name.
BIDI='def nobidi: gsub("[\u202a-\u202e\u2066-\u2069\u200e\u200f]"; "(direction mark)");'
MDESC="$BIDI"'def md: tostring | nobidi | gsub("[\r\n]+"; " ") | gsub("(?<c>[\\\\`*_\\[\\]<>&|~])"; "\\\(.c)");'
TABLE="$(jq -r "$MDESC"'.[] | "| \(.id | md) | \(.title | md) | \(.level | md) | \(.status | md) |"' <<<"$SORTED")" || fail "could not read controls from results.json"
ACCEPTED="$(jq -r "$MDESC"'
  [.results[] | select(.status == "ACCEPTED")] | sort_by(.id)
  | if length == 0 then "" else
      "## Accepted decisions\n\n| Control | Reason |\n|---|---|\n"
      + (map("| \(.id | md) | \(.note // "" | md) |") | join("\n")) + "\n"
    end' "$res")" || fail "could not read accepted reasons"
DETAIL=""
if [ -n "$detail" ]; then
  DETAIL="$(INTRO="$INTRO" NOTHING="$NOTHING" jq -r -L "$FORTKEEP_LIB_DIR" "$DETAIL_JQ$MDESC"'
    groups | "## What needs attention\n\n"
    + if length == 0 then env.NOTHING else env.INTRO + "\n" + (map(
        "\n### \(.[0].group | heading)\(.[0].group | subhead | if . == "" then "" else ": " + . end)\n\n"
        + (map("- **\(.id | md) · \(.title | md)** · \(.status | md) · \(fixtag)"
            + (fields | map("\n  - \(.[0]): \(.[1] | md)") | join(""))) | join("\n"))
        + "\n") | join("")) end' <<<"$SORTED")" || fail "could not build the details"
fi
# The score in the words the Terminal uses (results.jq, score_parts): "40 of 61 met · 7 to fix · 2 don't apply".
SUMMARY="$(jq -r -L "$FORTKEEP_LIB_DIR" --slurpfile c "$CONTROLS" \
  'include "results"; ($c[0] | controls_by_id) as $ctl | .results | score_parts($ctl) | map(.[0]) | join(" · ")' "$res")" \
  || fail "could not summarise results.json"
MACOS="$(jq -r '.macos | split(".")[0]' "$res")" || fail "could not read macOS version"
RUN="$(jq -r .run "$res")" || fail "could not read run id"
CHECKED="$(jq -r '.run | strptime("%Y%m%dT%H%M%SZ") | strftime("%e %B %Y, %H:%M UTC") | ltrimstr(" ")' "$res")" \
  || fail "could not read the time of the run from its id: $RUN"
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
ESC="$BIDI"'def esc: tostring | nobidi | gsub("&"; "&amp;") | gsub("<"; "&lt;") | gsub(">"; "&gt;") | gsub("\""; "&quot;") | gsub([39] | implode; "&#39;");
  def pill: "<span class=\"pill \(.|ascii_downcase|esc)\">\(.|esc)</span>";
  # wbr: a path may break after each slash rather than mid-word; esc leaves no slash of its own.
  def wbr: esc | gsub("/"; "/<wbr>");
'
H_ROWS="$(jq -r "$ESC"'
  .[]
  | (.id | esc) as $id
  | "<tr><td class=\"id\">\($id)</td><td>\(.title | esc)</td><td><span class=\"lvl\">\(.level | esc)</span></td><td>"
    + (if .status == "ACCEPTED" and ((.note // "") != "")
       then "<button type=\"button\" class=\"pill accepted tog\" aria-expanded=\"false\" aria-controls=\"r-\($id)\">ACCEPTED<span class=\"car\" aria-hidden=\"true\"></span></button></td></tr>"
            + "<tr class=\"why-row\" id=\"r-\($id)\" hidden><td></td><td colspan=\"3\"><span class=\"why-l\">Reason</span>\(.note | esc)</td></tr>"
       else "\(.status | pill)</td></tr>" end)' <<<"$SORTED")" || fail "could not build the HTML rows"
H_TALLY="$(jq -r -L "$FORTKEEP_LIB_DIR" 'include "results"; '"$ESC"'.results | tally | sort_by(.status | status_rank)
  | map("\(.status | pill) <span>\(.count)</span>&nbsp;&nbsp;") | join("")' "$res")" || fail "could not build the HTML summary"
# The score's words, then a bar of the share met.
H_SCORE="$(jq -r -L "$FORTKEEP_LIB_DIR" --slurpfile c "$CONTROLS" 'include "results"; '"$ESC"'
  ($c[0] | controls_by_id) as $ctl | .results
  | ([.[] | select(.status != "NA")] | [length, count(.status == "PASS")]) as [$n, $met] | score_parts($ctl) as $p
  | "<p class=\"headline\"><b>\($p[0][0] | esc)</b>"
    + ($p[1:] | map("<span> · </span><span class=\"k-\(.[1] | esc)\">\(.[0] | esc)</span>") | join("")) + "</p>"
    + "<div class=\"bar\" role=\"img\" aria-label=\"\($p[0][0] | esc)\"><span style=\"width:\(if $n > 0 then $met * 1000 / $n | floor / 10 else 0 end | esc)%\"></span></div>"' "$res")" \
  || fail "could not build the HTML score"
H_META="$(NAME="$name" CHECKED="$CHECKED" MACOS="$MACOS" LAYERS="$LAYERS" VERSION="$VERSION" jq -rn "$ESC"'
  [["Person", env.NAME], ["Checked", env.CHECKED], ["macOS", env.MACOS], ["Standard", env.LAYERS], ["fortkeep version", env.VERSION]]
  | map("<div><dt>\(.[0] | esc)</dt><dd>\(.[1] | esc)</dd></div>") | join("")')" || fail "could not build the HTML details"
H_IDS="$(RUN="$RUN" COMMIT="$COMMIT" CTLHASH="$CTLHASH" jq -rn "$ESC"'
  [["Run", env.RUN], ["fortkeep commit", env.COMMIT], ["Controls (SHA-256)", env.CTLHASH]]
  | map("<dt>\(.[0] | esc)</dt><dd>\(.[1] | esc)</dd>") | join("")')" || fail "could not build the HTML details"
H_TEXT="$(TITLE="$TITLE" NOTICE="$NOTICE" CONTAINS="$CONTAINS" jq -rn "$ESC"'
  env.TITLE, env.CONTAINS, if env.NOTICE == "" then "" else "<p class=\"notice\">\(env.NOTICE | esc)</p>" end')" \
  || fail "could not build the HTML text"
H_DETAIL=""
if [ -n "$detail" ]; then
  H_DETAIL="$(INTRO="$INTRO" NOTHING="$NOTHING" jq -r -L "$FORTKEEP_LIB_DIR" "$DETAIL_JQ$ESC"'
    groups | "<section class=\"attention\"><h2>What needs attention</h2><p class=\"legend\">"
    + if length == 0 then "\(env.NOTHING | esc)</p>" else "\(env.INTRO | esc)</p>" + (map(
        "<h3>\(.[0].group | heading | esc)<small>\(.[0].group | subhead | esc)</small></h3><div class=\"items\">"
        + (map("<article class=\"item\"><div class=\"item-h\"><span class=\"id\">\(.id | esc)</span><span class=\"item-t\">\(.title | esc)</span>"
            + "\(.status | pill)<span class=\"tag\">\(fixtag | esc)</span></div>"
            + (fields | map("<div class=\"fld\"><span class=\"lbl\">\(.[0] | esc)</span><p>\(.[1] | wbr)</p></div>") | join(""))
            + "</article>") | join(""))
        + "</div>") | join("")) end + "</section>"' <<<"$SORTED")" || fail "could not build the HTML details"
fi
htmp="$(mktemp "$dir/.$out.XXXXXX")" || fail "could not create temporary file"
{ IFS= read -r H_TITLE; IFS= read -r H_CONTAINS; IFS= read -r H_NOTICE; } <<<"$H_TEXT"
TITLE="$H_TITLE" NOTICE="$H_NOTICE" CONTAINS="$H_CONTAINS" DETAIL="$H_DETAIL" META="$H_META" SCORE="$H_SCORE" IDS="$H_IDS" \
  TALLY="$H_TALLY" ROWS="$H_ROWS" \
  perl -0pe 's/\{\{(TITLE|NOTICE|CONTAINS|DETAIL|META|SCORE|IDS|TALLY|ROWS)\}\}/$ENV{$1}/g' "$FORTKEEP_REPO/templates/posture-summary.html" > "$htmp" \
  || { rm -f "$htmp"; fail "could not render $out.html"; }
tmp="$(mktemp "$dir/.$out.XXXXXX")" || fail "could not create temporary file"
MDTEXT="$(NAME="$name" RUN="$RUN" MACOS="$MACOS" LAYERS="$LAYERS" jq -rn "$MDESC"'env.NAME, env.RUN, env.MACOS, env.LAYERS | md')" \
  || fail "could not build the Markdown details"
{ IFS= read -r MDNAME; IFS= read -r MDRUN; IFS= read -r MDMACOS; IFS= read -r MDLAYERS; } <<<"$MDTEXT"
# A placeholder that is empty takes the blank line after it along.
TITLE="$TITLE" NOTICE="${NOTICE:+> $NOTICE}" CONTAINS="$CONTAINS" DETAIL="$DETAIL" \
  NAME="$MDNAME" CHECKED="$CHECKED" RUN="$MDRUN" MACOS="$MDMACOS" LAYERS="$MDLAYERS" SUMMARY="$SUMMARY" TABLE="$TABLE" ACCEPTED="$ACCEPTED" \
  VERSION="$VERSION" COMMIT="$COMMIT" CTLHASH="$CTLHASH" \
  perl -0pe 's{\{\{(TITLE|NOTICE|CONTAINS|DETAIL|NAME|CHECKED|RUN|MACOS|LAYERS|SUMMARY|TABLE|ACCEPTED|VERSION|COMMIT|CTLHASH)\}\}(\n\n)?}{length $ENV{$1} ? $ENV{$1} . (defined $2 ? $2 : "") : ""}ge' \
  "$FORTKEEP_REPO/templates/posture-summary.md" > "$tmp" \
  || fail "could not render the $out"
mv -f "$tmp" "$dir/$out.md" || fail "could not write $out.md"
mv -f "$htmp" "$dir/$out.html" || fail "could not write $out.html"
echo "$dir/$out.md"
# No PDF is not a failure: pdf.sh's last lines say why, and how to get one.
"$(dirname "$0")/pdf.sh" "$dir/$out.html" || :
