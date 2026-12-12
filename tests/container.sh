#!/bin/sh
# Fresh chezmoi install, or a simulated pre-chezmoi bare checkout, as an
# unprivileged user. Invoked by CI as container root.
set -eu

distro=${1:?distro}
suite=${2:?suite}
case "$suite" in
  fresh | migrate) ;;
  *)
    printf 'Unsupported suite %s\n' "$suite" >&2
    exit 2
    ;;
esac

if [ "$(id -u)" -eq 0 ]; then
  printf '\nPreparing the %s container\n' "$distro"
  case "$distro" in
    ubuntu | debian)
      apt-get update
      DEBIAN_FRONTEND=noninteractive apt-get install -y ca-certificates curl git sudo
      ;;
    fedora)
      dnf install -y ca-certificates curl git sudo shadow-utils
      ;;
    arch)
      pacman -Sy --noconfirm ca-certificates curl git sudo shadow
      ;;
    opensuse)
      zypper --non-interactive refresh
      zypper --non-interactive install ca-certificates curl git sudo shadow
      ;;
    alpine)
      apk add --no-cache ca-certificates curl git sudo shadow
      ;;
    *)
      printf 'Unsupported distro %s\n' "$distro" >&2
      exit 2
      ;;
  esac

  mkdir -p /tmp/empty-skel /etc/sudoers.d /home
  if ! id dotfiles >/dev/null 2>&1; then
    if command -v useradd >/dev/null 2>&1; then
      useradd --create-home --skel /tmp/empty-skel --shell /bin/sh dotfiles
    else
      adduser -D -h /home/dotfiles -s /bin/sh dotfiles
    fi
  fi
  # Drop distro skeleton files so the home starts empty.
  # A minimal image may not have findutils yet.
  for entry in /home/dotfiles/.[!.]* /home/dotfiles/..?* /home/dotfiles/*; do
    [ -e "$entry" ] || [ -L "$entry" ] || continue
    rm -rf "$entry"
  done
  printf 'dotfiles ALL=(ALL) NOPASSWD: ALL\n' > /etc/sudoers.d/dotfiles
  printf 'Defaults:dotfiles !requiretty\n' >> /etc/sudoers.d/dotfiles
  printf 'Defaults:dotfiles env_keep += "DEBIAN_FRONTEND"\n' >> /etc/sudoers.d/dotfiles
  chmod 0440 /etc/sudoers.d/dotfiles
  cp -a /src /home/dotfiles/src
  chown -R dotfiles:dotfiles /home/dotfiles
  exec su dotfiles -c "exec env -i \
    HOME=/home/dotfiles USER=dotfiles LOGNAME=dotfiles SHELL=/bin/sh \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    LANG=C.UTF-8 LC_ALL=C.UTF-8 TZ=Etc/UTC TERM=xterm-256color \
    DEBIAN_FRONTEND=noninteractive CI=true \
    GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
    sh /home/dotfiles/src/tests/container.sh '$distro' '$suite'"
fi

if [ "$(id -un)" != dotfiles ] || [ "$HOME" != /home/dotfiles ]; then
  printf 'Run this suite in the disposable container.\n' >&2
  exit 2
fi

SRC=/home/dotfiles/src
cd "$SRC"
umask 022
unset XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME XDG_CONFIG_HOME || true

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || fail "missing command: $1"
}

install_chezmoi() {
  if command -v chezmoi >/dev/null 2>&1; then
    return 0
  fi
  installer=$(mktemp)
  if ! curl -fsSL --retry 1 --retry-delay 1 --connect-timeout 10 --max-time 25 -o "$installer" https://get.chezmoi.io; then
    curl -4 -fsSL --retry 1 --retry-delay 1 --connect-timeout 10 --max-time 25 -o "$installer" https://get.chezmoi.io
  fi
  sh "$installer" -b "$HOME/.local/bin"
  rm -f "$installer"
  export PATH="$HOME/.local/bin:$PATH"
  require_cmd chezmoi
}

apply_local() {
  install_chezmoi
  chezmoi init --apply "$SRC"
}

assert_common() {
  export PATH="$HOME/.local/bin:$PATH"
  require_cmd git
  require_cmd curl
  require_cmd zsh
  require_cmd nvim
  require_cmd fzf
  require_cmd starship
  require_cmd eza
  require_cmd zoxide
  require_cmd node
  require_cmd npm
  require_cmd gcc
  require_cmd make
  require_cmd fd
  require_cmd rg
  require_cmd bat
  fzf --zsh >/dev/null || fail "fzf --zsh failed"
  nvim --version | head -n 1
  grep -q 'folke/lazy.nvim' "$HOME/.config/nvim/init.lua" || fail "lazy.nvim bootstrap missing"
  grep -q 'mason-tool-installer' "$HOME/.config/nvim/lua/custom/plugins/lsp.lua" || fail "Mason installer missing"
  if grep -q 'DOTFILES_EDITOR_SYNC' "$HOME/.config/nvim/init.lua"; then
    fail "editor-sync gate is still in init.lua"
  fi
  [ -L "$HOME/.zshrc" ] || fail "~/.zshrc is not a symlink"
  [ "$(readlink "$HOME/.zshrc")" = ".config/zsh/zshrc" ] || fail "unexpected ~/.zshrc target"
  grep -q 'local.zsh' "$HOME/.config/zsh/zshrc" || fail "local.zsh hook missing"
  grep -qx oneline "${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/prompt-style" || fail "prompt style was not saved"
  grep -q 'promptStyle' "$HOME/.config/chezmoi/chezmoi.toml" || fail "chezmoi config missing promptStyle"
  grep -q 'herdr = true' "$HOME/.config/chezmoi/chezmoi.toml" || fail "herdr default was not saved"
  require_cmd herdr
  herdr --version
  [ -f "$HOME/.config/herdr/config.toml" ] || fail "herdr config missing"
  grep -q 'herdr-spreader.apply' "$HOME/.config/herdr/friesentius-setup/layout-picker.sh" || fail "layout picker does not use the plugin action"
  if grep -q 'target/release/herdr-spreader' "$HOME/.config/herdr/friesentius-setup/layout-picker.sh"; then
    fail "layout picker calls the Spreader binary directly"
  fi
  [ -x "$HOME/.config/herdr/friesentius-setup/setup.sh" ] || fail "herdr plugin setup is not executable"
  grep -q '1.97.1' "$HOME/.config/herdr/friesentius-setup/setup.sh" || fail "herdr plugin setup does not require Rust 1.97.1"
  grep -q 'plugin list --json' "$HOME/.config/herdr/friesentius-setup/setup.sh" || fail "herdr plugin setup does not read plugin ids from JSON"
  if command -v bash >/dev/null 2>&1; then
    bash "$SRC/tests/herdr-setup.sh" "$HOME/.config/herdr/friesentius-setup/setup.sh"
  else
    printf 'skip herdr setup behavior test (bash is not installed)\n'
  fi
  chezmoi verify || {
    chezmoi status || true
    fail "chezmoi verify failed"
  }
  if chezmoi diff | grep -q .; then
    chezmoi diff || true
    fail "chezmoi diff was not empty"
  fi
}

assert_idempotent() {
  log=$(chezmoi apply --verbose 2>&1) || {
    printf '%s\n' "$log"
    fail "second chezmoi apply failed"
  }
  printf '%s\n' "$log"
  if printf '%s\n' "$log" | grep -q 'Setup complete'; then
    fail "bootstrap ran again on the second apply"
  fi
  chezmoi verify || fail "verify failed after the second apply"
}

smoke_zsh() {
  export TERM="${TERM:-xterm-256color}"
  out=$(zsh -ic 'printf "%s\n" "$STARSHIP_CONFIG"' 2>"$HOME/zsh-smoke.err") || {
    printf 'zsh smoke failed\n' >&2
    cat "$HOME/zsh-smoke.err" >&2 || true
    fail "zsh -ic failed"
  }
  printf '%s\n' "$out" | grep -q 'starship/oneline.toml' || {
    printf '%s\n' "$out" >&2
    cat "$HOME/zsh-smoke.err" >&2 || true
    fail "STARSHIP_CONFIG was not the oneline theme"
  }
  alias_out=$(zsh -ic 'alias dotctl' 2>>"$HOME/zsh-smoke.err") || fail "dotctl alias missing"
  printf '%s\n' "$alias_out" | grep -q "chezmoi" || fail "dotctl is not chezmoi: $alias_out"
  zsh -ic 'prompt-style twoline' >/dev/null 2>>"$HOME/zsh-smoke.err" || fail "prompt-style twoline failed"
  grep -qx twoline "${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/prompt-style" || fail "prompt-style did not save twoline"
  persisted=$(zsh -ic 'printf "%s\n" "$STARSHIP_CONFIG"' 2>>"$HOME/zsh-smoke.err") || fail "new shell failed after prompt-style"
  printf '%s\n' "$persisted" | grep -q 'starship/twoline.toml' || fail "new shell did not load twoline: $persisted"
  one=$(STARSHIP_CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/starship/oneline.toml" starship prompt --terminal-width=40)
  two=$(STARSHIP_CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/starship/twoline.toml" starship prompt --terminal-width=40)
  [ "$one" != "$two" ] || fail "oneline and twoline prompts rendered the same"
  chezmoi verify || fail "chezmoi verify failed after prompt-style changed the saved choice"
  zsh -ic 'prompt-style oneline' >/dev/null 2>>"$HOME/zsh-smoke.err" || fail "prompt-style oneline failed"
}

fresh_suite() {
  printf '\nFresh chezmoi init --apply\n'
  apply_local
  assert_common
  printf '\nSecond apply\n'
  assert_idempotent
  smoke_zsh
  printf '\nFresh %s install ok\n' "$distro"
}

checkout_bare() {
  commit=$1
  home=$2
  rm -rf "$home"
  mkdir -p "$home"
  export HOME="$home"
  unset XDG_CONFIG_HOME || true
  git clone --bare "$SRC" "$HOME/.dotfiles"
  git --git-dir="$HOME/.dotfiles" --work-tree="$HOME" checkout -f "$commit"
  git --git-dir="$HOME/.dotfiles" --work-tree="$HOME" config --local status.showUntrackedFiles no
}

migrate_one() {
  label=$1
  commit=$2
  home=$3
  printf '\nMigrate %s (%s)\n' "$label" "$commit"
  checkout_bare "$commit" "$home"
  # A local edit must survive in the backup, not in the live file.
  printf '\n# local-zshrc-marker\n' >> "$HOME/.config/zsh/zshrc"
  if [ -f "$HOME/.config/herdr/config.toml" ]; then
    printf '\n# herdr-local-marker\n' >> "$HOME/.config/herdr/config.toml"
  fi
  printf '# keep-me\n' > "$HOME/.config/zsh/local.zsh"
  printf 'leave-me\n' > "$HOME/not-tracked.txt"

  DOTFILES_REPO="$SRC" sh "$SRC/migrate.sh"

  [ ! -e "$HOME/.dotfiles" ] || fail "$label: ~/.dotfiles was not retired"
  backup=$(find "$HOME" -maxdepth 1 -type d -name '.dotfiles-backup-*' | head -n 1)
  [ -n "$backup" ] || fail "$label: backup directory missing"
  [ -d "$backup/dotfiles" ] || fail "$label: bare repo was not moved into the backup"
  git --git-dir="$backup/dotfiles" rev-parse HEAD >/dev/null || fail "$label: backup is not a git dir"
  grep -q 'local-zshrc-marker' "$backup/files/.config/zsh/zshrc" || fail "$label: edited zshrc was not backed up"
  if grep -q 'local-zshrc-marker' "$HOME/.config/zsh/zshrc"; then
    fail "$label: local zshrc edit is still live"
  fi
  grep -q 'local.zsh' "$HOME/.config/zsh/zshrc" || fail "$label: new zshrc missing local.zsh hook"
  grep -q 'keep-me' "$HOME/.config/zsh/local.zsh" || fail "$label: unmanaged local.zsh was lost"
  grep -q 'leave-me' "$HOME/not-tracked.txt" || fail "$label: untracked file was lost"
  if [ -f "$HOME/.config/dotfiles/setup.sh" ]; then
    printf 'old setup.sh left in place\n'
  fi
  assert_common
  assert_idempotent
  smoke_zsh
  printf '%s migration ok\n' "$label"
}

migrate_suite() {
  migrate_one "pre-PR2" f0cc991 /home/dotfiles/pre-pr2
  migrate_one "PR2" 30759d8 /home/dotfiles/pr2
  # The PR #2 edit to herdr config must be parked, and the live file must be the repo copy.
  if ! grep -q 'herdr-local-marker' /home/dotfiles/pr2/.dotfiles-backup-*/files/.config/herdr/config.toml; then
    fail "PR2 herdr edit was not backed up"
  fi
  if grep -q 'herdr-local-marker' /home/dotfiles/pr2/.config/herdr/config.toml; then
    fail "PR2 herdr edit is still live"
  fi
  printf '\nMigrate suite ok\n'
}

case "$suite" in
  fresh) fresh_suite ;;
  migrate) migrate_suite ;;
esac
