#!/usr/bin/env bash

# Bootstrap every tool these dotfiles use. Safe to re-run.
# Distro packages are preferred when they exist and are new enough.
# Otherwise an official upstream release is installed into ~/.local/bin
# (zsh plugins are cloned into ~/.local/share/zsh). Those fallbacks do not
# need sudo. If sudo is missing, system packages are skipped and the
# fallbacks still run.
#
#   setup.sh [--prompt oneline|twoline] | setup.sh --herdr
#
# DOTFILES_PROMPT=oneline|twoline is the same choice for this run.
# A choice saved in ~/.config/dotfiles/prompt-style is kept when neither is set.
# The default, when nothing is saved yet, is oneline.

set -euo pipefail

PROMPT_FLAG=""
INSTALL_LOG=""
SKIP_LOG=""
FAIL_LOG=""
FAIL_COUNT=0

NVIM_VERSION="v0.13.0"
FZF_VERSION="0.75.0"
FD_VERSION="10.5.2"
BAT_VERSION="0.27.0"
RG_VERSION="16.0.0"
EZA_VERSION="0.23.5"
ZOXIDE_VERSION="0.11.0"
NODE_VERSION="22.21.0"
FZF_MIN="0.48.0"
NVIM_MIN="0.10.0"

usage() {
  cat <<'EOF'
Usage: setup.sh [--prompt oneline|twoline] | setup.sh --herdr

Installs every tool these dotfiles use on apt, dnf, pacman, zypper, and apk.
Safe to re-run. A tool that is already installed and new enough is skipped.
If the distro package is missing or too old, the official upstream release is
installed into ~/.local/bin without sudo. If sudo itself is missing, system
packages are skipped and those fallbacks still run.

  --herdr                    Set up Herdr in a running local Herdr session.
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

note_install() {
  INSTALL_LOG+="  - $1"$'\n'
  info "Installed: $1"
}

note_skip() {
  SKIP_LOG+="  - $1"$'\n'
}

note_fail() {
  FAIL_COUNT=$((FAIL_COUNT + 1))
  FAIL_LOG+="  - $1"$'\n'
  warn "Failed: $1"
}

valid_prompt_style() {
  case "$1" in
    oneline | twoline) return 0 ;;
    *) return 1 ;;
  esac
}

if [[ ${1:-} == --herdr ]]; then
  [[ $# -eq 1 ]] || die "--herdr runs on its own. Use --help for usage."
  if [[ $EUID -eq 0 ]]; then
    die "Run this script as your normal user, not root."
  fi
  script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
  exec bash "$script_dir/../herdr/setup.sh"
fi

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

case "$(uname -m)" in
  x86_64 | amd64) CPU="x86_64" ;;
  aarch64 | arm64) CPU="aarch64" ;;
  *) CPU="$(uname -m)" ;;
esac

if [[ -f /etc/alpine-release ]] || { command -v ldd >/dev/null 2>&1 && ldd --version 2>&1 | grep -qi musl; }; then
  LIBC="musl"
else
  LIBC="gnu"
fi

info "Distribution family: ${FAMILY} (${ID:-unknown}), arch ${CPU}, libc ${LIBC}"

SKIP_SYSTEM=0
if command -v sudo >/dev/null 2>&1 && sudo -v; then
  :
else
  SKIP_SYSTEM=1
  warn "sudo is unavailable. System packages will be skipped. User-level installs still run."
fi

mkdir -p "${HOME}/.local/bin"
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
    dnf) ;;
  esac
}

install_with_pm() {
  case "$FAMILY" in
    apt)
      sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y "$@"
      ;;
    dnf)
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

refresh_links() {
  local target_path
  if ! command -v fd >/dev/null 2>&1 && command -v fdfind >/dev/null 2>&1; then
    target_path="$(command -v fdfind)"
    ln -sfn "$target_path" "${HOME}/.local/bin/fd"
  fi
  if ! command -v bat >/dev/null 2>&1 && command -v batcat >/dev/null 2>&1; then
    target_path="$(command -v batcat)"
    ln -sfn "$target_path" "${HOME}/.local/bin/bat"
  fi
  hash -r
}

