#!/bin/sh
# The bootstrap must finish when xclip and wl-clipboard cannot be installed.
set -eu

repo=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

python3 - "$repo/home/run_onchange_after_bootstrap.sh.tmpl" "$tmp/bootstrap.sh" << 'PY'
import pathlib, sys
src, dst = sys.argv[1:]
text = pathlib.Path(src).read_text()
lines = text.splitlines(True)
body = []
started = False
for line in lines:
    if not started:
        if line.startswith("#!"):
            started = True
        else:
            continue
    body.append(line)
rendered = "".join(body)
rendered = rendered.replace('{{ $style | quote }}', '"oneline"')
rendered = rendered.replace('{{ if $herdr }}1{{ else }}0{{ end }}', '0')
if "{{" in rendered:
    raise SystemExit("bootstrap template was not fully rendered")
pathlib.Path(dst).write_text(rendered)
PY
chmod 755 "$tmp/bootstrap.sh"

bin=$tmp/bin
mkdir -p "$bin" "$tmp/home/.config/zsh" \
  "$tmp/home/.local/share/zsh/zsh-autosuggestions" \
  "$tmp/home/.local/share/zsh/zsh-syntax-highlighting"
printf 'ok\n' > "$tmp/home/.config/zsh/zshrc"
printf 'ok\n' > "$tmp/home/.local/share/zsh/zsh-autosuggestions/zsh-autosuggestions.zsh"
printf 'ok\n' > "$tmp/home/.local/share/zsh/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh"

cat > "$bin/sudo" << 'EOF'
#!/bin/sh
for arg in "$@"; do
  case "$arg" in
    xclip | wl-clipboard) exit 1 ;;
  esac
done
exit 0
EOF

cat > "$bin/nvim" << 'EOF'
#!/bin/sh
echo "NVIM v0.11.0"
EOF

cat > "$bin/fzf" << 'EOF'
#!/bin/sh
if [ "${1:-}" = "--zsh" ]; then
  echo "echo fzf"
  exit 0
fi
echo "0.75.0 (linux)"
EOF

for cmd in curl git unzip tar find gcc make zsh fd rg bat eza zoxide starship node npm; do
  printf '#!/bin/sh\necho "%s 1.0.0"\n' "$cmd" > "$bin/$cmd"
done
chmod 755 "$bin"/*
ln -s /bin/bash "$bin/bash"
ln -s /bin/sh "$bin/sh"
for util in uname grep awk sed id mktemp tr chmod mkdir ln cp rm cat head tail cut basename dirname readlink date; do
  if [ ! -e "$bin/$util" ]; then
    if [ -x "/usr/bin/$util" ]; then
      ln -s "/usr/bin/$util" "$bin/$util"
    elif [ -x "/bin/$util" ]; then
      ln -s "/bin/$util" "$bin/$util"
    fi
  fi
done

log=$tmp/log
set +e
# Only the stubs are on PATH, so a host xclip or wl-copy cannot satisfy the check.
HOME="$tmp/home" PATH="$bin" /bin/bash "$tmp/bootstrap.sh" >"$log" 2>&1
status=$?
set -e
if [ "$status" -ne 0 ]; then
  cat "$log" >&2
  printf 'bootstrap failed with %s when clipboard packages were unavailable\n' "$status" >&2
  exit 1
fi
grep -q 'xclip was not installed' "$log" || {
  cat "$log" >&2
  echo "missing xclip warning" >&2
  exit 1
}
grep -q 'wl-copy was not installed' "$log" || {
  cat "$log" >&2
  echo "missing wl-copy warning" >&2
  exit 1
}
grep -q 'Setup complete' "$log" || {
  cat "$log" >&2
  echo "setup did not complete" >&2
  exit 1
}
echo "clipboard packages are optional"
