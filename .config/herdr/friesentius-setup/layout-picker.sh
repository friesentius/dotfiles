#!/usr/bin/env bash
set -euo pipefail
export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"
base=$(cd -- "$(dirname -- "$0")" && pwd)
herdr_bin=${HERDR_BIN_PATH:-herdr}
choice=$(printf '%s\n' development ai-development administration docker terminal | fzf --prompt='Workspace template > ' --height=100% --reverse) || exit 0
root=${HERDR_ACTIVE_PANE_CWD:-$PWD}
read -r -e -i "$root" -p 'Workspace root: ' root || exit 0
[[ -d $root ]] || { printf 'Not a directory: %s\n' "$root"; read -r -p 'Press Enter to close'; exit 1; }
root=$(cd -- "$root" && pwd -P)
dir=$("$herdr_bin" plugin config-dir herdr-spreader)
# Spreader's plugin action reads config.yaml; keep prior active YAML separately.
[[ ! -L $dir/config.yaml ]] || { echo 'Refusing to replace a symlink'; exit 1; }
[[ ! -f $dir/config.yaml ]] || cp -p -- "$dir/config.yaml" "$dir/config.yaml.previous"
python3 - "$base/templates/$choice.yaml" "$dir/config.yaml" "$root" "$choice" <<'PY'
import json,os,pathlib,sys,time
src,dst,root,choice=sys.argv[1:]; dst=pathlib.Path(dst)
name=choice+'-'+(pathlib.Path(root).name or 'root')+'-'+str(time.time_ns())[-9:]
text=pathlib.Path(src).read_text().replace('__NAME__',json.dumps(name)).replace('__ROOT__',json.dumps(root))
tmp=dst.with_suffix('.tmp');tmp.write_text(text);os.replace(tmp,dst)
PY
"$herdr_bin" plugin action invoke herdr-spreader.apply || { read -r -p 'Apply failed; press Enter to close'; exit 1; }
