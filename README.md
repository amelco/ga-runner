# ga-runner

Optional self-hosted GitHub Actions runner, for when the GitHub-hosted runner is causing problems.

## Register the runner

The runner must be registered to the repository. Go to **Settings → Actions → Runners → New runner** and copy the token.

## Configure

```bash
cp .env.example .env
```

Set `REPO_URL` and `RUNNER_TOKEN` in `.env`. `RUNNER_NAME` is optional and only needed if you want more than one runner.

## Run

```bash
docker compose up -d --build
docker compose logs -f
```

## Stop

```bash
docker compose down
```
