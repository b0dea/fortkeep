# BL-OS-10 · The terminal that runs your agents has no Full Disk Access

**Why:** Full Disk Access lets an app read everything on the Mac, including Safari, Mail and Messages data. Whatever your terminal starts inherits it: coding agents, npm install scripts and MCP servers. One bad package then reads what macOS would otherwise block.

**Real attack:** AmnesiaStealer (2026) reads Safari cookies and the permissions database from a mounted disk snapshot. Jamf found this works only when the process behind the read holds Full Disk Access, for example a Terminal that has it. ([source](https://www.jamf.com/blog/amnesia-stealer-macos-infostealer-clickfix/))

**Check it yourself:** in the terminal your agent runs in, type `head -c1 ~/Library/Safari/Bookmarks.plist >/dev/null` and `ls ~/Library/Mail >/dev/null`. "Operation not permitted" is the good answer; no message means that terminal has Full Disk Access.

**How to fix:** open System Settings → Privacy & Security → Full Disk Access and turn your terminal (and any editor or agent app listed) off, then quit and reopen it. When a tool such as KnockKnock needs it, give Full Disk Access to that app only.

**What the agent is doing:** reading one byte of Safari's bookmarks and listing (never printing) the Mail and Messages folders, only to learn whether the app running the check has Full Disk Access; it prints no content. The weekly run reports N/A, as it isn't started from your terminal.
