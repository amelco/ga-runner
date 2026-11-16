#!/usr/bin/env bash
#
# ga-runner.sh - install or start a self-hosted GitHub Actions runner.
#
# First run for a repository: downloads the runner, registers it with
# config.sh (accepting all defaults), installs it as a systemd service and
# starts it.
# Later runs: starts the service if it is not already running.
#
# The mapping between repository URLs and systemd service names is kept in
# the runner base directory (by default ~/ga-runner), together with the runners.
#
# Multiple runners for the same repository are supported by passing -name;
# each one gets its own directory and systemd service.
#
# Usage: ./ga-runner.sh -url <repository-url> [-token <registration-token>] [-name <runner-name>]

set -euo pipefail

RUNNER_VERSION="2.338.2"
RUNNER_ARCH="x64"
RUNNER_TARBALL="actions-runner-linux-${RUNNER_ARCH}-${RUNNER_VERSION}.tar.gz"
RUNNER_DOWNLOAD_URL="https://github.com/actions/runner/releases/download/v${RUNNER_VERSION}/${RUNNER_TARBALL}"
RUNNER_SHA256="baebf204307bac6193480852732f0aba2ae97b6c5597c244f4d5558390147c40"
RUNNER_BASE="${HOME}/ga-runner"

MAPPING_FILE="${RUNNER_BASE}/repos.txt"

REPO_URL_ARG=""
TOKEN=""
RUNNER_NAME_ARG=""

P_CANONICAL=""
P_KEY=""
P_SLUG=""

log() {
    printf '%s %s\n' '[ga-runner]' "$*"
}

die() {
    printf '%s error: %s\n' '[ga-runner]' "$*" >&2
    exit 1
}

usage() {
    cat <<EOF
Usage: $(basename -- "$0") -url <repository-url> [-token <registration-token>] [-name <runner-name>]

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

Runners are installed under ${RUNNER_BASE}/<owner>-<repo> (default) or
${RUNNER_BASE}/<owner>-<repo>-<name> (named). The repository to systemd-service
mapping is stored in ${MAPPING_FILE}.
EOF
}

require_cmd() {
    command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"
}

