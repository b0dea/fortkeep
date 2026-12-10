# BL-OS-06 · Sharing services off, Remote Login off or keys-only

**Why:** Each sharing service listens for connections from the network. Services you don't use are doors left unlocked. Remote Login (SSH) is the one many developers do use, to reach their Mac from a phone or another computer: it passes when it takes SSH keys only, since a password can be guessed or phished and a key can't.

**Real attack:** In August 2026 attackers broke into Macs whose Screen Sharing port was reachable from the internet, using a flaw (CVE-2026-65400) that let them in without a password, and planted a crypto miner; Apple's fix shipped on 6 August. ([source](https://thehackernews.com/2026/08/apple-macos-screen-sharing-flaw.html))

**Check it yourself:** System Settings → General → Sharing: everything off unless you use it this week. General → AirDrop & Handoff: AirPlay Receiver off. For Remote Login: `sshd -G | grep -i -E 'passwordauthentication|kbdinteractiveauthentication'` should print `no` for both.

**How to fix:** switch those off in the same panels. Nothing breaks: you can turn one back on the day you need it. To keep Remote Login, make it keys-only: put your public key in `~/.ssh/authorized_keys`, then type in the Terminal app `printf 'PasswordAuthentication no\nKbdInteractiveAuthentication no\n' | sudo tee /etc/ssh/sshd_config.d/010-keys-only.conf`, and test a new connection before closing the one you have. Reach it over a VPN or tailnet, not a port opened on your router.

**What the agent is doing:** listing which network ports are open (not what's sent over them) and reading the AirPlay Receiver setting and, when Remote Login is on, the SSH server's sign-in settings (`sshd -G`).
