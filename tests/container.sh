#!/bin/sh
# Invoked by CI as container root, then runs profile tests as an unprivileged user.
set -eu
distro=$1
case "$distro" in
  arch) pacman -Syu --needed --noconfirm ca-certificates git python sudo zsh curl shadow ;;
  debian|ubuntu) apt-get update && apt-get install -y ca-certificates git python3 sudo zsh curl ;;
  fedora) dnf install -y ca-certificates git python3 sudo zsh curl shadow-utils ;;
  suse) zypper --non-interactive install ca-certificates git python3 sudo zsh curl shadow ;;
  alpine) apk add ca-certificates git python3 sudo zsh curl bash shadow ;;
esac
mkdir -p /tmp/dotfiles-empty-skeleton
useradd --create-home --skel /tmp/dotfiles-empty-skeleton dotfiles
printf 'dotfiles ALL=(root) NOPASSWD: ALL\n' > /etc/sudoers.d/dotfiles
chmod 0440 /etc/sudoers.d/dotfiles
# Keep the checkout writable and owned by the test account.
cp -R /src /home/dotfiles/src
chown -R dotfiles /home/dotfiles/src
su - dotfiles -s /bin/sh -c "
    set -eu
    cd /home/dotfiles/src
    unset XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME
    export XDG_CONFIG_HOME=\$HOME/.config
    ./bootstrap.sh
    ./bootstrap.sh
    export PATH=\$HOME/.local/bin:\$PATH
    sed -i 's/profile = \"minimal\"/profile = \"server\"/' \$HOME/.config/chezmoi/chezmoi.toml
    ./bootstrap.sh
    ./bootstrap.sh
    python3 -B tests/test_migration.py -v
    # Run the actual sudo adapter against a profile with missing native tools.
    # The first server setup used local artifacts, so this run uses a clean home.
    native_home=\$(mktemp -d)
    HOME=\$native_home XDG_CONFIG_HOME=\$native_home/.config PATH=/usr/local/bin:/usr/bin:/bin ./bootstrap.sh --profile server --system-packages
"
case "$distro" in
  ubuntu) su - dotfiles -s /bin/sh -c '
    set -eu
    unset XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME
    cd /home/dotfiles/src
    for profile in developer workstation; do
      test_home=$(mktemp -d)
      HOME=$test_home XDG_CONFIG_HOME=$test_home/.config ./bootstrap.sh --profile "$profile" --system-packages
      if [ "$profile" = developer ]; then
        HOME=$test_home XDG_CONFIG_HOME=$test_home/.config ./bootstrap.sh editor-sync
        project=$(mktemp -d)
        (
          cd "$project"
          git init -q
          HOME=$test_home XDG_CONFIG_HOME=$test_home/.config PATH="$test_home/.local/bin:$PATH"             DOTFILES_TEST_SCRIPT=/home/dotfiles/src/tests/editor-smoke.lua nvim --headless             -c "lua dofile(vim.env.DOTFILES_TEST_SCRIPT)" -c "qa!"
        )
      fi
    done
  ' ;;
  alpine) su - dotfiles -s /bin/sh -c '
    set -eu
    unset XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME
    cd /home/dotfiles/src
    test_home=$(mktemp -d)
    if HOME=$test_home XDG_CONFIG_HOME=$test_home/.config ./bootstrap.sh --profile workstation --system-packages > "$test_home/result" 2>&1; then
      cat "$test_home/result"
      exit 1
    fi
    cat "$test_home/result"
    grep -F "No verified asset for herdr" "$test_home/result"
    HOME=$test_home XDG_CONFIG_HOME=$test_home/.config ./bootstrap.sh --config-only
  ' ;;
esac
