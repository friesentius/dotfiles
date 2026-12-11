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
if [[ $choice == docker ]] && ! docker info >/dev/null 2>&1; then
    read -r -p 'Docker is unavailable in this session. Press Enter to close.'
    exit 1
fi
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
binary=$("$herdr_bin" plugin list --plugin herdr-spreader --json | python3 -c '
import json, pathlib, sys
plugins = json.load(sys.stdin)["result"]["plugins"]
if len(plugins) != 1 or not plugins[0]["enabled"]:
    sys.exit("Activate the Spreader plugin first.")
print(pathlib.Path(plugins[0]["plugin_root"]) / "target/release/herdr-spreader")
')
python3 - "$base/templates/$choice.yaml" "$scratch/layout.yaml" "$root" "$choice" <<'PY'
import json,os,pathlib,sys,time
src,dst,root,choice=sys.argv[1:]; dst=pathlib.Path(dst)
name=choice+'-'+(pathlib.Path(root).name or 'root')+'-'+str(time.time_ns())[-9:]
text=pathlib.Path(src).read_text().replace('__NAME__',json.dumps(name)).replace('__ROOT__',json.dumps(root))
tmp=dst.with_suffix('.tmp');tmp.write_text(text);os.replace(tmp,dst)
PY
"$binary" apply --file "$scratch/layout.yaml" || { read -r -p 'Apply failed; press Enter to close'; exit 1; }
