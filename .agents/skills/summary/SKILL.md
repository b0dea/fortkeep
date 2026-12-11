---
name: summary
description: Build the shareable posture summary (self-reported) from the last /posture run, as a page, Markdown and PDF, or a detailed report for the person and their IT. Use for /summary, or when the person wants their Mac's security status to share or send to someone, or a report or PDF of it.
metadata:
  internal: "true"
---

# /summary

The result is a "posture summary (self-reported)". Call it that; never call it an attestation, a certificate or
proof.

1. If `reports/latest/results.json` is missing, run `/posture` first. If its `run` date is more than 7 days old,
   suggest re-running `/posture` first.
2. Ask the name to show on it: run `summary/name.sh`, then ask with options the name it printed and `Other`.
3. `summary/build.sh --name "<name>"`. It prints the path of `posture-summary.md`, writes `posture-summary.html`
   beside it, and prints the path of `posture-summary.pdf` when it could make one. When its last lines say no PDF was
   made, pass them on to the person as they are: they say why, and the command to type in the Terminal app or the
   steps to print the page themselves. Don't run it again to retry.
4. Show what it says in the shape "Showing results" in AGENTS.md sets, with the counts from its "Result" row. Then
   three short points:
   - it lists control ids, titles, levels and statuses, the reason the person wrote for each ACCEPTED item, the
     fortkeep version and commit, and a fingerprint (SHA-256 hash) of the controls file, with no file names, paths
     or machine details;
   - it is a self-report: anyone with this Mac's account could change it before sending, so it is not
     tamper-evident. The reader is trusting the person, not the file;
   - the reasons are free text: read them before sharing.
5. Ask whether they want it as a private web page they can share.
   - Claude Code with the Artifact tool: publish `reports/latest/posture-summary.html` as it is, as a new page,
     passing only its file path, title "Posture Summary (self-reported)", icon `shield` and description
     "Self-reported pass/fail summary of a Mac's security checks against fortkeep's baseline.". The guards refuse
     any other Artifact call (another file, an existing page's link, extra files). Never edit or redesign the file;
     the design lives in `templates/posture-summary.html`. Tell them it stays private until they share it from the
     page's Share menu.
   - Codex, OpenCode, or no Artifact tool: there is no page to publish. Give them the full path of
     `posture-summary.html` (in the folder step 3 printed) and tell them to open it in their browser: in
     Finder, go to that folder and double-click the file. They can send the file itself, the PDF, or
     `posture-summary.md`.
6. If there is an urgent FAIL, say before they share it that `/if-red` comes first.
7. Offer the detailed report, for themselves or their IT: the same, plus what each check found for every item not
   met, and how each is fixed. If they want it, `summary/build.sh --detail --name "<name>"` writes
   `posture-report.md`, `.html` and, when it can, `.pdf` in the same folder (no PDF: as in step 3). Say plainly that
   it holds file names and paths from this Mac, so it is only for them and people they trust. Never publish it as a
   page; give them its path.
