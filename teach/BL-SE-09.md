# BL-SE-09 · No plaintext registry, git or docker credentials

**Why:** Package-registry tokens, git passwords and Docker logins kept in plain files are the first thing an npm stealer reads. A stolen npm token lets it republish your packages; a stolen git password opens your repositories.

**Real attack:** The Bitwarden CLI hijack harvested `~/.npmrc` and `.git-credentials` along with cloud keys ([source](https://research.jfrog.com/post/bitwarden-cli-hijack/)), and the SANDWORM_MODE npm worm searched for `.npmrc` files and used the stolen npm tokens to republish the victim's packages ([source](https://endorlabs.com/learn/sandworm-mode-dissecting-a-multi-stage-npm-supply-chain-attack)). Git's own `store` helper keeps passwords unencrypted on disk ([source](https://git-scm.com/docs/git-credential-store)), and `docker login` writes base64 of the login into `config.json` unless a credential store is set ([source](https://docs.docker.com/reference/cli/docker/login/)).

**Check it yourself:** in the Terminal app, this prints only which files and keys hold a value, never the value:

    grep -nE '^[[:space:]]*(//[^=]*:)?(_authToken|_auth|_password)[[:space:]]*=' ~/.npmrc | cut -d= -f1
    ls -l ~/.git-credentials ~/.config/git/credentials
    git config --global --get-all credential.helper
    grep -c password ~/.netrc ~/.pypirc

The check looks at these files in your home folder: `.npmrc` (`_authToken`, `_auth`, `_password`), `.yarnrc.yml` (`npmAuthToken`, `npmAuthIdent`), `.git-credentials` and `.config/git/credentials`, `.netrc` (`password`), `.pypirc` (`password`), `.cargo/credentials.toml` and `.cargo/credentials` (`token`), and `.docker/config.json` (any `auth` entry left in it, even when a credential store is set; logging out and back in to that registry, or deleting the stale entry, clears it). It also reads git's global `credential.helper` and URL-scoped `credential.<url>.helper` settings, including included files, and fails when one is `store`. A value that is only an environment reference such as `${NPM_TOKEN}` is fine.

**How to fix:** by hand, one file at a time; fortkeep changes none of them.
- Git: run `git config --global credential.helper osxkeychain`, then delete `~/.git-credentials` (and the `store` line in `~/.gitconfig`). Your next push asks once and saves the login in the Keychain.
- Docker: install Docker Desktop, or `brew install docker-credential-helper`, set `"credsStore": "osxkeychain"` in `~/.docker/config.json`, run `docker logout` and log in again.
- npm, Yarn: replace the token with a reference, `//registry.npmjs.org/:_authToken=${NPM_TOKEN}`, and export `NPM_TOKEN` from your password manager's command line tool when you publish. Then revoke the old token on npmjs.com.
- pip, Cargo, netrc: remove the password or token and use an environment variable ([`TWINE_PASSWORD`](https://twine.readthedocs.io/en/stable/), [`CARGO_REGISTRY_TOKEN` or `CARGO_REGISTRIES_<name>_TOKEN`](https://doc.rust-lang.org/cargo/reference/config.html)) or a credential provider, or use the Keychain-backed tool for that service.
- Anything that sat in a plain file was readable by every program you ran, so revoke it and make a new one.

**What the agent is doing:** reading the files above and looking only for the key names, never printing a value; for Docker it counts logins. It asks git for `credential.helper` unless the Command Line Tools are missing (running git then would open Apple's install dialog). A file in a private folder is skipped, and one it can't read is named in the note.