tool_version() {
  local cmd="$1"
  local raw=""
  case "$cmd" in
    nvim)
      raw="$(nvim --version 2>/dev/null | awk 'NR==1 { print $2 }' || true)"
      raw="${raw#v}"
      ;;
    fzf)
      raw="$(fzf --version 2>/dev/null | awk '{ print $1 }' || true)"
      ;;
    *)
      raw="$("$cmd" --version 2>/dev/null | awk 'NR==1 { print; exit }' || true)"
      ;;
  esac
  printf '%s\n' "$raw"
}

tool_ok() {
  local cmd="$1"
  local min="${2:-}"
  local ver
  refresh_links
  command -v "$cmd" >/dev/null 2>&1 || return 1
  if [[ "$cmd" == "fzf" ]] && ! fzf --zsh >/dev/null 2>&1; then
    return 1
  fi
  if [[ -z "$min" ]]; then
    return 0
  fi
  ver="$(tool_version "$cmd")"
  [[ -n "$ver" ]] && version_ge "$ver" "$min"
}

try_package() {
  local pkg="$1"
  [[ "$SKIP_SYSTEM" -eq 0 ]] || return 1
  [[ -n "$pkg" ]] || return 1
  install_with_pm "$pkg"
}

command_ready() {
  local cmd="$1"
  command -v "$cmd" >/dev/null 2>&1 || return 1
  # BusyBox unzip is on PATH but does not implement `unzip -v`.
  if [[ "$cmd" == "unzip" ]]; then
    unzip -v >/dev/null 2>&1
    return
  fi
  return 0
}

ensure_command() {
  local cmd="$1"
  local pkg="$2"
  refresh_links
  if command_ready "$cmd"; then
    note_skip "${cmd} already installed ($(command -v "$cmd"))"
    return 0
  fi
  if [[ "$SKIP_SYSTEM" -eq 1 ]]; then
    note_fail "${cmd} (not installed, and sudo is unavailable)"
    return 1
  fi
  if try_package "$pkg" && { hash -r; command_ready "$cmd"; }; then
    note_install "${cmd} from package ${pkg}"
    return 0
  fi
  note_fail "${cmd} (package ${pkg})"
  return 1
}

download() {
  local url="$1"
  local dest="$2"
  command -v curl >/dev/null 2>&1 || return 1
  curl -fL --retry 3 --retry-delay 2 -o "$dest" "$url"
}

find_named() {
  local root="$1"
  local name="$2"
  local found=""
  while IFS= read -r found; do
    printf '%s\n' "$found"
    return 0
  done < <(find "$root" -type f -name "$name")
  return 1
}

install_bin_from_url() {
  local url="$1"
  local bin="$2"
  local tmp archive
  tmp="$(mktemp -d)"
  if [[ "$url" == *.tar.xz ]]; then
    archive="${tmp}/archive.tar.xz"
  else
    archive="${tmp}/archive.tar.gz"
  fi
  if ! download "$url" "$archive"; then
    rm -rf "$tmp"
    return 1
  fi
  if [[ "$archive" == *.tar.xz ]]; then
    tar -C "$tmp" -xJf "$archive" || {
      rm -rf "$tmp"
      return 1
    }
  else
    tar -C "$tmp" -xzf "$archive" || {
      rm -rf "$tmp"
      return 1
    }
  fi
  local found
  if ! found="$(find_named "$tmp" "$bin")"; then
    rm -rf "$tmp"
    return 1
  fi
  cp "$found" "${HOME}/.local/bin/${bin}"
  chmod 755 "${HOME}/.local/bin/${bin}"
  rm -rf "$tmp"
  hash -r
  if ! "${HOME}/.local/bin/${bin}" --version >/dev/null 2>&1; then
    rm -f "${HOME}/.local/bin/${bin}"
    return 1
  fi
}

rust_target() {
  local libc="$1"
  printf '%s-unknown-linux-%s\n' "$CPU" "$libc"
}

