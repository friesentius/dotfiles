#!/usr/bin/env bash
# Install the Herdr plugins this config expects. Run it from a terminal
# inside a Herdr session. Chezmoi already deploys the config files.
set -euo pipefail

export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"

if ! command -v herdr >/dev/null 2>&1; then
  printf 'Install Herdr and put it on PATH before running this script.\n' >&2
  exit 1
fi

if ! installed=$(herdr plugin list); then
  printf 'Start Herdr, then run this script from a terminal in that session.\n' >&2
  exit 1
fi

install_plugin() {
  local id=$1 repository=$2 revision=$3
  if ! grep -Fqw -- "$id" <<< "$installed"; then
    herdr plugin install --yes --ref "$revision" "$repository"
  fi
}

install_plugin cantona.herdr-revive cantona/herdr-revive v0.3.1
install_plugin chmarax.gitview ChmaraX/herdr-gitview ec167de276ce591a041a460c39027fcf7e0c73cd
install_plugin chmarax.herdr-nvim ChmaraX/herdr-nvim 7c6af25a9344cd01c7e20f6ff0305fc7753ade6b
install_plugin herdr-last lmilojevicc/herdr-last f2b19df23464cc4662d917d77410fea05480f102
install_plugin herdr-navigator thanhdat77/herdr-navigator v0.3.3
install_plugin herdr-splits lmilojevicc/herdr-splits.nvim 4556fc0e7d4895fd8c86a1727dd9104c39e6e7d4
install_plugin herdr-spreader yuk1ty/herdr-spreader 1e2d1b082e6436a280594da15eecf228b17f45b5

herdr server reload-config
