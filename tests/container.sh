#!/bin/sh
# Invoked by CI as container root, then runs the selected suite as an unprivileged user.
set -eu
distro=$1
suite=$2
case "$distro/$suite" in
  arch/migration|ubuntu/migration|ubuntu/developer|ubuntu/workstation) ;;
  *) printf 'Unsupported CI suite %s/%s\n' "$distro" "$suite" >&2; exit 2 ;;
esac

if [ "$(id -u)" -eq 0 ]; then
    printf '\nPreparing the %s container\n' "$distro"
    case "$distro" in
      arch) pacman -Syu --needed --noconfirm ca-certificates git python sudo zsh curl shadow ;;
      ubuntu)
        apt-get update
        # There is a TTY for migration tests. Apt must not wait for a time zone.
        DEBIAN_FRONTEND=noninteractive TZ=Etc/UTC apt-get install -y ca-certificates git python3 sudo zsh curl
        ;;
    esac
    mkdir -p /tmp/dotfiles-empty-skeleton
    useradd --create-home --skel /tmp/dotfiles-empty-skeleton dotfiles
    printf 'dotfiles ALL=(root) NOPASSWD: ALL\n' > /etc/sudoers.d/dotfiles
    if [ "$distro" = ubuntu ]; then
        printf 'Defaults:dotfiles env_keep += "DEBIAN_FRONTEND"\n' >> /etc/sudoers.d/dotfiles
    fi
    chmod 0440 /etc/sudoers.d/dotfiles
    cp -R /src /home/dotfiles/src
    chown -R dotfiles /home/dotfiles/src
    # Start the suite with a known environment and bypass distro login profiles.
    exec su -s /bin/sh dotfiles -c "exec env -i \
        HOME=/home/dotfiles USER=dotfiles LOGNAME=dotfiles SHELL=/bin/sh \
        PATH=/usr/local/bin:/usr/bin:/bin LANG=C.UTF-8 LC_ALL=C.UTF-8 TZ=Etc/UTC \
        TERM=xterm-256color CI=true GIT_CONFIG_NOSYSTEM=1 \
        sh /home/dotfiles/src/tests/container.sh '$distro' '$suite'"
fi

if [ "$(id -un)" != dotfiles ] || [ "$HOME" != /home/dotfiles ]; then
    printf 'Run this suite in the disposable CI container.\n' >&2
    exit 2
fi
cd /home/dotfiles/src
umask 022
unset XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME
export XDG_CONFIG_HOME="$HOME/.config"
if [ "$distro" = ubuntu ]; then
    export DEBIAN_FRONTEND=noninteractive
fi

if [ "$suite" = migration ]; then
    printf '\nMinimal installation and repeat run\n'
    ./bootstrap.sh
    ./bootstrap.sh
    export PATH="$HOME/.local/bin:$PATH"

    printf '\nServer installation and repeat run\n'
    sed -i 's/profile = "minimal"/profile = "server"/' "$XDG_CONFIG_HOME/chezmoi/chezmoi.toml"
    ./bootstrap.sh
    ./bootstrap.sh

    printf '\nMigration safety tests\n'
    python3 -B tests/test_migration.py -v

    printf '\nNative server provisioning\n'
    # The first server setup used local artifacts. Use a clean home for the native adapter.
    native_home=$(mktemp -d)
    HOME=$native_home XDG_CONFIG_HOME=$native_home/.config PATH=/usr/local/bin:/usr/bin:/bin \
        ./bootstrap.sh --profile server --system-packages
    exit 0
fi

printf '\nCold %s provisioning\n' "$suite"
./bootstrap.sh --profile "$suite" --system-packages
export PATH="$HOME/.local/bin:$PATH"

printf '\nVerify %s configuration\n' "$suite"
if ! chezmoi verify; then
    chezmoi status
    exit 1
fi

if [ "$suite" = developer ]; then
    printf '\nSync pinned editor dependencies\n'
    ./bootstrap.sh editor-sync

    printf '\nRun editor smoke test\n'
    repo=$PWD
    project=$(mktemp -d)
    git -C "$project" init -q
    export DOTFILES_SMOKE_PROJECT="$project"
    export DOTFILES_TEST_SCRIPT="$repo/tests/editor-smoke.lua"
    mise -C "$repo/provision" exec node rust -- nvim --headless \
        -c 'lua vim.fn.chdir(vim.env.DOTFILES_SMOKE_PROJECT); dofile(vim.env.DOTFILES_TEST_SCRIPT)' -c 'qa!'
fi
