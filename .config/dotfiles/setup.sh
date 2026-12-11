#!/usr/bin/env bash

# Install shell, editor, and clipboard tools, then point Starship at the
# saved prompt style. Safe to re-run. System packages are skipped when sudo
# is missing or refused; user-level setup still runs.
#
#   setup.sh [--prompt oneline|twoline]
#
# DOTFILES_PROMPT=oneline|twoline is the same choice for this run.
# A choice saved in ~/.config/dotfiles/prompt-style is kept when neither is set.
# The default, when nothing is saved yet, is oneline.

set -euo pipefail

PROMPT_FLAG=""

usage() {
  cat <<'EOF'
Usage: setup.sh [--prompt oneline|twoline]

Installs shell, Neovim, clipboard, and Starship tools for apt, dnf, pacman,
zypper, and apk. Safe to re-run. If sudo is missing or refused, system
packages are skipped and user-level setup still runs.

  --prompt oneline|twoline   Starship prompt for this machine.
                             Default: oneline, unless a choice was saved earlier.
EOF
}

info() {
  printf '\n\033[1;34m==>\033[0m %s\n' "$1"
}

warn() {
  printf '\n\033[1;33mWARNING:\033[0m %s\n' "$1" >&2
}

die() {
  printf '\n\033[1;31mERROR:\033[0m %s\n' "$1" >&2
  exit 1
}

valid_prompt_style() {
  case "$1" in
    oneline | twoline) return 0 ;;
    *) return 1 ;;
  esac
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --prompt)
      [[ $# -ge 2 ]] || die "--prompt needs oneline or twoline"
      PROMPT_FLAG="$2"
      shift 2
      ;;
    --prompt=*)
      PROMPT_FLAG="${1#--prompt=}"
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      die "Unknown argument: $1"
      ;;
  esac
done

if [[ -n "$PROMPT_FLAG" ]] && ! valid_prompt_style "$PROMPT_FLAG"; then
  die "Unknown prompt style: ${PROMPT_FLAG} (expected oneline or twoline)"
fi

if [[ -n "${DOTFILES_PROMPT:-}" ]] && ! valid_prompt_style "$DOTFILES_PROMPT"; then
  die "Unknown DOTFILES_PROMPT: ${DOTFILES_PROMPT} (expected oneline or twoline)"
fi

if [[ $EUID -eq 0 ]]; then
  die "Run this script as your normal user, not root."
fi

if [[ ! -r /etc/os-release ]]; then
  die "Unable to determine Linux distribution."
fi

# shellcheck disable=SC1091
source /etc/os-release

detect_family() {
  local id="${ID:-}"
  local like="${ID_LIKE:-}"
  local -a tokens=()
  local token
  read -r -a tokens <<< "${id} ${like}"
  for token in "${tokens[@]}"; do
    case "$token" in
      arch | manjaro | endeavouros | artix | garuda | cachyos)
        printf '%s\n' pacman
        return 0
        ;;
      debian | ubuntu | linuxmint | pop | elementary | zorin | raspbian | kali)
        printf '%s\n' apt
        return 0
        ;;
      fedora | rhel | centos | rocky | almalinux | nobara)
        printf '%s\n' dnf
        return 0
        ;;
      opensuse | opensuse-tumbleweed | opensuse-leap | opensuse-slowroll | suse | sles)
        printf '%s\n' zypper
        return 0
        ;;
      alpine)
        printf '%s\n' apk
        return 0
        ;;
    esac
  done
  case "$id" in
    opensuse*)
      printf '%s\n' zypper
      return 0
      ;;
  esac
  return 1
}

if ! FAMILY="$(detect_family)"; then
  die "Unsupported distribution: ${ID:-unknown}"
fi

info "Distribution family: ${FAMILY} (${ID:-unknown})"

SKIP_SYSTEM=0
if command -v sudo >/dev/null 2>&1 && sudo -v; then
  :
else
  SKIP_SYSTEM=1
  warn "sudo is unavailable. System packages will be skipped. User setup still runs."
fi

export PATH="${HOME}/.local/bin:${PATH}"

is_wsl() {
  [[ -r /proc/version ]] || return 1
  grep -qi microsoft /proc/version
}

enable_alpine_community() {
  [[ "$FAMILY" == apk ]] || return 0
  [[ "$SKIP_SYSTEM" -eq 1 ]] && return 0
  local repos="/etc/apk/repositories"
  [[ -f "$repos" ]] || return 0
  if grep -q '^#.*community' "$repos"; then
    info "Enabling the Alpine community repository"
    sudo sed -i 's|^#\(.*/community\)|\1|' "$repos" \
      || warn "Could not enable the Alpine community repository."
  fi
}

