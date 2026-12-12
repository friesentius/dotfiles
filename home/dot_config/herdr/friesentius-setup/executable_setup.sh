#!/usr/bin/env bash
# Install the Herdr plugins this config expects. Chezmoi already deploys
# the config files. Herdr does not have to be running. When it is, this
# reloads its config after the plugins are installed.
set -euo pipefail

# herdr-revive v0.3.1 sets rust-version = 1.97.1 and uses Cargo edition 2024.
# Older compilers, including distro packages, fail the build immediately.
RUST_MIN=1.97.1

export PATH="$HOME/.cargo/bin:$HOME/.local/bin:$PATH"

if ! command -v herdr >/dev/null 2>&1; then
  printf 'Install Herdr and put it on PATH before running this script.\n' >&2
  exit 1
fi

if ! command -v python3 >/dev/null 2>&1; then
  printf 'python3 is required to read the Herdr plugin list.\n' >&2
  exit 1
fi

version_ge() {
  local left=$1 right=$2
  local IFS=.
  local -a lparts rparts
  local i=0 lnum rnum
  read -r -a lparts <<< "$left"
  read -r -a rparts <<< "$right"
  while [[ $i -lt ${#lparts[@]} || $i -lt ${#rparts[@]} ]]; do
    lnum=${lparts[$i]:-0}
    rnum=${rparts[$i]:-0}
    lnum=${lnum%%[^0-9]*}
    rnum=${rnum%%[^0-9]*}
    lnum=${lnum:-0}
    rnum=${rnum:-0}
    if ((10#$lnum > 10#$rnum)); then
      return 0
    fi
    if ((10#$lnum < 10#$rnum)); then
      return 1
    fi
    i=$((i + 1))
  done
  return 0
}

rustc_version() {
  rustc --version 2>/dev/null | awk 'NR==1 { print $2; exit }'
}

rust_is_new() {
  command -v rustc >/dev/null 2>&1 || return 1
  command -v cargo >/dev/null 2>&1 || return 1
  local have
  have=$(rustc_version)
  [[ -n $have ]] || return 1
  version_ge "$have" "$RUST_MIN"
}

download() {
  local url=$1 dest=$2
  if curl -fsSL --retry 2 --retry-delay 2 --connect-timeout 20 --max-time 300 -o "$dest" "$url"; then
    return 0
  fi
  curl -4 -fsSL --retry 2 --retry-delay 2 --connect-timeout 20 --max-time 300 -o "$dest" "$url"
}

install_rustup() {
  local installer
  installer=$(mktemp)
  if ! download https://sh.rustup.rs "$installer"; then
    rm -f "$installer"
    printf 'Could not download rustup. Install Rust %s or newer from https://rustup.rs and run this script again.\n' "$RUST_MIN" >&2
    exit 1
  fi
  sh "$installer" -y --default-toolchain stable --profile minimal
  rm -f "$installer"
  if [[ -f $HOME/.cargo/env ]]; then
    # shellcheck disable=SC1091
    source "$HOME/.cargo/env"
  fi
  export PATH="$HOME/.cargo/bin:$PATH"
}

ensure_rust() {
  if rust_is_new; then
    return 0
  fi
  local have=""
  if command -v rustc >/dev/null 2>&1; then
    have=$(rustc_version)
  fi
  if [[ -n $have ]]; then
    printf 'Herdr plugins need Rust %s or newer (found rustc %s).\n' "$RUST_MIN" "$have"
  else
    printf 'Herdr plugins need Rust %s or newer.\n' "$RUST_MIN"
  fi
  if command -v rustup >/dev/null 2>&1; then
    printf 'Installing the stable Rust toolchain with rustup.\n'
    rustup toolchain install stable --profile minimal --no-self-update
    export RUSTUP_TOOLCHAIN=stable
    local rustup_bin
    rustup_bin=$(dirname "$(command -v rustup)")
    export PATH="$rustup_bin:$PATH"
    hash -r
  else
    if ! command -v curl >/dev/null 2>&1; then
      printf 'curl is not available. Install Rust %s or newer from https://rustup.rs and run this script again.\n' "$RUST_MIN" >&2
      exit 1
    fi
    printf 'Installing stable Rust with rustup.\n'
    install_rustup
    export RUSTUP_TOOLCHAIN=stable
    hash -r
  fi
  if ! rust_is_new; then
    printf 'Rust %s or newer is still not on PATH.\n' "$RUST_MIN" >&2
    exit 1
  fi
  printf 'Using rustc %s.\n' "$(rustc_version)"
}

ensure_rust

if ! installed=$(herdr plugin list --json); then
  printf 'herdr plugin list failed.\n' >&2
  exit 1
fi

plugin_matches() {
  local id=$1 revision=$2
  PLUGIN_ID=$id PLUGIN_REV=$revision python3 -c '
import json, os, sys
data = json.load(sys.stdin)
want_id = os.environ["PLUGIN_ID"]
want_rev = os.environ["PLUGIN_REV"]
for plugin in data.get("result", {}).get("plugins", []):
    if plugin.get("plugin_id") != want_id:
        continue
    source = plugin.get("source") or {}
    if source.get("requested_ref") == want_rev or source.get("resolved_commit") == want_rev:
        sys.exit(0)
    sys.exit(2)
sys.exit(1)
' <<< "$installed"
}

failed=0
install_plugin() {
  local id=$1 repository=$2 revision=$3
  local status=0
  plugin_matches "$id" "$revision" || status=$?
  if [[ $status -eq 0 ]]; then
    printf 'already installed: %s at %s\n' "$id" "$revision"
    return 0
  fi
  if [[ $status -eq 2 ]]; then
    printf 'updating %s to %s\n' "$id" "$revision"
  else
    printf 'installing %s\n' "$id"
  fi
  if ! herdr plugin install "$repository" --yes --ref "$revision"; then
    printf 'Failed to install %s.\n' "$id" >&2
    failed=1
  fi
}

install_plugin cantona.herdr-revive cantona/herdr-revive v0.3.1
install_plugin chmarax.gitview ChmaraX/herdr-gitview ec167de276ce591a041a460c39027fcf7e0c73cd
install_plugin chmarax.herdr-nvim ChmaraX/herdr-nvim 7c6af25a9344cd01c7e20f6ff0305fc7753ade6b
install_plugin herdr-last lmilojevicc/herdr-last f2b19df23464cc4662d917d77410fea05480f102
install_plugin herdr-navigator thanhdat77/herdr-navigator v0.3.3
install_plugin herdr-splits lmilojevicc/herdr-splits.nvim 4556fc0e7d4895fd8c86a1727dd9104c39e6e7d4
install_plugin herdr-spreader yuk1ty/herdr-spreader 1e2d1b082e6436a280594da15eecf228b17f45b5

reload_status=0
reload=$(herdr server reload-config 2>&1) || reload_status=$?
if [[ $reload_status -eq 0 ]]; then
  printf 'Reloaded Herdr config.\n'
elif printf '%s\n' "$reload" | grep -q server_not_running; then
  printf 'Herdr is not running. Installed plugins load the next time it starts.\n'
else
  printf '%s\n' "$reload" >&2
  failed=1
fi

exit "$failed"
