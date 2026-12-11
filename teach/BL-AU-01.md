# BL-AU-01 · A weekly update job runs

**Why:** Security tools and packages only help while they're current. A weekly job that upgrades your developer tools keeps that from depending on memory.

**Real attack:** US government agencies reported that in 2022 attackers exploited older, already-fixed software flaws more often than new ones, because many organisations hadn't installed the fixes. ([source](https://www.cisa.gov/news-events/cybersecurity-advisories/aa23-215a))

**Check it yourself:** `launchctl list | grep -i update` shows your job, and its log shows a recent run.

**How to fix:** The agent can install fortkeep's weekly update job (`fixes/macos/BL-AU-01.sh apply`). Every Monday at 09:00 it runs `brew update` and `brew upgrade`, updates nuclei's templates, and lists macOS updates without installing them. It never touches a project's own dependencies and never runs `sudo`: a tool that asks for your password gets no answer, so a Homebrew cask that needs it is named for you to upgrade in the Terminal app. A step that fails, or a formula still outdated afterwards, is named in a notification and here; pinned formulae are left alone. It logs to `~/Library/Logs/fortkeep-weekly-update.log`, and refuses to run, and notifies you, when this copy isn't exactly a signed release.

uv's tools and global npm packages are off by default: upgrading them runs the new versions' install scripts with nobody watching, the way most hijacked packages strike. To turn them on, type `echo uv npm > ~/.config/fortkeep/weekly-update-also` in the Terminal app (or name just one). The job then runs Safe Chain itself, with the package-age gate your login shell sets (`SAFE_CHAIN_MINIMUM_PACKAGE_AGE_HOURS`, at least 48 hours, as BL-SC-04 asks), and counts the step as failed, without running it, when that gate is missing or lower. `uv tool upgrade --all` keeps each tool within the versions it was installed with; `npm update -g` keeps each package within its major version.

Safe Chain itself isn't updated, as that would mean running a downloaded installer unattended: when a newer Safe Chain is out, repeat BL-SC-01's install steps with the new version and checksum. fortkeep's weekly security check (BL-AU-02) doesn't count here: it reports and never upgrades. If you prefer your own job, any weekly LaunchAgent whose script runs `brew upgrade` counts, and the fix leaves it as it is.

**What the agent is doing:** looking through your own LaunchAgents for a weekly job whose command or script runs `brew upgrade`, leaving out fortkeep's weekly security check, and checking that it's loaded. A job that runs fortkeep's update job, under any name, is judged by the record of its last run instead: it fails when that run is more than 15 days old or had failed steps, and its note names what was skipped.
