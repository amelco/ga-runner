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

To get a token: repo **Settings → Actions → Runners → New self-hosted runner**.

Execute `./ga-runner --help` to more details:

```
Usage: ga-runner.sh -url <repository-url> [-token <registration-token>] [-name <runner-name>]

  -url URL     GitHub repository URL (mandatory).
               https://github.com/owner/repo, git@github.com:owner/repo.git
               and owner/repo are accepted.

  -token TOKEN Runner registration token. Mandatory only when the runner is
               not installed yet; if omitted, the script prompts for it.
               Prefer the prompt: a token passed on the command line is
               visible in the process list while the script runs.

  -name NAME   Runner name, used to add another runner/service for the same
               repository. Omit it for the default runner. Names must start
               with a letter or digit and may contain letters, digits, '.',
               '_' and '-'.
```

## What it does

1. Creates `~/ga-runner` and installs into `~/ga-runner/<owner>-<repo>`
2. Downloads the runner if needed and verifies its SHA-256 checksum
3. Configures the runner
4. Creates a service for the runner
5. Starts the service if inactive and prints its status
6. Records the `url <-> service name` mapping into `~/ga-runner/repos.txt`

On later runs, it starts the mapped service if needed.

## Removing a runner

To remove a runner: `sudo ./svc.sh uninstall` and `./config.sh remove --token <REMOVE_TOKEN>` in its directory, then delete the directory and mapping line.

## Limits

- Runner version is pinned to 2.338.2/x64; 
- There is no auto-update or uninstall flag
- Only Linux/systemd is supported.
