#!/bin/sh
set -eu
export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"

missing() {
    printf '%s\n' "$*"
    if [ -t 0 ]; then
        printf 'Press Enter to close. '
        read -r reply
    fi
    exit 1
}

command -v "$1" >/dev/null 2>&1 || missing "$1 is unavailable. Provision the workstation profile."
if [ "$1" = lazydocker ]; then
    docker info >/dev/null 2>&1 || missing 'Docker is unavailable in this session.'
fi
exec "$@"
