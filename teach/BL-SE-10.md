# BL-SE-10 · AI-agent transcripts hold no secrets in the clear

**Why:** Coding agents keep a plain-text transcript of every session, with everything a command printed. When a command shows a `.env` file, or an error message quotes a token, that secret stays in the transcript for good, readable by any program running as you. Stealers search exactly that kind of file.

**Real attack:** The Shai-Hulud worm (2025) searched the machines it reached for npm and GitHub tokens and cloud keys ([source](https://unit42.paloaltonetworks.com/npm-supply-chain-attack/)), and the malicious Nx packages of August 2025 had the victim's own Claude and Gemini command-line tools hunt for secrets, then uploaded what they found ([source](https://nx.dev/blog/s1ngularity-postmortem)). In February 2026 Hudson Rock reported an infostealer taking an AI agent's tokens, keys and memory files from its folder ([source](https://securityaffairs.com/188097/malware/hackers-steal-openclaw-configuration-in-emerging-ai-agent-threat.html)). A transcript that once showed a secret hands it to any such search.

**Check it yourself:** in the Terminal app, this counts transcript lines with a GitHub token in them, per file, and prints no line:

    grep -rcE 'gh[pousr]_[A-Za-z0-9]{36}' ~/.claude/projects ~/.codex/sessions | grep -v ':0$' | wc -l

The check counts two kinds of value. Tokens in a well-known format: GitHub, GitLab, AWS access key IDs, Slack, Anthropic, OpenAI, Stripe live keys, npm, SendGrid, DigitalOcean and Shopify. And the value in a line such as `API_KEY=…` or `password: …`, when the name holds API_KEY, SECRET, TOKEN, PASSWORD, PASSWD, _PAT or PRIVATE_KEY and the value looks generated: at least 16 characters, with an unbroken run of 12 or more letters and digits that has both, and not a URL, a path or a pagination token. Placeholders, already-redacted values and documentation examples don't count. It reads Claude Code's `projects` folder in each of its config folders, Claude Desktop's `local-agent-mode-sessions`, Codex's `sessions`, `archived_sessions` and `history.jsonl`, and OpenCode's `storage` folder. It can't read Codex's and OpenCode's SQLite databases (macOS's own `sqlite3` can't open them read-only while the agent uses them) or Codex's compressed sessions (`.zst`; macOS has no zstd), and says so in its note.

**How to fix:** first revoke each secret the check found and make a new one: it was readable in the transcript until now, and redaction can't change that. Then the fix redacts: it replaces each value with `[REDACTED]` in place, leaving the rest of the line as it was, and turns on weekly redaction, which the weekly security check (BL-AU-02) runs before each review. Good to know:
- Nothing is backed up, since a backup would keep the secrets. Redaction can't be undone; undo only turns weekly redaction off.
- A file a session is using, written to in the last 10 minutes or held open by a program, is left alone, as the agent may still be adding to it; the next run redacts it.
- When the weekly run redacts something, a banner tells you, so you can revoke what your agents saw.

Keeping secrets out of the agent's view in the first place is better still: `varlock run` (OV-VL-01) puts them in one command's environment and masks them in its output.

**What the agent is doing:** running `fixes/files/transcript-scrub.sh count`, which reads the transcript files above and reports, per transcript folder, how many values it found: never a value, a line or a file name. Reading several GB takes minutes, so the weekly job, or `fortkeep check` typed in the Terminal app, reads them all and other runs show that stored result with its age. A private folder is skipped.
