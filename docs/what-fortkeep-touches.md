# What fortkeep touches

Everything fortkeep reads, writes and sends over the network, and what a run may ask of macOS. It is for anyone
deciding whether to run it, and for anyone removing it.

## What it reads

The checks only read. Each lesson's "What the agent is doing" line (`teach/<ID>.md`) says exactly what its check
looks at. In short:

- **macOS settings:** FileVault, firewall, Gatekeeper, System Integrity Protection, software update preferences,
  sharing services (and the SSH server's sign-in settings when Remote Login is on), screen lock, `/etc/pam.d/sudo_local`, launchd's user PATH, and the DNS servers in use.
- **Installed apps and running programs:** names and versions of security tools (`/Applications`,
  `~/Applications`), the system extensions list, and the running processes' names, terminals, ages and working
  folders. GD-RT-03 also reads the process list's command lines only to
  recognise a hidden node or python loader or a reverse SSH tunnel, never reporting them. It reads the start-up files
  of VS Code, Cursor, Antigravity, GitHub Desktop and Discord that malware patches, and your global git hooks.
  GD-RT-04 runs `codesign` on any Ledger, Trezor, Exodus or Atomic Wallet app in `/Applications` and
  `~/Applications`; it reads their signatures only.
  Of the open apps' environment, only `PATH` is read.
- **Your start-up and tool configuration:** shell start-up files (`~/.zshrc`, `~/.zprofile`, `~/.zshenv`,
  `~/.zlogin`, `~/.bashrc`, `~/.bash_profile`, `~/.profile`), `~/.gitconfig` and its hooks, the npm, Yarn, pnpm,
  Bun, pip and uv config files, Safe Chain's files in `~/.safe-chain` (and its older `~/.aikido/config.json`),
  `~/.ssh/config`, and the key files in `~/.ssh`, which
  `ssh-keygen` tries to open with an empty passphrase to see whether each has one; no key is printed or kept.
- **Stored logins:** BL-SE-09 looks in `~/.npmrc`, `~/.yarnrc.yml`, `~/.pypirc`, `~/.netrc`, `~/.cargo/credentials*`,
  `~/.git-credentials`, git's `credentials` file and `~/.docker/config.json` for a stored token or password, and
  asks git for its global `credential.helper`. It reports the file and key name only; no value is printed or kept.
- **Agent transcripts:** BL-SE-10 reads only the files that are transcripts: in each Claude Code config folder,
  `history.jsonl` and, in `projects`, the session files (`<project>/<session id>.jsonl`), subagent sessions (`<session id>/subagents/agent-*.jsonl`)
  and saved tool output (`<session id>/tool-results/*.txt`); the same inside each Claude Desktop local agent mode
  session (`local-agent-mode-sessions/*/*/local_*/.claude/projects`); and Codex's `sessions/**/rollout-*.jsonl`,
  `archived_sessions/rollout-*.jsonl` and `history.jsonl`. Settings, plugins, task lists and your own files beside them
  are never opened. It counts values that look like secrets, per folder and per kind. No value, line or file name is
  printed or kept. Applying its fix also asks `lsof` whether a program has a transcript open.
- **Coding agents' settings:** Claude Code (`~/.claude`, `~/.claude.json`'s MCP servers, the managed settings in
  `/Library/Application Support/ClaudeCode`), Codex (`~/.codex`, `/etc/codex/requirements.toml`), OpenCode, Zed,
  Cursor and the VS Code family's settings. The guards are sent test commands; nothing they would run is run.
  GD-AI-03 also reads the MCP servers, hooks and API base URLs in Claude Desktop, Cursor, Windsurf, Gemini CLI, Kiro
  and Continue's config files and in each `~/.claude-<name>` folder a second Claude account uses, and reports only
  file, server and setting names.
  GD-AI-04 reads the markdown, script and hook or MCP config files of installed agent skills (`~/.agents/skills`, each
  Claude Code config folder's `skills`, `~/.codex/skills`, `~/.openclaw/skills`, `~/.cursor/skills`) and of Claude
  Code's installed plugins (`plugins/cache`), and the first two bytes of every other file there to spot a script
  (`#!`), reporting a file and line number, never the line.
- **Full Disk Access (BL-OS-10):** the first byte of Safari's bookmarks and a listing of the `~/Library/Mail` and
  `~/Library/Messages` folders, only to learn whether the app running the check can open them. Nothing is kept or shown.
- **Browsers:** each Chrome-family and Firefox profile's settings file, its extension list, and the number of
  passwords saved in it (a count; no password is opened).
- **Folders that may hold leaked keys or cloned repos:** the top of your home folder, and `~/Desktop`,
  `~/Documents` and `~/Downloads` (BL-SE-03, GD-RC-01), plus your code folders (GD-RC-01 lists them).
- **The optional deep guard** (`templates/deep-guard.py`, if you install it) reads its two local list files,
  `/usr/local/lib/safe-chain-agent/protect.local` and `~/.config/fortkeep/guard.local`, and the files a command it
  checks would run. It changes nothing.
- **A folder you ask about:** `/scan` and `fortkeep scan` read the git repos in the one folder you name: their
  files (tracked or not, except node_modules), git hooks and commit history. Nothing from them runs.
- **One thing you ask about:** `/investigate` and `fortkeep inspect` read facts about one process (its command line,
  with values hidden unless they are clearly not secret, its parents, folder, connections, and the signature of its
  program file when it is one of your own processes), one file or app (its type, size, owner, dates, signature,
  quarantine mark and recorded download origin, and the SHA-256 of a program, script, installer or archive; never its
  contents), one launch item (its plist's program, arguments and schedule, the names of its environment variables but
  not their values, and launchd's state for it), the programs listening for connections, and what was added lately
  (launch items, privileged helpers, apps and `/Library/Receipts/InstallHistory.plist`). A path in a private folder,
  in the fix backups, or one of fortkeep's own files the agent may not read (the private list, the approval tokens,
  `.git`) is refused. A file kept in iCloud or another cloud and not downloaded is left unread, so nothing is
  downloaded.
- **fortkeep's own state:** everything listed under "What it writes" below.

Folders in `private-paths` are never read, listed or searched, by the checks or by the agent. When one is skipped,
the result says only "a private folder was excluded".

## What it writes

The installer (`install.sh`, or Homebrew's `fortkeep` on first run) puts the fortkeep folder at
`~/.local/share/fortkeep`, links `~/.local/bin/fortkeep` to its command when `~/.local/bin` exists, and records the
release it installed under `~/.config/fortkeep/`. A review (`checks/run.sh`) writes only inside fortkeep's own folders:

| Where | What |
|---|---|
| `reports/` in the fortkeep folder | settings (`config.json`), each run's `results.json`, the `latest` link, the posture summary and detailed report (Markdown, web page and PDF), the KnockKnock scan, `weekly-last`, and `change-log.md` with every change a fix made |
| `reports/.approvals/` | the agent hooks' record of each `Apply`, `Undo` or `Accept` answer; never touched by hand |
| `accepted.json` and `private-paths` in the fortkeep folder | your accepted decisions and your private folders |
| `~/.config/fortkeep/` | accepted baselines (`baseline/`), the repo sweep's last result, each check's last answer (`last-answers.json`, for the weekly job), the weekly update job's last run and the steps you turned on for it (`weekly-update-also`, which only you write), the transcript scan's last result and your choice of weekly transcript redaction (`transcript-scrub-weekly`), and which signed release this Mac last ran and trusts |
| `~/.local/state/fortkeep/backups/` | a copy of each file a fix changed, so it can be undone |

`fortkeep change` writes only the file you name, after you type apply, and first keeps its old version in
`~/.local/state/fortkeep/backups/change/`. For a file only an administrator can change, it keeps the version you
checked in `~/.config/fortkeep/change/` and prints the `sudo` command for you to type.

The PDF of the posture summary or report is printed by Google Chrome, when it is in `/Applications` or
`~/Applications`: the one browser fortkeep has seen print this way. It starts headless (no window), for at most a
minute, with a throwaway profile in a temporary folder that is deleted afterwards, so your own profile, extensions and
sign-ins are never opened. Without Chrome, or when an agent's sandbox stops it, no PDF is made and it says how to get
one: run `fortkeep summary` in the Terminal app, or open the page in any browser and choose File → Print → Save as
PDF.

A fix writes only after you answer `Apply <ID>`, and logs what it did in `reports/change-log.md` with its undo:

| Fix | What it writes |
|---|---|
| BL-SC-02 | `~/.config/fortkeep/path-front.sh`, and one marked line in `~/.zshenv`, `~/.zshrc`, `~/.zlogin` and your bash start-up files |
| BL-RC-01 | `"task.allowAutomaticTasks": "off"` in each VS Code-family editor's `settings.json` |
| BL-RC-02 | the scan hook at `~/.local/bin/git-scan-new-files`, hook entries in `~/.gitconfig`; the hook logs to `~/.local/var/log/git-scan.log`. Before a push it copies the files the push sends, from the commits, into a temporary folder it deletes when done |
| BL-SE-06 | a gitleaks pre-commit hook entry in `~/.gitconfig` |
| BL-AU-02 | the weekly LaunchAgent `~/Library/LaunchAgents/io.github.b0dea.fortkeep.weekly.plist`, logging to `~/Library/Logs/fortkeep-weekly.log` |
| BL-AU-01 | the weekly update LaunchAgent `~/Library/LaunchAgents/io.github.b0dea.fortkeep.weekly-update.plist`, logging to `~/Library/Logs/fortkeep-weekly-update.log`; each run records how it went in `~/.config/fortkeep/weekly-update.json`, which undo removes. The job itself never runs `sudo`; with `casks` turned on, an app's installer may ask for Touch ID or a password. What it upgraded stays upgraded after undo |
| BL-SE-10 | each transcript file that holds a secret, rewritten in place (through a temporary file beside it) with the value replaced by `[REDACTED]` (no backup: it would keep the secrets, so this can't be undone), and `~/.config/fortkeep/transcript-scrub-weekly`, which makes the weekly check redact new ones; undo removes only that file |

An update (`fortkeep update`) keeps two of those copies current: `~/.local/bin/git-scan-new-files` and
`~/.config/fortkeep/path-front.sh` are replaced with the new release's copy when they are still exactly as the fix left
them. A copy you edited is left alone; for the scanner, BL-RC-02 then says it is out of date.

Admin changes are typed by you in the Terminal app, never by the agent. The lessons give them: for example the
root-owned agent guard in `/usr/local/lib/safe-chain-agent/`, Claude Code's managed settings, Codex's
`/etc/codex/requirements.toml`, `/etc/pam.d/sudo_local`, launchd's user PATH, the firewall and Gatekeeper.

## Removing fortkeep

`fortkeep uninstall` does it in order, and never runs `sudo` or deletes the fortkeep folder itself:

1. It refuses while a fix that installed something is still applied: the scan hook, the gitleaks hook, the Safe
   Chain start-up lines or a weekly job. Undo each in your agent first (`fortkeep agent`, then ask it to undo the
   fix and answer `Undo <ID>`), so the backup puts your files back. The editor setting from BL-RC-01 may stay: it
   works without fortkeep. So may BL-SE-10: what it redacted stays redacted, and its weekly redaction ends with the
   weekly job and goes with `~/.config/fortkeep`.
2. It prints the admin changes below. They don't need fortkeep and keep protecting the Mac without it. To remove
   them anyway, type them yourself in the Terminal app, and only those you made from a fortkeep lesson, not ones your
   organisation installed:

   <!-- fortkeep-uninstall-admin:start -->
   ```sh
   sudo rm -f /usr/local/lib/safe-chain-agent/agent-guard.sh "/Library/Application Support/ClaudeCode/managed-settings.json"
   sudo rm -f /etc/codex/requirements.toml
   sudo launchctl config user path "/usr/bin:/bin:/usr/sbin:/sbin"   # then restart the Mac
   sudo -k
   ```
   <!-- fortkeep-uninstall-admin:end -->

3. After you answer `yes`, it removes `~/.local/state/fortkeep` (fix backups), `~/.config/fortkeep` (baselines,
   release records and your notify program, if you set one up) and the `~/.local/bin/fortkeep` link the installer made.
4. You delete the fortkeep folder yourself (by default `~/.local/share/fortkeep`), and run `brew uninstall fortkeep` if
   you installed it with Homebrew. The logs `~/.local/var/log/git-scan.log`, `~/Library/Logs/fortkeep-weekly.log` and
   `~/Library/Logs/fortkeep-weekly-update.log` are yours to keep or delete.

## What it sends over the network

Checks are meant not to use the network, so a run says nothing about you to anyone. These are the exceptions:

- **BL-BR-06 (DNS filtering):** when the DNS servers aren't on its list of known filtering services, one DNS
  lookup of `malware.testcategory.com`, Cloudflare's published malware test name; only if that gets no answer at
  all, one lookup of `example.com` to tell a block from no network.
- **BL-SC-01 (Safe Chain installed):** runs Safe Chain's own `safe-chain-verify`, then asks npm, through Safe
  Chain, for Safe Chain's harmless test package in an empty temporary folder. That reaches the npm registry and
  Safe Chain's malware feed, as any install through Safe Chain does.
- **OV-TP-02 (only with the TLS-proxy set-up):** runs `safe-chain-verify` from a non-interactive shell, to see
  that it finishes behind your employer's proxy.
- **The installer:** clones fortkeep from GitHub (Homebrew also downloads the release's source archive).
- **`checks/update.sh` (`fortkeep update`):** fetches the release tags from fortkeep's git remote, only when you run
  it.
- **The PDF of the summary or report:** sends nothing. The page refers to nothing outside itself, and the browser
  still tries to reach its own servers, but every host name and address it looks up is set to fail, so nothing leaves.
- **`fortkeep ci-template`:** sends nothing; it prints a GitHub workflow. Once you add that to a repo, it runs on
  GitHub's machines, which fetch your repo and this fortkeep release from GitHub to scan it.
- **The weekly check (`checks/weekly.sh`):** `brew update`, then `brew vulns`, which use Homebrew's own servers. With
  BL-SE-10's weekly redaction on, it first redacts secrets in agent transcripts; that uses no network.
  When KnockKnock is installed, its scan runs with VirusTotal turned off (`-skipVT`). If you set up a notify program
  (`~/.config/fortkeep/notify`, see `docs/notify.md`), the weekly check hands it the controls that fail, as text; where
  that goes is up to your program.
- **The weekly update job (`checks/weekly-update.sh`, only once you install it):** `brew update` and
  `brew upgrade --formula` (and `--cask`, if you turn casks on) reach Homebrew's servers and the sites its formulae and
  casks download from; `nuclei -update-templates` fetches templates from the nuclei project, and nuclei may also check
  its project for a newer engine, which the job doesn't install; `softwareupdate -l` asks Apple's update servers. Only
  if you turn them on, `uv tool upgrade --all` and `npm update -g` reach the Python and npm registries and Safe Chain's
  malware feed, through Safe Chain. Each tool sends what it always sends when you run it; fortkeep adds nothing.

fortkeep itself sends nothing else: no telemetry, no results, no file contents.

## macOS privacy prompts

The first run may make macOS ask whether your terminal or agent app may open the **Desktop**, **Documents** and
**Downloads** folders. BL-SE-03 looks there for leaked key files, and GD-RC-01 for cloned repos. Allowing it lets
those checks finish. If you decline, they report ERROR for that folder, and nothing else changes. You can change
your answer later in System Settings → Privacy & Security → Files and Folders.

The weekly job runs in the background, where macOS gives it no such prompt and keeps it out of those three folders and
of the browsers' data, whatever your terminal may read. For the checks that need them (the four browser profile
checks and BL-SE-03), the weekly job keeps the answer of the last review that could read them in full, with its date,
for 35 days or until an update changes the check; after that it reports ERROR and asks you to type `fortkeep check`
in the Terminal app. Its repo sweep covers the code folders it can read and names the ones macOS kept it out of (Desktop,
Downloads, Documents) as not looked in; the next review sweeps them too: one your agent runs looks four folders deep
there, `fortkeep check` in the Terminal app eleven.

## How long a run takes

Not measured on a reference Mac yet. The checks run one after another, each stopped at its own time limit (the
`timeout` of each control in `controls/controls.json`, or the default in `checks/run.sh`), and the run prints one
progress line per check. Expect minutes rather than seconds. The slowest check, the repo sweep (GD-RC-01), runs in
the weekly check; other reviews show its stored result. So does the transcript scan (BL-SE-10), which reads several
GB of transcripts on a Mac whose agents see heavy use.

## "Stopped from outside"

A result that says "Something outside fortkeep stopped this check" means another program ended the check before it
could answer. It is usually a security tool (antivirus or endpoint protection) mistaking a read-only check for
malware. It is not a sign that the Mac is unsafe, and that check simply has no answer this time.

What to do, and what not to ask for, is in [When a security tool stops a check](security-tools.md): an exclusion for
that one check, never for the fortkeep folder, and never turning the security tool off.