ensure_tool() {
  local cmd="$1"
  local min="$2"
  local pkg="$3"
  local url="$4"
  if tool_ok "$cmd" "$min"; then
    note_skip "${cmd} $(tool_version "$cmd") already new enough"
    return 0
  fi
  if try_package "$pkg"; then
    hash -r
    if tool_ok "$cmd" "$min"; then
      note_install "${cmd} $(tool_version "$cmd") from package ${pkg}"
      return 0
    fi
  fi
  if [[ -n "$url" ]] && install_bin_from_url "$url" "$cmd" && tool_ok "$cmd" "$min"; then
    note_install "${cmd} $(tool_version "$cmd") from upstream into ~/.local/bin"
    return 0
  fi
  note_fail "${cmd}"
  return 1
}

fd_url() {
  printf 'https://github.com/sharkdp/fd/releases/download/v%s/fd-v%s-%s.tar.gz\n' \
    "$FD_VERSION" "$FD_VERSION" "$(rust_target "$LIBC")"
}

bat_url() {
  printf 'https://github.com/sharkdp/bat/releases/download/v%s/bat-v%s-%s.tar.gz\n' \
    "$BAT_VERSION" "$BAT_VERSION" "$(rust_target "$LIBC")"
}

rg_url() {
  printf 'https://github.com/BurntSushi/ripgrep/releases/download/%s/ripgrep-%s-%s.tar.gz\n' \
    "$RG_VERSION" "$RG_VERSION" "$(rust_target "$LIBC")"
}

eza_url() {
  local target
  target="$(rust_target "$LIBC")"
  # eza publishes a musl build for x86_64 only.
  if [[ "$LIBC" == "musl" && "$CPU" == "aarch64" ]]; then
    target="$(rust_target gnu)"
  fi
  printf 'https://github.com/eza-community/eza/releases/download/v%s/eza_%s.tar.gz\n' \
    "$EZA_VERSION" "$target"
}

zoxide_url() {
  # Upstream ships a static musl build for Linux.
  printf 'https://github.com/ajeetdsouza/zoxide/releases/download/v%s/zoxide-%s-%s.tar.gz\n' \
    "$ZOXIDE_VERSION" "$ZOXIDE_VERSION" "$(rust_target musl)"
}

fzf_url() {
  local arch="amd64"
  [[ "$CPU" == "aarch64" ]] && arch="arm64"
  printf 'https://github.com/junegunn/fzf/releases/download/v%s/fzf-%s-linux_%s.tar.gz\n' \
    "$FZF_VERSION" "$FZF_VERSION" "$arch"
}

install_neovim_upstream() {
  local arch="x86_64"
  [[ "$CPU" == "aarch64" ]] && arch="arm64"
  local url="https://github.com/neovim/neovim/releases/download/${NVIM_VERSION}/nvim-linux-${arch}.tar.gz"
  local tmp="${HOME}/.local/lib"
  local archive
  mkdir -p "$tmp"
  archive="$(mktemp)"
  if ! download "$url" "$archive"; then
    rm -f "$archive"
    return 1
  fi
  rm -rf "${tmp}/nvim-linux" "${tmp}/nvim-linux-${arch}"
  if ! tar -C "$tmp" -xzf "$archive"; then
    rm -f "$archive"
    return 1
  fi
  rm -f "$archive"
  if [[ ! -d "${tmp}/nvim-linux-${arch}" ]]; then
    return 1
  fi
  mv "${tmp}/nvim-linux-${arch}" "${tmp}/nvim-linux"
  ln -sfn "${tmp}/nvim-linux/bin/nvim" "${HOME}/.local/bin/nvim"
  hash -r
  if ! nvim --version >/dev/null 2>&1; then
    rm -f "${HOME}/.local/bin/nvim"
    return 1
  fi
}

ensure_neovim() {
  local pkg="neovim"
  if tool_ok nvim "$NVIM_MIN"; then
    note_skip "nvim $(tool_version nvim) already new enough"
    return 0
  fi
  if try_package "$pkg"; then
    hash -r
    if tool_ok nvim "$NVIM_MIN"; then
      note_install "nvim $(tool_version nvim) from package ${pkg}"
      return 0
    fi
  fi
  if [[ "$LIBC" == "musl" ]]; then
    note_fail "nvim >= ${NVIM_MIN} (distro package is too old, and the upstream build is glibc-only)"
    return 1
  fi
  info "Installing Neovim ${NVIM_VERSION} from upstream"
  if install_neovim_upstream && tool_ok nvim "$NVIM_MIN"; then
    note_install "nvim $(tool_version nvim) from upstream into ~/.local"
    return 0
  fi
  note_fail "nvim >= ${NVIM_MIN}"
  return 1
}

