# ga-runner.sh

Install and start a self-hosted GitHub Actions runner for one repository on Linux with systemd.

The runner is verified by SHA-256.

## Requirements

Linux + systemd, x64, Bash, `sudo`, `curl`, `tar`, and `shasum`/`sha256sum`. 
Run as a normal user (the script calls `sudo` itself); needs ~1 GB free per runner in `$HOME`.

## Usage

```bash
./ga-runner.sh -url <repo-url> [-token <token>] [-name <runner-name>]
```

- `-url` (required): `https://github.com/owner/repo`, `git@github.com:owner/repo.git`, `ssh://git@github.com/owner/repo.git`, or `owner/repo`. GitHub Enterprise URLs also work.
- `-token`: registration token, needed only for a first install; if omitted the script prompts (input is echoed). Ignored once installed.
- `-name`: creates another runner/service for the same repo; omit for the default runner. Names start with a letter/digit and may contain letters, digits, `.`, `_`, `-`.
- `-h`: show usage.

Get a token: repo **Settings → Actions → Runners → New self-hosted runner**.

Examples:
```bash
./ga-runner.sh -url https://github.com/user_ex/proj_ex                          # install, prompts for token
./ga-runner.sh -url git@github.com:user_ex/proj_ex.git -token TOKEN             # install with token
./ga-runner.sh -url https://github.com/user_ex/proj_ex -name beta -token TOKEN
./ga-runner.sh -url https://github.com/user_ex/proj_ex -name beta               # later: ensure it runs
```

## What it does

1. Creates `~/ga-runner` and installs into `~/ga-runner/<owner>-<repo>`
2. Downloads the runner if needed and verifies its SHA-256 checksum
3. Configures the runner
4. Creates a service for the runner
5. Starts the service if inactive and prints its status
6. Records the `url <-> service name` mapping into `~/ga-runner/repos.txt`.

On later runs, it starts the mapped service if needed.

## Mapping file

```text
# url	service	[runner-name]
https://github.com/acme/widgets	actions.runner.acme-widgets.debian.service
https://github.com/acme/widgets	actions.runner.acme-widgets.beta.service	beta
```

An entry without the third column is the default runner. 

## Removing a runner

To remove a runner: `sudo ./svc.sh uninstall` and `./config.sh remove --token <REMOVE_TOKEN>` in its directory, then delete the directory and mapping line.

## Limits

- Runner version is pinned to 2.338.2/x64; 
- There is no auto-update or uninstall flag
- Only Linux/systemd is supported.
