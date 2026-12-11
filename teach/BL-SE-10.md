# BL-SE-10 · AI-agent transcripts hold no secrets in the clear

**Why:** Coding agents keep a plain-text transcript of every session, with everything a command printed. When a command shows a `.env` file, or an error message quotes a token, that secret stays in the transcript for good, readable by any program running as you. Stealers search exactly that kind of file.

**Real attack:** The Shai-Hulud worm (2025) searched the machines it reached for npm and GitHub tokens and cloud keys ([source](https://unit42.paloaltonetworks.com/npm-supply-chain-attack/)), and the malicious Nx packages of August 2025 had the victim's own Claude and Gemini command-line tools hunt for secrets, then uploaded what they found ([source](https://nx.dev/blog/s1ngularity-postmortem)). In February 2026 Hudson Rock reported an infostealer taking an AI agent's tokens, keys and memory files from its folder ([source](https://securityaffairs.com/188097/malware/hackers-steal-openclaw-configuration-in-emerging-ai-agent-threat.html)). A transcript that once showed a secret hands it to any such search.

**Check it yourself:** in the Terminal app, this counts the transcript files with a GitHub token in them, and prints no line:

    grep -rcE --include='*.jsonl' 'gh[pousr]_[A-Za-z0-9]{36}' ~/.claude/projects ~/.codex/sessions | grep -v ':0$' | wc -l

What the check reads, and nothing else beside it: in each Claude Code config folder, `history.jsonl` (every prompt you typed or pasted) and, in `projects`, the session files, subagent sessions and saved tool output; the same inside each Claude Desktop local agent mode session (its own `.claude/projects`); and Codex's `rollout-*.jsonl` sessions, archived sessions and `history.jsonl`. Settings, plugins, task lists and your own output files next to them are never opened, nor are Claude Code's `paste-cache/` and `file-history/`. The weekly job finds the config folders your agents use from `CLAUDE_CONFIG_DIR` and `CODEX_HOME` as your login shell (`~/.zshenv`, `~/.zprofile`, `~/.zlogin`) and an interactive shell (`~/.zshenv`, `~/.zshrc`) set them.

What it counts, by kind, never showing one:
- Tokens in a well-known format: GitHub, GitLab, AWS access key IDs, Slack, Anthropic, OpenAI, Stripe live keys, npm, SendGrid, DigitalOcean and Shopify.
- The body of a PEM private key written on one line, as JSON writes it.
- The token in an `Authorization: Bearer …` header.
- The value in a line such as `API_KEY=…` or `password: …`, when the name holds API_KEY, SECRET, TOKEN, PASSWORD, PASSWD, _PAT or PRIVATE_KEY and the value looks generated: at least 16 characters, with an unbroken run of 12 or more letters and digits that has both. Not counted, as redaction is for good and these are often public: names that describe a secret (`TOKEN_ID`, `secret_hash`, `token_url`, `secret_sha256`), pagination and form tokens (`page_token`, `csrf_token`), URLs, paths, UUIDs, 40-hex git commit ids, `0x` addresses, and keys public by design (`AIza…`, `pk.…`). Placeholders, already-redacted values and documentation examples don't count either.

Not looked for: passwords inside URLs (`scheme://user:password@host`), `"password": "…"` pairs in JSON, `--password` on a command line, a value of exactly 40 hex digits (it looks like a git commit id), private keys spread over several lines of saved tool output or in the old encrypted format with header lines, and values inside JSON nested more than three levels deep. Not read: the SQLite databases Codex and OpenCode keep (macOS's `sqlite3` can open them, but rewriting an app's own database in place, with no backup, isn't safe) and Codex's compressed sessions (`.zst`; macOS has no zstd). The note says so; with nothing readable, the result is NA, not PASS.

**How to fix:** first revoke each secret the check found and make a new one: it was readable in the transcript until now, and redaction can't change that. The check names how many of each kind it found, so you know which keys to look at. Then the fix redacts: it replaces each value with `[REDACTED]` in place, leaving the rest of the line as it was, and turns on weekly redaction, which the weekly security check (BL-AU-02) runs before each review. Good to know:
- Nothing is backed up, since a backup would keep the secrets. Redaction can't be undone; undo only turns weekly redaction off.
- Copies made before, in Time Machine or a sync service, still hold the old values. BL-SE-08 keeps transcripts out of Time Machine.
- A session whose text was redacted may not resume in its agent as it was.
- A file a session may be using is left alone: written to in the last 10 minutes, open in a program, or changed while it was rewritten. So is a file with other hard links, which would keep the secrets, or one that isn't yours. The next run tries again. Your prompt history is one file that every session writes to, so it is redacted only when no session has had a prompt for 10 minutes: run the fix when your agents are idle.
- The fix stops after about a minute and a half, as an agent's command must finish within two; it says how many files it didn't reach. Run it again, or let the weekly job go on.
- When the weekly run redacts something, a banner tells you how many of each kind, so you can revoke them.

Keeping secrets out of the agent's view in the first place is better still: `varlock run` (OV-VL-01) puts them in one command's environment and masks them in its output.

**What the agent is doing:** running `fixes/files/transcript-scrub.sh count`, which reads the transcript files above and reports, per transcript folder and per kind, how many values it found: never a value, a line or a file name. Reading several GB takes minutes, so the weekly job reads them all and other runs show that stored result with its age, for the same folders only; a run with nothing stored reads them itself, and `fortkeep check` typed in the Terminal app gets three times as long. A private folder is skipped.