ensure_starship() {
  if command -v starship >/dev/null 2>&1; then
    note_skip "starship already installed ($(command -v starship))"
    return 0
  fi
  if try_package starship; then
    hash -r
    if command -v starship >/dev/null 2>&1; then
      note_install "starship from package starship"
      return 0
    fi
  fi
  if ! command -v curl >/dev/null 2>&1; then
    note_fail "starship (curl is not available)"
    return 1
  fi
  info "Installing Starship from the official installer"
  if curl -fsSL https://starship.rs/install.sh | sh -s -- -y -b "${HOME}/.local/bin"; then
    hash -r
    if command -v starship >/dev/null 2>&1; then
      note_install "starship from the official installer into ~/.local/bin"
      return 0
    fi
  fi
  note_fail "starship"
  return 1
}

ensure_build_tools() {
  if command -v gcc >/dev/null 2>&1 && command -v make >/dev/null 2>&1; then
    note_skip "gcc and make already installed"
    return 0
  fi
  if [[ "$SKIP_SYSTEM" -eq 1 ]]; then
    note_fail "gcc and make (no sudo, needed to compile treesitter and telescope-fzf-native)"
    return 1
  fi
  local ok=0
  case "$FAMILY" in
    apt)
      try_package build-essential && ok=1
      ;;
    apk)
      try_package build-base && ok=1
      ;;
    *)
      try_package gcc || true
      try_package make || true
      ok=1
      ;;
  esac
  hash -r
  if command -v gcc >/dev/null 2>&1 && command -v make >/dev/null 2>&1; then
    note_install "gcc and make"
    return 0
  fi
  if [[ "$ok" -eq 0 ]]; then
    note_fail "gcc and make"
  else
    note_fail "gcc and make (packages installed but the compilers are not on PATH)"
  fi
  return 1
}