ensure_pacman_db() {
  [[ "$FAMILY" == pacman ]] || return 0
  [[ "$SKIP_SYSTEM" -eq 1 ]] && return 0
  local sync_dir="/var/lib/pacman/sync"
  if [[ ! -d "$sync_dir" ]] || [[ -z "$(ls -A "$sync_dir" 2>/dev/null)" ]]; then
    warn "Pacman has no package database. Refreshing package lists without upgrading the system."
    sudo pacman -Sy --noconfirm || warn "pacman -Sy failed. Continuing."
  fi
}

update_indexes() {
  [[ "$SKIP_SYSTEM" -eq 1 ]] && return 0
  case "$FAMILY" in
    apt)
      sudo apt-get update || warn "apt-get update failed. Continuing."
      ;;
    apk)
      enable_alpine_community
      sudo apk update || warn "apk update failed. Continuing."
      ;;
    pacman)
      ensure_pacman_db
      ;;
    zypper)
      sudo zypper --non-interactive refresh || warn "zypper refresh failed. Continuing."
      ;;
    dnf)
      ;;
  esac
}

install_with_pm() {
  case "$FAMILY" in
    apt)
      sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y "$@"
      ;;
    dnf)
      # --skip-unavailable keeps one missing name (Starship on some Fedora
      # releases) from failing the rest of the transaction.
      sudo dnf install -y --skip-unavailable "$@"
      ;;
    pacman)
      sudo pacman -S --needed --noconfirm "$@"
      ;;
    zypper)
      sudo zypper --non-interactive install "$@"
      ;;
    apk)
      sudo apk add "$@"
      ;;
    *)
      return 1
      ;;
  esac
}

install_packages() {
  local -a pkgs=("$@")
  local pkg
  if [[ ${#pkgs[@]} -eq 0 ]]; then
    return 0
  fi
  if [[ "$SKIP_SYSTEM" -eq 1 ]]; then
    warn "No sudo. Skipping packages: ${pkgs[*]}"
    return 0
  fi

  if install_with_pm "${pkgs[@]}"; then
    return 0
  fi

  warn "Installing packages one at a time after a batch failure."
  for pkg in "${pkgs[@]}"; do
    if ! install_with_pm "$pkg"; then
      warn "Could not install ${pkg}. Continuing."
    fi
  done
}

package_list() {
  case "$FAMILY" in
    apt)
      local -a pkgs=(
        git
        openssh-client
        zsh
        neovim
        ripgrep
        fd-find
        fzf
        curl
        wget
        unzip
        ca-certificates
        xclip
        wl-clipboard
        bat
        zsh-autosuggestions
        zsh-syntax-highlighting
      )
      if apt-cache show zoxide >/dev/null 2>&1; then
        pkgs+=(zoxide)
      else
        warn "zoxide is unavailable from this apt repository."
      fi
      if apt-cache show eza >/dev/null 2>&1; then
        pkgs+=(eza)
      else
        warn "eza is unavailable from this apt repository."
      fi
      if apt-cache show starship >/dev/null 2>&1; then
        pkgs+=(starship)
      fi
      printf '%s\n' "${pkgs[@]}"
      ;;
    dnf)
      printf '%s\n' \
        git openssh-clients zsh neovim ripgrep fd-find fzf \
        curl wget unzip ca-certificates \
        zoxide eza starship \
        xclip wl-clipboard bat \
        zsh-autosuggestions zsh-syntax-highlighting
      ;;
    pacman)
      printf '%s\n' \
        git openssh zsh neovim ripgrep fd fzf \
        curl wget unzip ca-certificates \
        zoxide eza starship \
        xclip wl-clipboard bat \
        zsh-autosuggestions zsh-syntax-highlighting
      ;;
    zypper)
      # The default openSUSE repos do not ship the zsh plugin packages.
      warn "zsh-autosuggestions and zsh-syntax-highlighting are not in the default openSUSE repositories."
      printf '%s\n' \
        git openssh zsh neovim ripgrep fd fzf \
        curl wget unzip ca-certificates \
        zoxide eza starship \
        xclip wl-clipboard bat
      ;;
    apk)
      printf '%s\n' \
        git openssh-client zsh neovim ripgrep fd fzf \
        curl wget unzip ca-certificates \
        zoxide eza starship \
        xclip wl-clipboard bat \
        zsh-autosuggestions zsh-syntax-highlighting
      ;;
  esac
}

