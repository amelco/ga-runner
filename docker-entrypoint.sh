#!/usr/bin/env bash
set -euo pipefail

if [[ $(id -u) -eq 0 ]]; then
    if [[ -S /var/run/docker.sock ]]; then
        gid=$(stat -c %g /var/run/docker.sock)
        group=$(getent group "$gid" | cut -d: -f1 || true)
        if [[ -z $group ]]; then
            group="hostdocker$gid"
            getent group "$group" >/dev/null || groupadd -g "$gid" "$group"
        fi
        usermod -aG "$group" runner
    fi
    exec setpriv --reuid=1001 --regid=1001 --init-groups -- "$0" "$@"
fi

die() { echo "$*" >&2; exit 1; }

cd /home/runner
export HOME=/home/runner
mkdir -p "$HOME/.azure/bin"
ln -sf /usr/local/bin/bicep "$HOME/.azure/bin/bicep"

[[ -x ./run.sh ]] || die "runner files missing"

reconfigure=0
[[ ${1:-} == reconfigure ]] && reconfigure=1

if ((reconfigure)); then
    [[ -n ${REPO_URL:-} && -n ${RUNNER_TOKEN:-} ]] || die "REPO_URL and RUNNER_TOKEN are required"
    if [[ -z ${RUNNER_NAME:-} && -f .runner ]]; then
        RUNNER_NAME=$(sed -n 's/.*"agentName": "\([^"]*\)".*/\1/p' .runner)
    fi
    rm -f .runner .credentials .credentials_rsaparams .runner_migrated .credentials_migrated .service
fi

if [[ ! -f .runner ]]; then
    [[ -n ${REPO_URL:-} && -n ${RUNNER_TOKEN:-} ]] || die "REPO_URL and RUNNER_TOKEN are required"
    args=(--url "$REPO_URL" --token "$RUNNER_TOKEN" --unattended)
    [[ -z ${RUNNER_NAME:-} ]] || args+=(--name "$RUNNER_NAME")
    ((reconfigure)) && args+=(--replace)
    ./config.sh "${args[@]}"
fi

((reconfigure)) && exit 0
exec ./run.sh