find_plugin() {
  local name="$1"
  local file="$2"
  local candidate
  for candidate in \
    "/usr/share/${name}/${file}" \
    "/usr/share/zsh/plugins/${name}/${file}" \
    "${HOME}/.local/share/zsh/${name}/${file}"; do
    if [[ -r "$candidate" ]]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

ensure_plugin() {
  local name="$1"
  local file="$2"
  local url="$3"
  local pkg="$4"
  local existing dest
  if existing="$(find_plugin "$name" "$file")"; then
    note_skip "${name} (${existing})"
    return 0
  fi
  if [[ "$SKIP_SYSTEM" -eq 0 ]]; then
    try_package "$pkg" || true
    if existing="$(find_plugin "$name" "$file")"; then
      note_install "${name} from package ${pkg}"
      return 0
    fi
  fi
  if ! command -v git >/dev/null 2>&1; then
    note_fail "${name} (git is not available to clone it)"
    return 1
  fi
  dest="${HOME}/.local/share/zsh/${name}"
  rm -rf "$dest"
  info "Cloning ${name}"
  if GIT_TERMINAL_PROMPT=0 git clone --depth 1 "$url" "$dest" && [[ -r "${dest}/${file}" ]]; then
    note_install "${name} cloned to ${dest}"
    return 0
  fi
  note_fail "${name}"
  return 1
}

ensure_node() {
  refresh_links
  if command -v node >/dev/null 2>&1 && command -v npm >/dev/null 2>&1 \
    && node --version >/dev/null 2>&1 && npm --version >/dev/null 2>&1; then
    note_skip "node $(node --version 2>/dev/null || true) and npm already installed"
    return 0
  fi
  if [[ "$SKIP_SYSTEM" -eq 0 ]]; then
    case "$FAMILY" in
      apt | apk)
        try_package nodejs || true
        try_package npm || true
        ;;
      *)
        try_package nodejs || true
        try_package npm || true
        ;;
    esac
    hash -r
    if command -v node >/dev/null 2>&1 && command -v npm >/dev/null 2>&1 \
      && node --version >/dev/null 2>&1 && npm --version >/dev/null 2>&1; then
      note_install "node $(node --version 2>/dev/null || true) from packages"
      return 0
    fi
  fi
  if [[ "$LIBC" == "musl" ]]; then
    note_fail "node and npm (no distro package, and the upstream build is glibc-only)"
    return 1
  fi
  if [[ "$CPU" != "x86_64" && "$CPU" != "aarch64" ]]; then
    note_fail "node (no upstream build for ${CPU})"
    return 1
  fi
  local node_arch="x64"
  [[ "$CPU" == "aarch64" ]] && node_arch="arm64"
  local url="https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-${node_arch}.tar.xz"
  local tmp archive dest
  if ! command -v xz >/dev/null 2>&1 && [[ "$SKIP_SYSTEM" -eq 0 ]]; then
    local xz_pkg="xz"
    [[ "$FAMILY" == "apt" ]] && xz_pkg="xz-utils"
    try_package "$xz_pkg" || true
    hash -r
  fi
  tmp="$(mktemp -d)"
  archive="${tmp}/node.tar.xz"
  info "Installing Node.js ${NODE_VERSION} from upstream"
  if ! download "$url" "$archive" || ! tar -C "$tmp" -xJf "$archive"; then
    rm -rf "$tmp"
    note_fail "node and npm"
    return 1
  fi
  dest="${HOME}/.local/lib/node"
  rm -rf "$dest"
  mkdir -p "${HOME}/.local/lib"
  mv "${tmp}/node-v${NODE_VERSION}-linux-${node_arch}" "$dest"
  rm -rf "$tmp"
  ln -sfn "${dest}/bin/node" "${HOME}/.local/bin/node"
  ln -sfn "${dest}/bin/npm" "${HOME}/.local/bin/npm"
  ln -sfn "${dest}/bin/npx" "${HOME}/.local/bin/npx"
  hash -r
  if command -v node >/dev/null 2>&1 && command -v npm >/dev/null 2>&1 \
    && node --version >/dev/null 2>&1 && npm --version >/dev/null 2>&1; then
    note_install "node $(node --version) from upstream into ~/.local"
    return 0
  fi
  note_fail "node and npm"
  return 1
}