link_user_bin() {
  local name="$1"
  local target="$2"
  local target_path
  if command -v "$name" >/dev/null 2>&1; then
    return 0
  fi
  if ! command -v "$target" >/dev/null 2>&1; then
    return 0
  fi
  target_path="$(command -v "$target")"
  mkdir -p "${HOME}/.local/bin"
  ln -sfn "$target_path" "${HOME}/.local/bin/${name}"
}

install_starship_user() {
  if command -v starship >/dev/null 2>&1; then
    return 0
  fi
  if ! command -v curl >/dev/null 2>&1; then
    warn "curl is not available, so Starship was not installed."
    return 0
  fi
  info "Installing Starship into ~/.local/bin"
  mkdir -p "${HOME}/.local/bin"
  if ! curl -fsSL https://starship.rs/install.sh | sh -s -- -y -b "${HOME}/.local/bin"; then
    warn "Could not install Starship. The prompt stays the shell default until Starship is installed."
  fi
}

install_win32yank() {
  local url="https://github.com/equalsraf/win32yank/releases/download/v0.1.1/win32yank-x64.zip"
  local tmp exe
  if ! is_wsl; then
    return 0
  fi
  if command -v win32yank.exe >/dev/null 2>&1; then
    info "win32yank.exe is already installed"
    return 0
  fi
  if ! command -v curl >/dev/null 2>&1; then
    warn "curl is not available, so win32yank was not installed. WSL can still use clip.exe."
    return 0
  fi
  if ! command -v unzip >/dev/null 2>&1; then
    warn "unzip is not available, so win32yank was not installed. WSL can still use clip.exe."
    return 0
  fi

  info "Installing win32yank.exe into ~/.local/bin"
  tmp="$(mktemp -d)"
  if ! curl -fsSL -o "${tmp}/win32yank.zip" "$url"; then
    warn "Could not download win32yank. WSL can still use clip.exe."
    rm -rf "$tmp"
    return 0
  fi
  if ! unzip -oq "${tmp}/win32yank.zip" -d "$tmp"; then
    warn "Could not unpack win32yank. WSL can still use clip.exe."
    rm -rf "$tmp"
    return 0
  fi
  if ! command -v find >/dev/null 2>&1; then
    warn "find is not available, so win32yank was not installed. WSL can still use clip.exe."
    rm -rf "$tmp"
    return 0
  fi
  exe=""
  while IFS= read -r exe; do
    break
  done < <(find "$tmp" -type f -name 'win32yank.exe')
  if [[ -z "$exe" ]]; then
    warn "The win32yank archive did not contain win32yank.exe."
    rm -rf "$tmp"
    return 0
  fi
  mkdir -p "${HOME}/.local/bin"
  cp "$exe" "${HOME}/.local/bin/win32yank.exe"
  chmod 755 "${HOME}/.local/bin/win32yank.exe"
  rm -rf "$tmp"
}

save_prompt_style() {
  local style_file="${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/prompt-style"
  local style="oneline"
  local explicit=0

  if [[ -n "$PROMPT_FLAG" ]]; then
    style="$PROMPT_FLAG"
    explicit=1
  elif [[ -n "${DOTFILES_PROMPT:-}" ]]; then
    style="${DOTFILES_PROMPT}"
    explicit=1
  elif [[ -r "$style_file" ]]; then
    style="$(tr -d '[:space:]' < "$style_file")"
  fi

  if ! valid_prompt_style "$style"; then
    die "Unknown prompt style: ${style} (expected oneline or twoline)"
  fi

  mkdir -p "$(dirname "$style_file")"
  if [[ "$explicit" -eq 1 || ! -f "$style_file" ]]; then
    printf '%s\n' "$style" > "$style_file"
    info "Starship prompt style: ${style}"
  else
    info "Starship prompt style unchanged: ${style}"
  fi
}

fix_zsh_symlink() {
  info "Ensuring portable ~/.zshrc symlink"

  local target="${HOME}/.config/zsh/zshrc"

  [[ -f "$target" ]] || die "Missing ${target}"

  ln -sfn ".config/zsh/zshrc" "${HOME}/.zshrc"
}

