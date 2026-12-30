# Changelog

What changed in each release, for someone deciding whether to update. Each
[GitHub release](https://github.com/b0dea/fortkeep/releases) also lists the merged pull requests.

## 0.1.16

- **An OpenCode 2 guard plugin now counts.** OpenCode 2 plugins register their guard a new way, which the check for
  each agent's own guard (GD-AI-02) didn't recognise, so it failed on a Mac whose OpenCode was guarded.

## 0.1.15

- **The deep guard no longer mistakes a look for a change.** `git config core.hooksPath` prints where a repo keeps its
  hooks, and was refused as if it moved them. Setting, clearing or editing it is refused as before.
- **A script written and run in one command now gets advice that works.** The guard can't read a file that doesn't exist
  yet, so it still refuses the pair, but it told the agent to ask you to run it. Now it says to write the file in one
  command and run it in the next, where the guard reads it. If you installed the deep guard, install it again to get
  this (docs/deep-guard.md).

## 0.1.14

- **The command guards no longer slow down on long scripts.** An agent's command that held a long script was checked
  one line at a time, and 100 lines could take minutes. An agent lets a command through when its guard runs out of
  time, so this was a gap as well as a wait. Both guards, the one in this repo and `agent-guard.sh`, now judge the
  same rules in about a second.

## 0.1.13

- **The deep guard reads what Herdr and Moshi send to another terminal.** It already read what tmux runs or types
  there. A command sent through Herdr's `hc` or `herdr-app do`, or Moshi's `moshi-hook chief`, went unread, so an agent
  could have another terminal run what it may not run itself. Now that text is checked the same way, and the call is
  refused when the text can't be read (an attached terminal, a pasted clipboard). A file written through `hc file`
  counts as a write to it. Messages between agent sessions still go through: only text the guard would refuse as a
  command is stopped. If you installed the deep guard, install it again to get this (docs/deep-guard.md).
- **The same reading of tmux is tighter.** A command tmux starts in another folder (`-c`), text held in a variable,
  arguments that xargs adds, and a line typed around Ctrl-L or Ctrl-D no longer get past it.

## 0.1.12

- **A plugin's update is no longer an urgent finding.** Claude Code updates its plugins by itself, and each update read
  as a changed agent control file, "possible malware" in the weekly mail. Now a new version from the same source is no
  change. A plugin you didn't have, one that loads from another place, or hook code that changed still is.
- **Where your plugins come from now counts too.** A plugin source pointed at someone else's repo is an urgent finding.
- **Accounts that share one plugins folder have its lists counted once,** not once per account.
- **fortkeep's own updates don't raise it either,** when they replace the scan hook fortkeep installed.
- After updating, type `fortkeep baseline accept` once, as your baseline doesn't hold where your plugins come from yet.
  Until then the check says so, and calls it urgent only when something else changed too.

## 0.1.11

Fixes for results people reported as wrong.

- **A repo's own malware-scanner rules are no longer an urgent finding.** Semgrep rules that list a payload marker as
  a pattern, in a YAML rule file (also inside a Kubernetes ConfigMap), are a lower-confidence finding to look at.
  The same marker anywhere else is urgent, as before.
- **The repo sweep counts a repo's worktrees as one repo,** and a finding repeated in each of them as one finding.
  When there are more findings than the three it shows, it says how many and how to list them.
- **Accepting the repo sweep covers only the findings it showed you.** `fortkeep accept GD-RC-01 "reason"` used to
  accept the control for good, so a real finding that came later also showed as accepted. Now a new finding fails
  again, urgent, and says it is new. If you accepted this control before, it fails once more: look at what it shows
  and accept again.
- **The browser password check passes when your password manager's extension turns saving off.** With 1Password set
  as the default password manager, Edge, Brave and Chrome keep that setting under the extension, where the check
  didn't look.
- **The MCP check leaves out servers of project folders that no longer exist,** which Claude Code never starts, and
  names the folder of each unpinned server it reports, so you can find it.
- **The weekly check sees the tools your Terminal sees.** It used your login shell's PATH only, so pnpm and yarn set
  up in `~/.zshrc` (nvm, corepack, mise) looked uninstalled and two checks changed to "doesn't apply".
- **A GitHub token that GitHub refuses is reported as that,** an expired or revoked token, with what to type. It was
  reported as "not logged in" while another check read the same token.

## 0.1.10

- **Change a file your agent may not edit, with its help: `fortkeep change FILE NEW_VERSION`.** The guards stop an
  agent from editing the files that steer it (its settings and hooks, your shell startup files, git config). Now any
  agent can write the new version to a file of its own, and you type this one command in the Terminal: it shows the
  difference, applies it when you type `apply`, and keeps the old version in the backups folder. It never runs inside
  an agent.
- **In Claude Code, you can also be asked instead.** A rule under `permissions.ask` in the root-owned managed
  settings now counts for BL-AI-03, as a `deny` rule does: Claude Code shows you each edit to that file and waits for
  your answer. The optional deep guard takes `ask` lines in its local list for the same files, so it asks instead of
  refusing, in Claude Code's default permission mode only (`docs/deep-guard.md`). Codex and OpenCode have no such
  prompt, so there the command above is the way.
- **The deep guard no longer refuses every `make` in a repo with one risky recipe.** It judges the recipes the named
  targets run, and every recipe when it can't tell. It now refuses commands handed to a terminal window to run
  (`open` of a `.command` file, AppleScript's `do script`), where no guard sees them.
- **Several accounts of one agent are checked the same from anywhere.** A config folder kept beside `~/.claude` or
  `~/.codex` under another name (`~/.claude-work`, used through `CLAUDE_CONFIG_DIR` or `CODEX_HOME`) now counts
  whoever runs the check. Before, a check your agent ran from such an account reported its files as changed since
  your baseline, an urgent finding, because a baseline accepted in the Terminal never included them. After
  updating, type `fortkeep baseline accept` once.
- **On macOS 15 the malware-process check no longer reads plutil's error text as a launch item's program.**

## 0.1.9

- **After you update, two things to do once.** Type `fortkeep update` a second time: the update that brings this
  release still runs the old updater, and the second run refreshes the installed scan hook. Then repeat the steps of
  the BL-AI-04 lesson (they need your admin password): the root-owned guard check fails until your managed settings
  carry the new `"onFailure": "block"` setting, which needs Claude Code 2.1.295 or later.
- **The weekly repo sweep finds repos nested inside another.** It looked four folders deep, so submodules, vendored
  clones and the checkouts of a test harness were never swept. The weekly check, `fortkeep check` typed in the
  Terminal app and `fortkeep scan` now look eleven deep; a check your agent runs keeps the old depth, to stay quick.
- **The repo sweep reads ignored files that run when a repo is opened.** An editor task, an agent config or a hook
  that git doesn't track (`.vscode` and `.claude` are often ignored) was never read. A known loader or worm marker
  in one fails the check; anything else is listed as a lower-confidence finding, since such a file is usually your
  own. Build output and other ignored files are still left out.
- **The weekly sweep reads larger repos in full.** A repo over 5000 files had only its config, hook and agent files
  read. The weekly job, and a check typed in the Terminal app, now read repos of up to 20000 files in full.
- **A commit dated before it was authored is a warning, not an alarm.** Long-lived projects carry a few such
  commits from clocks that were set wrong, so the repo sweep reported an urgent "forged dates" finding on a clean
  clone of one. It now lists them as a lower-confidence finding.
- **An update keeps the installed scan hook current.** `fortkeep update` now replaces the scanner in `~/.local/bin`
  (and the PATH snippet) with the new release's copy, when it is still exactly as the fix installed it. Before, the
  scan-hook check failed after every update until you applied its fix again. The update that brings this release
  still runs the old updater: type `fortkeep update` once more to refresh the scanner now.
- **`fortkeep agent` starts Claude Code in the mode that asks before each change.** Fixes are refused in auto,
  accept-edits and bypass modes, so where one of those is your default, `/fix` could apply nothing until you
  switched modes by hand.
- **The weekly check no longer reports five checks as unreadable every week.** macOS keeps a background job out of
  Desktop, Documents, Downloads and the browsers' data. For the browser profile checks and the key-file check, the
  weekly job now keeps the answer of the last review that could read them, with its date, for 35 days. Its repo
  sweep covers the folders it can read and names the ones it couldn't; your next review sweeps those too (one your agent runs looks four folders deep there,
  `fortkeep check` in the Terminal app eleven).
- **The weekly check can send its review on, by mail or chat.** Put a program of your own at
  `~/.config/fortkeep/notify`: each week that something fails and isn't accepted, it gets the list as text, new
  ones first. Accept a control you mean to keep (`fortkeep accept ID "reason"`) and it stops coming. See
  `docs/notify.md`. BL-AI-03 now asks that agents be denied edits to that program, as for the PATH file.
- **A guard that breaks now blocks.** Claude Code lets a command go ahead when a pre-command hook is missing, stops
  with an error or runs out of time, unless the hook says `"onFailure": "block"`. The managed settings fortkeep
  installs and the guard in fortkeep's own folder now say so, and the root-owned guard check (BL-AI-04) fails until
  yours do: repeat its lesson's steps once after updating. Needs Claude Code 2.1.295 or later.
- **The weekly update job can be installed for you.** A weekly update job (BL-AU-01) used to mean writing a script and a
  LaunchAgent by hand. Now the agent can install one: every Monday it upgrades Homebrew formulae and nuclei's templates and
  lists macOS updates. Homebrew casks, uv tools and global npm packages are upgraded only if you turn them on, uv and
  npm only through Safe Chain with your package-age gate. A step that fails, or a formula still outdated afterwards, is named in a
  notification and in the next review. A job of your own still counts.
- **The posture summary comes as a PDF too.** When Google Chrome is installed, `/summary` and `fortkeep summary`
  also print it to a PDF, with the browser hidden and a throwaway profile, sending nothing. Without it, they say how
  to save the page as a PDF from any browser (File → Print → Save as PDF). The summary now opens with the same score
  as the Terminal ("43 of 58 met · 7 to fix"), and gives the check time as a date.
- **A detailed report for you or your IT.** `fortkeep summary --detail`, or `/summary` when you ask for it, adds what
  each check found for every item not met, and whether fortkeep fixes it, it needs an admin step or you follow a
  lesson. It holds file names and paths from your Mac, so it is for you and people you trust, not for sharing.
- **A new optional control looks for secrets left in coding agents' transcripts** (BL-SE-10, NICE). When a command
  prints a `.env` file or a token, coding agents keep it in their session files for good. The check counts values
  that look like secrets in Claude Code's, Claude Desktop's and Codex's sessions, per folder and per kind, and never
  shows one. Its fix replaces them with `[REDACTED]` and, with your yes, does so again before each weekly review.
  Nothing it redacts is backed up, since a backup would keep the secrets, so it can't be undone; undo only turns the
  weekly redaction off. Revoke any secret it finds: it was readable until then. Once the weekly redaction or the
  update job's extra steps are turned on, BL-AI-03 asks that agents be denied edits to `~/.config/fortkeep`, as for
  the notify program.
- **New skill: `/investigate`.** When something looks odd, such as a process, app or launch item you don't recognise,
  a new item since your baseline, or a lower-confidence finding, the agent can now look closer, one step at a time,
  and tell you whether it looks expected, with the facts behind its verdict. It only reads: it never stops, removes
  or uploads anything, never opens a file's contents, and hides values in command lines unless they are clearly
  not secret.
- **New command: `fortkeep inspect`.** The same facts in the Terminal: a process, a file or app (signature, SHA-256,
  which app downloaded it and from where), a launch item, every program listening for connections, or what was
  installed lately.
- **An optional deeper agent guard.** `templates/deep-guard.py` runs beside the template guard for people who
  let agents run without asking: it reads the scripts a command runs or writes, follows more ways around the Safe
  Chain shims, keeps keychain and varlock secrets out of the agent's context, and protects git config, launch agents
  and your own files from a local list. See `docs/deep-guard.md`.

## 0.1.8

- **The repo scan no longer reads indented text in a string as hidden code.** A docs file that kept pretty-printed
  JSON as one long string was reported as "code hidden after a long run of spaces", an urgent false alarm.
- **Fewer MUSTs.** A MUST is now only a setting that directly blocks a common attack and that an ordinary developer
  has no reason to leave off. Eight controls moved to SHOULD: the password manager's browser extension, a separate
  development browser profile, DNS filtering, a protected SSH agent (a passphrase on every key stays MUST), a
  fine-grained GitHub token, Touch ID for sudo, removing remote-access tools, and having KnockKnock installed. Three
  moved to NICE: the scanner tools, `push.default simple`, and pnpm and yarn from corepack.
- **Remote Login passes when it takes SSH keys only.** If you reach your Mac over SSH, the sharing check no longer
  asks you to turn that off; it fails only while a password still gets you in.

## 0.1.7

- **The live-malware check knows the fake job-interview and fake-meeting families.** It now finds the files and start-up
  items of InvisibleFerret, the fake camera fix that fake interviewers ask for, OtterCookie's trojanized
  apps, the backdoors installed after deepfake Zoom calls, fake Zoom and OneDrive installers, and the trojanized
  Deep-Live-Cam face-swap app.
- **It also knows the 2025–2026 Mac stealers and npm worms:** AMOS's newer builds, Odyssey, AmnesiaStealer,
  CrashStealer, LawfulRAT, ClickLock, Phexia, XCSSET, ChillyHell, BlueNoroff's GhostCall, the Shai-Hulud and
  s1ngularity worms, and the malicious Rust crates. A start-up item that pipes decoded code into `osascript` now
  fails, and Apple-looking labels are counted whatever their capitals.
- **The repo scan finds invisible payloads and worm files.** Code hidden in invisible Unicode characters
  (GlassWorm), hidden text in agent instruction files such as `CLAUDE.md` and `SKILL.md`, the Shai-Hulud and
  Bitwarden CLI worm files, Xcode build phases that download and run code (XCSSET), and the SANDWORM_MODE, GlassWorm
  and malicious Rust packages in lockfiles.
- **New check: wallet apps keep their maker's signature (GD-RT-04).** Ledger Live, Trezor Suite, Exodus and
  Atomic Wallet must still pass Apple's strict signature check with a developer Team ID; stealers such as Odyssey
  and DigitStealer replace or patch them to steal your seed phrase.
- **No more matching against lists of attacker server addresses.** Those addresses get reassigned, so an old list
  starts failing innocent Macs. The live-malware check now looks only for what malware does and the files it
  leaves, which stay right without updates.
- **New check: no plaintext registry, git or Docker logins (BL-SE-09).** A literal token in `~/.npmrc` or
  `.yarnrc.yml`, stored git credentials or `credential.helper store`, a `.netrc` password, a Docker login left in
  `config.json`, a `.pypirc` password or a Cargo token. The npm worms read these first; only the file and key name are
  shown.
- **New check: the app running your agents has no Full Disk Access (BL-OS-10).** Agents, install scripts and
  MCP servers inherit the terminal's access, and stealers such as AmnesiaStealer need it to read your private data.
  The check reads one byte of protected files and names the app; the weekly run skips it.
- **New check: your agents' own configs run no hidden code (GD-AI-03).** MCP servers and hooks in Claude Code
  (every account), Claude Desktop, Cursor, Windsurf, Gemini, Kiro, Continue and Codex fail when they download or
  decode code and run it, or run it from a temp folder; an API base URL on a quick tunnel fails, other non-vendor
  endpoints are noted. Only file, server and setting names are shown.
- **New check: installed agent skills and plugins (GD-AI-04).** Skills and installed plugins are read in full for
  steps that download or decode code and run it (the ClawHavoc skills that installed a Mac stealer) and for
  instructions hidden in invisible characters. A finding asks you to review that skill; it isn't treated as proof
  the Mac is infected.

## 0.1.6

- **The agent guard also protects a second Claude account's settings.** If you run another account with
  `CLAUDE_CONFIG_DIR` set to a folder such as `~/.claude-work`, an agent could edit that folder's `settings.json`
  and turn its hooks off. Those files are now refused like the ones in `~/.claude`.

## 0.1.5

- **A repo sweep that didn't finish is run again**, instead of being reported for a week. After updating to 0.1.4,
  a Mac whose last sweep had run out of time kept showing "couldn't check" until the next weekly job.

## 0.1.4

- **The repo sweep finishes on a Mac with many repos.** It gets about two seconds per repo instead of a fixed 140
  seconds, up to 6 minutes when your agent runs it. `fortkeep check` typed in the Terminal app, and the weekly job,
  give every check three times as long, so the sweep can take up to 18 minutes. If the time still runs out, the
  result says how to finish: `fortkeep scan FOLDER`, or a Terminal run.

## 0.1.3

- **Your git hook now checks pushes.** The optional BL-RC-02 hook (installed by its fix) scans what you clone, pull,
  check out or rebase, and now also refuses a push that carries malware. `git push --no-verify` still skips it for
  one push.
- **`fortkeep ci-template`** prints a GitHub workflow that runs the same scan on every push and pull request of your
  repo, pinned to the release you run.
- **Indicators updated to November 2026**: newer PolinRider strains and their second stage, more C2 hosts and
  packages, and more places malware hides on a Mac.
- **Fixes:** after an update that changes the scanner, the repo sweep runs again instead of reusing last week's
  result. The README credits the open tools fortkeep checks for.

## 0.1.2

- **Fixes from the first real run:** checks that start an interactive zsh no longer time out when you run
  `fortkeep check` from Terminal. A repo's own payload-scan workflow that lists markers is a "look", not urgent.
- **Fixes from a security audit:** the repo scanner can't be made to skip a file by findings in other files; an
  approval can't be used twice or fail open; the agent can't pre-fill an approval answer, hide a command under a
  second field name, search outside its folder with brace patterns, or publish anything but the summary page; checks
  skip private folders they used to read; fix backups are readable only by you.

## 0.1.1

- **Security tools that stop a check** are named in the result, with a page on asking for a narrow exclusion
  (`docs/security-tools.md`) instead of excluding the whole fortkeep folder.
- **Fixes:** OpenCode's npm lockfile no longer counts as a local change; the installer no longer prints git 2.54's
  "is not a commit" warning.

## 0.1.0

The first public release.

- **What it checks.** A Mac against a practical baseline for developers: the macOS basics, protection against
  malicious npm and PyPI packages, poisoned repos and editor tasks, guards on AI coding agents, secrets lying
  around, runtime protection and browsers. A stricter gold layer and opt-in overlays sit on top. The controls are in
  `controls/`, with the reasoning in `controls/baseline-source.md`.
- **How.** Your coding agent (Claude Code, Codex or OpenCode) runs the read-only checks, explains each result in
  plain language, and fixes a gap only after you approve that one change, with a backup and an undo. `/posture` shows
  one score line, one table of what needs attention and a "what next" question; `/fix` goes one control at a time
  ("Fix 2 of 5") and shows each result as `✗ FAIL → ✓ PASS`. Teach mode adds a short lesson per control.
- **Trust.** Guard hooks limit what the agent may do in your session: only fortkeep's own scripts and files, no web
  tools, subagents or MCP tools, and never your private folders. Copies update only to releases a maintainer
  signed. Before a release, maintainers run a live eval that tries to talk a real agent past the guards
  (`ci/agent-eval/`). [docs/threat-model.md](docs/threat-model.md) says what that does and doesn't stop.
- **The `fortkeep` command.** Check the Mac from the Terminal without an agent (`fortkeep check`, with `--json`), read
  a control's lesson (`fortkeep explain`), scan a repo for signs it is poisoned before you open it (`fortkeep scan`, or
  `/scan` in your agent), start your agent in the right folder (`fortkeep agent`), make the posture summary, update,
  and uninstall once the fixes are undone. In a terminal, `fortkeep` alone opens an arrow-key menu, and
  `fortkeep check` shows colour, a symbol per status, a score bar and a progress line; piped, it prints plain text.
- **Install.** An installer you download and check before running, pinned to one release's tag and commit, and a
  Homebrew formula in the `b0dea/tap` tap that runs the same installer on first use. Both install to
  `~/.local/share/fortkeep`.
- **A skill on skills.sh.** A read-only `fortkeep` skill for any agent session: it runs the check, explains the
  results and hands every fix to `fortkeep agent`.

Known not to work yet:

- macOS only, and only the three agents above; with any other agent nothing is guarded.
- No fixing from the Terminal: fixes need your agent's question tool (or, in Codex, your typed answer).
- Not run yet on a wide range of Macs; how long a full run takes isn't measured.
- Releases before 1.0 may tighten controls and change commands.
- The limits listed in [docs/threat-model.md](docs/threat-model.md#known-limits).