install_win32yank() {
  local url="https://github.com/equalsraf/win32yank/releases/download/v0.1.1/win32yank-x64.zip"
  local tmp exe
  if ! is_wsl; then
    return 0
  fi
  if command -v win32yank.exe >/dev/null 2>&1; then
    note_skip "win32yank.exe already installed"
    return 0
  fi
  if ! command -v curl >/dev/null 2>&1 || ! command -v unzip >/dev/null 2>&1; then
    note_fail "win32yank (curl and unzip are required)"
    return 1
  fi
  info "Installing win32yank.exe into ~/.local/bin"
  tmp="$(mktemp -d)"
  if ! download "$url" "${tmp}/win32yank.zip" || ! unzip -oq "${tmp}/win32yank.zip" -d "$tmp"; then
    rm -rf "$tmp"
    note_fail "win32yank"
    return 1
  fi
  if ! exe="$(find_named "$tmp" "win32yank.exe")"; then
    rm -rf "$tmp"
    note_fail "win32yank (archive layout)"
    return 1
  fi
  cp "$exe" "${HOME}/.local/bin/win32yank.exe"
  chmod 755 "${HOME}/.local/bin/win32yank.exe"
  rm -rf "$tmp"
  note_install "win32yank.exe into ~/.local/bin"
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

  for candidate in /usr/bin/zsh /bin/zsh /usr/local/bin/zsh "${HOME}/.local/bin/zsh"; do
    if [[ -x "$candidate" ]] && grep -Fxq "$candidate" /etc/shells; then
      zsh_path="$candidate"
      break
    fi
  done

  if [[ -z "$zsh_path" ]]; then
    if command -v zsh >/dev/null 2>&1; then
      warn "Zsh is installed, but no valid Zsh path was found in /etc/shells."
    else
      warn "Zsh is not installed, so the default shell was left unchanged."
    fi
    return 0
  fi

  if [[ "${SHELL:-}" != "$zsh_path" ]]; then
    info "Setting Zsh as the default shell: ${zsh_path}"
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

show_run() {
  local label="$1"
  shift
  local out
  if out="$("$@" 2>&1)"; then
    printf '  ✓ %s: %s\n' "$label" "$(printf '%s\n' "$out" | awk 'NR==1 { print }')"
    return 0
  fi
  printf '  ✗ %s failed to run\n' "$label"
  return 1
}

print_summary() {
  printf '\n\033[1;34m==>\033[0m Summary\n'
  printf '\nInstalled:\n'
  if [[ -n "$INSTALL_LOG" ]]; then
    printf '%s' "$INSTALL_LOG"
  else
    printf '  (none)\n'
  fi
  printf '\nSkipped:\n'
  if [[ -n "$SKIP_LOG" ]]; then
    printf '%s' "$SKIP_LOG"
  else
    printf '  (none)\n'
  fi
  printf '\nFailed:\n'
  if [[ -n "$FAIL_LOG" ]]; then
    printf '%s' "$FAIL_LOG"
  else
    printf '  (none)\n'
  fi
}

fd_pkg="fd"
rg_pkg="ripgrep"
if [[ "$FAMILY" == "apt" || "$FAMILY" == "dnf" ]]; then
  fd_pkg="fd-find"
fi

update_indexes

if [[ "$SKIP_SYSTEM" -eq 0 ]]; then
  try_package ca-certificates || warn "Could not install ca-certificates. HTTPS downloads may fail."
fi

ensure_command curl curl || true
ensure_command git git || true
ensure_command unzip unzip || true
ensure_command tar tar || true
ensure_build_tools || true

ensure_tool fd "" "$fd_pkg" "$(fd_url)" || true
ensure_tool rg "" "$rg_pkg" "$(rg_url)" || true
ensure_tool bat "" bat "$(bat_url)" || true
ensure_tool eza "" eza "$(eza_url)" || true
ensure_tool zoxide "" zoxide "$(zoxide_url)" || true
ensure_tool fzf "$FZF_MIN" fzf "$(fzf_url)" || true
ensure_neovim || true
ensure_starship || true
ensure_command zsh zsh || true
ensure_tool xclip "" xclip "" || true
ensure_tool wl-copy "" wl-clipboard "" || true

ensure_plugin zsh-autosuggestions zsh-autosuggestions.zsh \
  https://github.com/zsh-users/zsh-autosuggestions.git zsh-autosuggestions || true
ensure_plugin zsh-syntax-highlighting zsh-syntax-highlighting.zsh \
  https://github.com/zsh-users/zsh-syntax-highlighting.git zsh-syntax-highlighting || true

ensure_node || true
install_win32yank || true

save_prompt_style
fix_zsh_symlink
set_default_shell

info "Checking that each tool runs"
show_run git git --version || true
show_run curl curl --version || true
show_run unzip unzip -v || true
show_run gcc gcc --version || true
show_run make make --version || true
show_run zsh zsh --version || true
show_run nvim nvim --version || true
show_run fzf fzf --version || true
show_run "fzf --zsh" fzf --zsh || true
show_run fd fd --version || true
show_run rg rg --version || true
show_run bat bat --version || true
show_run eza eza --version || true
show_run zoxide zoxide --version || true
show_run starship starship --version || true
show_run xclip xclip -version || true
show_run wl-copy wl-copy --version || true
show_run node node --version || true
show_run npm npm --version || true
if find_plugin zsh-autosuggestions zsh-autosuggestions.zsh >/dev/null; then
  printf '  ✓ zsh-autosuggestions\n'
else
  printf '  ✗ zsh-autosuggestions missing\n'
fi
if find_plugin zsh-syntax-highlighting zsh-syntax-highlighting.zsh >/dev/null; then
  printf '  ✓ zsh-syntax-highlighting\n'
else
  printf '  ✗ zsh-syntax-highlighting missing\n'
fi

print_summary

if [[ "$FAIL_COUNT" -ne 0 ]]; then
  warn "Setup finished with ${FAIL_COUNT} failure(s)."
  exit 1
fi

info "Setup complete"
printf '\nRun:\n  exec zsh\n'
