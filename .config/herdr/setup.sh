#!/usr/bin/env bash
set -euo pipefail

export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"
source_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
config_dir=${XDG_CONFIG_HOME:-$HOME/.config}/herdr

if ! command -v herdr >/dev/null; then
    echo "Install Herdr and put it on PATH before running this script." >&2
    exit 1
fi
if ! installed=$(herdr plugin list); then
    echo "Start Herdr, then run this script from a terminal in that session." >&2
    exit 1
fi

copy_config() {
    local file=$1 mode=$2 target="$config_dir/$1"
    if [[ -e "$target" || -L "$target" ]]; then
        if ! cmp -s -- "$source_dir/$file" "$target"; then
            printf 'Keeping existing %s\n' "$target" >&2
        fi
        return
    fi
    install -D -m "$mode" -- "$source_dir/$file" "$target"
}

copy_config config.toml 600
copy_config friesentius-setup/layout-picker.sh 700
copy_config friesentius-setup/status.sh 700
for template in "$source_dir"/friesentius-setup/templates/*.yaml; do
    copy_config "friesentius-setup/templates/${template##*/}" 600
done
copy_config plugins/config/cantona.herdr-revive/config.toml 600
copy_config plugins/config/chmarax.herdr-nvim/herdr-splits.conf 600
copy_config plugins/config/herdr-navigator/config.toml 600
copy_config plugins/config/herdr-splits/herdr-splits.conf 600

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