parse_args() {
    while (($#)); do
        case $1 in
            -url | --url)
                (($# >= 2)) || die "Missing value for $1"
                REPO_URL_ARG=$2
                shift 2
                ;;
            -url=* | --url=*)
                REPO_URL_ARG=${1#*=}
                shift
                ;;
            -token | --token)
                (($# >= 2)) || die "Missing value for $1"
                TOKEN=$2
                shift 2
                ;;
            -token=* | --token=*)
                TOKEN=${1#*=}
                shift
                ;;
            -name | --name)
                (($# >= 2)) || die "Missing value for $1"
                RUNNER_NAME_ARG=$2
                shift 2
                ;;
            -name=* | --name=*)
                RUNNER_NAME_ARG=${1#*=}
                shift
                ;;
            -h | --help)
                usage
                exit 0
                ;;
            *)
                die "Unknown argument: $1 (see --help)"
                ;;
        esac
    done

    [[ -n $REPO_URL_ARG ]] || die "-url is mandatory (see --help)"
}

# Fills P_CANONICAL, P_KEY and P_SLUG from a
# repository URL. Accepts https(s), ssh://git@, git@host:path and owner/repo.
parse_repo_url() {
    local url=${1-} host="" path="" owner="" repo="" rest=""

    url=${url#"${url%%[![:space:]]*}"}
    url=${url%"${url##*[![:space:]]}"}
    [[ -n $url ]] || {
        printf 'empty repository URL\n' >&2
        return 1
    }

    url=${url%/}
    url=${url%.git}

    case $url in
        http://* | https://*)
            rest=${url#*://}
            host=${rest%%/*}
            path=${rest#*/}
            ;;
        ssh://git@*)
            rest=${url#ssh://git@}
            host=${rest%%/*}
            path=${rest#*/}
            ;;
        git@*:*)
            host=${url#git@}
            host=${host%%:*}
            path=${url#*:}
            ;;
        *://*)
            printf 'unsupported URL scheme: %s\n' "$url" >&2
            return 1
            ;;
        */*)
            host="github.com"
            path=$url
            ;;
        *)
            printf 'cannot parse repository URL: %s\n' "$url" >&2
            return 1
            ;;
    esac

    [[ $path == */* && $path != /* ]] || {
        printf 'expected <owner>/<repo> in URL: %s\n' "$url" >&2
        return 1
    }
    owner=${path%%/*}
    repo=${path#*/}

    [[ $repo != */* ]] || {
        printf 'unexpected extra path segments in URL: %s\n' "$url" >&2
        return 1
    }
    [[ $host =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]] || {
        printf 'invalid host: %s\n' "$host" >&2
        return 1
    }
    [[ $owner =~ ^[A-Za-z0-9._-]+$ ]] || {
        printf 'invalid owner: %s\n' "$owner" >&2
        return 1
    }
    [[ $repo =~ ^[A-Za-z0-9._-]+$ ]] || {
        printf 'invalid repository name: %s\n' "$repo" >&2
        return 1
    }

    host=${host,,}
    owner=${owner,,}
    repo=${repo,,}

    P_CANONICAL="https://${host}/${owner}/${repo}"
    P_KEY=$P_CANONICAL
    P_SLUG="${owner}-${repo}"
    P_SLUG=${P_SLUG//[^a-z0-9._-]/-}
}

mapping_lookup() {
    local wanted_url=$1 wanted_name=${2-} k s n
    [[ -f $MAPPING_FILE ]] || return 1
    while read -r k s n; do
        s=${s%$'\r'}
        n=${n%$'\r'}
        [[ -z $k || $k == \#* ]] && continue
        if [[ ${k,,} == "$wanted_url" && ${n,,} == "${wanted_name,,}" && -n $s ]]; then
            printf '%s\n' "$s"
            return 0
        fi
    done <"$MAPPING_FILE"
    return 1
}

mapping_upsert() {
    local key=$1 name=$2 svc=$3 tmp
    tmp=$(mktemp "${MAPPING_FILE}.XXXXXX")

    if [[ -f $MAPPING_FILE ]]; then
        awk -v key="$key" -v name="$name" -v svc="$svc" '
            BEGIN { FS = "[ \t]+"; found = 0 }
            /^[ \t]*#/ || NF == 0 { print; next }
            tolower($1) == key && tolower($3) == name {
                if (!found) {
                    if (name == "") print key "\t" svc
                    else print key "\t" svc "\t" name
                    found = 1
                }
                next
            }
            { print }
            END {
                if (!found) {
                    if (name == "") print key "\t" svc
                    else print key "\t" svc "\t" name
                }
            }
        ' "$MAPPING_FILE" >"$tmp" || {
            rm -f -- "$tmp"
            die "Failed to update $MAPPING_FILE"
        }
    else
        printf '# repository-url\tservice-name\t[runner-name]\n' >"$tmp"
        if [[ -z $name ]]; then
            printf '%s\t%s\n' "$key" "$svc" >>"$tmp"
        else
            printf '%s\t%s\t%s\n' "$key" "$svc" "$name" >>"$tmp"
        fi
    fi

    chmod 0644 "$tmp"
    mv -f -- "$tmp" "$MAPPING_FILE"
}

unit_exists() {
    systemctl cat "$1" >/dev/null 2>&1
}

service_name() {
    local dir=$1 svc
    [[ -f "$dir/.service" ]] || die "Missing $dir/.service"
    svc=$(<"$dir/.service")
    svc=${svc//$'\r'/}
    [[ -n $svc ]] || die "$dir/.service is empty"
    printf '%s\n' "$svc"
}

ensure_configured_repo() {
    local dir=$1 configured configured_key configured_name

    [[ -f "$dir/.runner" ]] || die "Missing $dir/.runner"
    configured=$(sed -n 's/.*"gitHubUrl"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$dir/.runner" | head -n 1)
    [[ -n $configured ]] || die "Could not read gitHubUrl from $dir/.runner"

    if [[ -n $P_NAME_KEY ]]; then
        configured_name=$(sed -n 's/.*"agentName"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$dir/.runner" | head -n 1)
        [[ -n $configured_name ]] || die "Could not read agentName from $dir/.runner"
        [[ ${configured_name,,} == "$P_NAME_KEY" ]] ||
            die "Runner root $dir runs as '$configured_name', not '$RUNNER_NAME_ARG'. Refusing to touch it."
    fi

    configured_key=$( (parse_repo_url "$configured" 2>/dev/null && printf '%s' "$P_KEY") || true)
    [[ -n $configured_key ]] || die "Could not parse gitHubUrl '$configured' from $dir/.runner"
    [[ $configured_key == "$P_KEY" ]] ||
        die "Runner root $dir belongs to $configured, not to $P_CANONICAL. Refusing to touch it."
}

prompt_for_token() {
    local token=""
    printf '%s\n' 'Please provide the token to access your repo. To do this, goto Setting in your repo -> Actions -> Runners and click on new runner. Copy the token and paste ir here'
    read -rp 'Token: ' token || die "Could not read the token"
    printf '\n'
    [[ -n $token ]] || die "No token provided"
    TOKEN=$token
}

sha256_ok() {
    local file=$1
    if command -v shasum >/dev/null 2>&1; then
        printf '%s  %s\n' "$RUNNER_SHA256" "$file" | shasum -a 256 -c - >/dev/null 2>&1
    elif command -v sha256sum >/dev/null 2>&1; then
        printf '%s  %s\n' "$RUNNER_SHA256" "$file" | sha256sum -c - >/dev/null 2>&1
    else
        die "Neither shasum nor sha256sum is available"
    fi
}

download_runner() {
    local dir=$1 tarball="$1/$RUNNER_TARBALL"

    require_cmd curl
    require_cmd tar

    if [[ -f $tarball ]] && sha256_ok "$tarball"; then
        log "Using existing $RUNNER_TARBALL (checksum OK)"
    else
        rm -f -- "$tarball"
        log "Downloading actions runner v$RUNNER_VERSION"
        curl -fL --retry 3 --retry-delay 2 --connect-timeout 30 -o "$tarball" "$RUNNER_DOWNLOAD_URL" ||
            die "Failed to download $RUNNER_DOWNLOAD_URL"
        if ! sha256_ok "$tarball"; then
            rm -f -- "$tarball"
            die "Checksum verification failed for $RUNNER_TARBALL"
        fi
        log "Checksum verified"
    fi

    log "Extracting $RUNNER_TARBALL"
    tar xzf "$tarball" -C "$dir" || die "Failed to extract $tarball"
    [[ -x "$dir/config.sh" ]] || die "config.sh not found after extraction"
}

configure_runner() {
    local dir=$1
    local -a config_cmd=(./config.sh --url "$P_CANONICAL" --token "$TOKEN" --unattended)

    if [[ -n $RUNNER_NAME_ARG ]]; then
        config_cmd+=(--name "$RUNNER_NAME_ARG")
    fi

    log "Registering the runner for $P_CANONICAL"
    (cd "$dir" && "${config_cmd[@]}") || die "config.sh failed"
    [[ -f "$dir/.runner" ]] || die "config.sh finished but $dir/.runner was not created"
}

install_service() {
    local dir=$1
    log "Installing the systemd service (sudo)"
    (cd "$dir" && sudo ./svc.sh install) || die "svc.sh install failed"
}

ensure_running() {
    local svc=$1

    if systemctl is-active --quiet "$svc"; then
        log "Service $svc is already running"
    else
        log "Starting service $svc"
        sudo systemctl start "$svc" || die "Failed to start $svc"
    fi

    if ! sudo systemctl --no-pager status "$svc"; then
        die "Service $svc is not active; inspect it with: sudo journalctl -u $svc"
    fi
}

main() {
    parse_args "$@"

    [[ $EUID -ne 0 ]] ||
        die "Run this script as the user that will own the runner, not as root (it calls sudo where needed)"

    require_cmd sudo
    require_cmd systemctl

    parse_repo_url "$REPO_URL_ARG" || die "Invalid repository URL: $REPO_URL_ARG"

    mkdir -p -- "$RUNNER_BASE" || die "Could not create $RUNNER_BASE"
    [[ -w $RUNNER_BASE ]] || die "Directory $RUNNER_BASE is not writable; cannot update $MAPPING_FILE"

    local runner_dir expected_svc="" runner_label svc=""

    if [[ -n $RUNNER_NAME_ARG ]]; then
        [[ $RUNNER_NAME_ARG =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] ||
            die "Invalid runner name '$RUNNER_NAME_ARG'; use letters, digits, '.', '_' or '-', and do not start with '.', '_' or '-'"
        P_NAME_KEY=${RUNNER_NAME_ARG,,}
        expected_svc="actions.runner.${P_SLUG}.${RUNNER_NAME_ARG}.service"
        runner_dir="${RUNNER_BASE}/${P_SLUG}-${P_NAME_KEY}"
        runner_label=$RUNNER_NAME_ARG
    else
        P_NAME_KEY=""
        runner_dir="${RUNNER_BASE}/${P_SLUG}"
        runner_label="default"
    fi

    if svc=$(mapping_lookup "$P_KEY" "$P_NAME_KEY"); then
        log "Repository already installed: $P_CANONICAL (runner: $runner_label) -> $svc"
        [[ -z $TOKEN ]] || log "Runner is already installed; ignoring -token"
        if unit_exists "$svc"; then
            ensure_running "$svc"
            return
        fi

        log "Service unit $svc is missing; recreating it from the existing runner"
        [[ -f "$runner_dir/.runner" ]] ||
            die "The mapping points to $svc but the runner root $runner_dir does not exist. Remove its line from $MAPPING_FILE and run again with -token."
        ensure_configured_repo "$runner_dir"
        install_service "$runner_dir"
        svc=$(service_name "$runner_dir")
        unit_exists "$svc" || die "Service unit $svc was not created"
        mapping_upsert "$P_KEY" "$P_NAME_KEY" "$svc"
        ensure_running "$svc"
        return
    fi

    if [[ -f "$runner_dir/.runner" ]]; then
        log "Runner found at $runner_dir"
        ensure_configured_repo "$runner_dir"

        if [[ -f "$runner_dir/.service" ]] && svc=$(service_name "$runner_dir") && unit_exists "$svc"; then
            log "Service $svc is already installed"
            mapping_upsert "$P_KEY" "$P_NAME_KEY" "$svc"
            ensure_running "$svc"
            return
        fi

        log "Service is not installed yet; installing it"
        install_service "$runner_dir"
        svc=$(service_name "$runner_dir")
        unit_exists "$svc" || die "Service unit $svc was not created"
        mapping_upsert "$P_KEY" "$P_NAME_KEY" "$svc"
        ensure_running "$svc"
        return
    fi

    if [[ -n $expected_svc ]] && unit_exists "$expected_svc"; then
        die "A systemd unit named $expected_svc already exists but is not recorded in $MAPPING_FILE for runner '$RUNNER_NAME_ARG'. Remove it or choose another -name."
    fi

    if [[ -z $TOKEN ]]; then
        prompt_for_token
    fi

    log "Installing a new runner for $P_CANONICAL (name: $runner_label) in $runner_dir"
    mkdir -p -- "$runner_dir"
    download_runner "$runner_dir"
    configure_runner "$runner_dir"
    install_service "$runner_dir"

    svc=$(service_name "$runner_dir")
    unit_exists "$svc" || die "Service unit $svc was not created"
    mapping_upsert "$P_KEY" "$P_NAME_KEY" "$svc"
    log "Runner installed as $svc"
    ensure_running "$svc"
}

main "$@"
