# The deep agent guard

`templates/deep-guard.py` is an optional second guard for people who let coding agents run without asking. It
runs before every command and file edit, like the template guard (`templates/agent-guard.sh`, BL-AI-02), and keeps
that guard: install it beside it, not instead of it. Like any guard, it is pattern matching, not a sandbox.

## What it adds

- **It reads what a command runs.** Scripts the command runs, sources or writes (shell, Python, Node, Makefile
  recipes, `package.json` scripts, git hooks and other files that run on their own) are checked with the same rules,
  so writing the bypass to a file first doesn't get it through.
- **It reads what a command sends to another terminal.** tmux, `script`, Herdr (`hc`, `herdr-app do`) and Moshi
  (`moshi-hook chief`) can run a command in another terminal or type one into it. That text is checked with the same
  rules, and the call is refused when the text can't be read: an attached terminal, a pasted clipboard, keys that
  recall or edit a line. A file written through `hc file` counts as a write to that file.
- **It follows the ways around the shims** that a simple pattern misses: a package manager in a variable, a loop,
  an argv list inside code, a brace list, a stand-in written into a folder on your PATH, or a PATH that hides the
  shims.
- **It keeps secrets out of the agent's context.** A secret read from the keychain or varlock may go into a header,
  a login or request data, but not into anything that prints it, directly or through a variable.
- **It protects more of your setup:** git config and hooks, launch agents and login items, `~/.ssh`, other agents'
  user settings, and the files you add to its local list.

## Who it is for

You, if you let an agent run commands without approving each one. If you approve every command, the template guard
is enough.

## Install it

It needs `/usr/bin/python3`, which comes with Apple's Command Line Tools: type `xcode-select --install` in the
Terminal app if `/usr/bin/python3 --version` asks for them. The agent never runs these steps for you; type them
yourself in the Terminal app, from the fortkeep folder.

**For your user only:**

```sh
install -m 755 templates/deep-guard.py ~/.claude/hooks/deep-guard.py
```

Then add this to `hooks.PreToolUse` in `~/.claude/settings.json`, with the matcher `Bash|Write|Edit|MultiEdit|NotebookEdit`:

```json
{"type": "command", "command": "/usr/bin/python3 -I ~/.claude/hooks/deep-guard.py", "timeout": 30}
```

**The root-owned copy an agent can't change** (this needs your admin password):

```sh
sudo install -o root -g wheel -m 755 templates/deep-guard.py /usr/local/lib/safe-chain-agent/deep-guard.py
sudo -k
```

and in `/Library/Application Support/ClaudeCode/managed-settings.json` (see BL-AI-04), the hook entry:

```json
{"type": "command", "command": "/usr/bin/python3 -I /usr/local/lib/safe-chain-agent/deep-guard.py", "timeout": 30, "onFailure": "block"}
```

The same command works as a Codex hook for its shell commands and `apply_patch`: the guard reads the tool name from
the hook input and picks the right check.

## Your own files: the local list

To protect your own scripts and launch jobs, copy `templates/guard.local.example` and edit it. The guard reads
`/usr/local/lib/safe-chain-agent/protect.local` (use this one, root-owned, so an agent can't change it) and
`~/.config/fortkeep/guard.local`. Each line is a path or glob starting with `/` or `~/`, or `label` and a launchd
label prefix with at least two dots. A line it can't read makes it refuse every command, with the line number, until
you fix it.

A third kind of line, `ask` and a path or glob, lets an agent change a protected file with your approval. When
Claude Code's Write, Edit, MultiEdit or NotebookEdit tool changes such a file, and being protected is the only thing
wrong with the edit, Claude Code shows you the edit and waits for your yes or no instead of refusing it. That
happens in Claude Code's default permission mode only: in a mode that skips prompts (accept edits, auto, bypass)
the question might never reach you, so the edit stays refused, and you either switch mode (shift+tab) or use
`fortkeep change`. Shell commands that write the file, Codex, and a call that also touches another protected file
are still refused. An
`ask` line doesn't protect a file by itself, and it can't name the guard, its lists, the managed settings,
`~/.config/fortkeep`, a shell startup file, `~/.ssh` or LaunchAgents: a list that tries is refused. It is meant
for agent settings such as `~/.claude/settings.json`. If your managed settings deny edits to those files, change
that rule to an ask rule, `"permissions": {"ask": ["Edit(~/.claude/settings.json)"]}`, or the deny still wins.

## Why was something blocked?

The agent shows the guard's reason, which starts with `agent-guard (Safe Chain): blocked — this command …` and says
what to do instead. To see the reason for a command yourself:

```sh
/usr/bin/python3 -I templates/deep-guard.py --check 'the command'
```

If the command is something you meant to do, run it yourself in the Terminal app.

## What it doesn't do

- It judges one tool call at a time, as text. Code it can't read, or code that builds a command at run time in ways
  it doesn't follow, can still do what it looks for. A check longer than 6 seconds is refused.
- Code that runs later, through imports, test runners, git hooks or plugins, is judged when it is written, not when
  it runs. Files that arrive through `git pull`, a patch, an archive or a download are read only when a command runs
  them in the same call. A file with no script extension or `#!` line is read only when run. A file it let through
  because it couldn't read the content can later be edited into a harmful one.
- A file written by Python, JavaScript or Perl code counts as unknown: a command that edits a script with code and
  then runs it is refused, even when the edit is harmless.
- It doesn't follow Python imports, argument unpacking or implicit string concatenation, or a protected path or
  package-manager name that Python or Node code builds from pieces or keeps in a variable. `php file.php`,
  `make -f /dev/stdin` and `gdb -x file` aren't read.
- A secret used as a header, login, request data, URL user part, identity file or environment variable is allowed
  to any host: it can't tell a good host from a bad one. `varlock load --agent` output written to a file and read,
  and `security dump-keychain`, aren't treated as printing secrets.
- `git commit --no-verify` isn't refused; it skips a repo's hooks, not the global scan on clone and pull.
  `git config --unset` is allowed. With HOME changed, git inside `bash -c`, `git worktree add` and
  `git submodule update` still run without the global hooks. `git -C <home folder> checkout` isn't refused.
- Project-level agent settings, `CLAUDE.md` and `AGENTS.md` (in projects and in your home folder), skills, commands,
  agents and plugin folders aren't protected, so agents can edit them when you ask. Neither are memory in a second
  account's folder, other agents' user config such as Gemini's or Windsurf's, `~/.ssh/config.d`, start-up files
  your shell doesn't source with a plain `source` line, or Safe Chain's project config (`.aikido`, `.safe-chain.json`).
- A command run in a terminal window is outside the guard. `open` of a `.command` file, `open -a` a terminal app
  with a file, and AppleScript's `do script` are refused; the same thing done from inside Python or Node code, or by
  typing keys through System Events, isn't seen.
- `at`, a login hook, JavaScript login items, `sfltool`, zsh autoload folders, `exec -c`, `pax -r` into your home
  folder and `docker compose run -v` with your home folder aren't refused. `~/.local/bin` is trusted on your PATH;
  writing a package-manager stand-in into it is refused.
- `sed`'s `e` command, `LESSOPEN` and `BROWSER` aren't read. Commands sent over ssh are judged only when they go to
  this Mac as `localhost`, a loopback address or the host name macOS reports; any other name counts as a remote host.