set_default_shell() {
  local zsh_path=""
  local candidate

  for candidate in /usr/bin/zsh /bin/zsh /usr/local/bin/zsh; do
    if [[ -x "$candidate" ]] && grep -Fxq "$candidate" /etc/shells; then
      zsh_path="$candidate"
      break
    fi
  done

  if [[ -z "$zsh_path" ]]; then
    if command -v zsh >/dev/null 2>&1; then
      warn "Zsh is installed, but no valid Zsh path was found in /etc/shells."
      warn "Current Zsh executable: $(command -v zsh 2>/dev/null || echo unknown)"
    else
      warn "Zsh is not installed, so the default shell was left unchanged."
    fi
    return 0
  fi

  if [[ "${SHELL:-}" != "$zsh_path" ]]; then
    info "Setting Zsh as the default shell: ${zsh_path}"
    # Without a terminal, don't wait on a password prompt.
    if [[ -t 0 ]]; then
      if ! chsh -s "$zsh_path"; then
        warn "Could not change the default shell. Run: chsh -s ${zsh_path}"
      fi
    elif ! chsh -s "$zsh_path" </dev/null; then
      warn "Could not change the default shell. Run: chsh -s ${zsh_path}"
    fi
  else
    info "Zsh is already the default shell"
  fi
}

version_ge() {
  local lhs="$1"
  local rhs="$2"
  local IFS="."
  # shellcheck disable=SC2206
  local left=($lhs) right=($rhs)
  local i n x y
  n=${#left[@]}
  if ((${#right[@]} > n)); then
    n=${#right[@]}
  fi
  for ((i = 0; i < n; i++)); do
    x="${left[i]:-0}"
    y="${right[i]:-0}"
    x="${x%%[^0-9]*}"
    y="${y%%[^0-9]*}"
    x="${x:-0}"
    y="${y:-0}"
    if ((10#$x > 10#$y)); then
      return 0
    fi
    if ((10#$x < 10#$y)); then
      return 1
    fi
  done
  return 0
}

check_nvim_version() {
  local raw ver
  command -v nvim >/dev/null 2>&1 || return 0
  raw="$(nvim --version | awk 'NR==1 { print $2 }')"
  ver="${raw#v}"
  if [[ -z "$ver" ]] || ! version_ge "$ver" "0.10.0"; then
    warn "Neovim ${ver:-unknown} is older than 0.10. OSC 52 clipboard and this config need 0.10 or newer. The distro package was left in place."
  fi
}

verify() {
  info "Verifying tools"

  local failed=0

  check_tool() {
    local name="$1"
    shift
    local command_name
    for command_name in "$@"; do
      if command -v "$command_name" >/dev/null 2>&1; then
        printf '  ✓ %s (%s)\n' "$name" "$(command -v "$command_name")"
        return 0
      fi
    done
    printf '  ✗ %s\n' "$name"
    failed=1
  }

  report_optional() {
    local name="$1"
    shift
    local command_name
    for command_name in "$@"; do
      if command -v "$command_name" >/dev/null 2>&1; then
        printf '  ✓ %s (%s)\n' "$name" "$(command -v "$command_name")"
        return 0
      fi
    done
    printf '  - %s not installed\n' "$name"
  }

  check_tool "git" git
  check_tool "zsh" zsh
  check_tool "nvim" nvim
  check_tool "starship" starship
  check_tool "zoxide" zoxide
  check_tool "ripgrep" rg
  check_tool "fd" fd fdfind
  check_tool "fzf" fzf
  report_optional "xclip" xclip
  report_optional "wl-clipboard" wl-copy
  report_optional "bat" bat
  report_optional "eza" eza
  if is_wsl; then
    report_optional "win32yank" win32yank.exe
  fi

  if [[ -L "${HOME}/.zshrc" ]]; then
    printf '  ✓ ~/.zshrc -> %s\n' "$(readlink "${HOME}/.zshrc")"
  else
    printf '  ✗ ~/.zshrc is not a symlink\n'
    failed=1
  fi

  if ! command -v xclip >/dev/null 2>&1 && ! command -v wl-copy >/dev/null 2>&1; then
    if is_wsl && command -v win32yank.exe >/dev/null 2>&1; then
      :
    else
      warn "No xclip or wl-copy. Yank still uses OSC 52 when there is no display and Neovim is 0.10 or newer."
    fi
  fi

  if [[ $failed -ne 0 ]]; then
    warn "Setup completed, but some checks failed."
  fi
}

update_indexes

mapfile -t PACKAGE_NAMES < <(package_list)
install_packages "${PACKAGE_NAMES[@]}"

link_user_bin fd fdfind
link_user_bin bat batcat
install_starship_user
install_win32yank
save_prompt_style
fix_zsh_symlink
set_default_shell
check_nvim_version
verify

info "Setup complete"
printf '\nRun:\n  exec zsh\n'
