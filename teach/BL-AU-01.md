# BL-AU-01 · A weekly update job runs

**Why:** Security tools and packages only help while they're current. A weekly job that upgrades your developer tools keeps that from depending on memory.

**Real attack:** US government agencies reported that in 2022 attackers exploited older, already-fixed software flaws more often than new ones, because many organisations hadn't installed the fixes. ([source](https://www.cisa.gov/news-events/cybersecurity-advisories/aa23-215a))

**Check it yourself:** `launchctl list | grep -i update` shows your job, and its log shows a recent run.

**How to fix:** The agent can install fortkeep's weekly update job (`fixes/macos/BL-AU-01.sh apply`). Every Monday at 09:00 it runs `brew update` and `brew upgrade`, upgrades your uv tools and global npm packages (each within its major version) only through Safe Chain's shims, so they pass its malware and package-age checks, updates nuclei's templates, and lists macOS updates without installing them. It never touches a project's own dependencies, and it doesn't update Safe Chain itself, since that would mean running a downloaded installer unattended: when a newer Safe Chain is out, repeat BL-SC-01's install steps with the new version and checksum. A step that fails, or a Homebrew package still outdated afterwards (often one that needs your admin password), is named in a notification and here; pinned formulae are left alone. It logs to `~/Library/Logs/fortkeep-weekly-update.log`. It runs this repo's own scripts, so it refuses to run, and notifies you, when this copy isn't exactly a signed release. fortkeep's weekly security check (BL-AU-02) doesn't count here: it reports and never upgrades. If you prefer your own job, any weekly LaunchAgent whose script runs `brew upgrade` counts, and the fix leaves it as it is.

**What the agent is doing:** looking through your own LaunchAgents for a weekly job whose command or script runs `brew upgrade`, leaving out fortkeep's weekly security check, and checking that it's loaded. For fortkeep's own update job it also reads the record of its last run, and fails when that run is more than 15 days old or had failed steps.
