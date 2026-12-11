#!/bin/sh
set -eu

die() { printf '%s\n' "$*" >&2; exit 1; }
[ "${XDG_CONFIG_HOME:-$HOME/.config}" = "$HOME/.config" ] ||
    die 'Custom XDG_CONFIG_HOME. See docs/migration.md for manual adoption before applying.'
command -v python3 >/dev/null 2>&1 || die 'Install Python 3.11 or newer and CA certificates first.'
python3 -c 'import tomllib' || die 'Python 3.11 or newer is required.'

repo=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)
if [ ! -f "$repo/provision/manage.py" ]; then
    revision=${DOTFILES_REVISION:-}
    case "$revision" in *[!a-f0-9]*|'') die 'Set DOTFILES_REVISION to the reviewed full commit ID.' ;; esac
    [ "${#revision}" -eq 40 ] || die 'Use a full commit ID.'
    repo="$HOME/.local/share/chezmoi"
    python3 -c '
import pathlib, sys
path = pathlib.Path(sys.argv[1])
for parent in reversed(path.parents):
    if parent.is_symlink():
        sys.exit(f"Symlinked checkout parent: {parent}")
if path.is_symlink():
    sys.exit(f"Symlinked checkout: {path}")
' "$repo"
    if [ ! -e "$repo" ]; then
        umask 077
        mkdir -p "$HOME/.local/share"
        stage=$(mktemp -d "$HOME/.local/share/.dotfiles.XXXXXXXX")
        trap 'rm -rf -- "$stage"' 0
        trap 'exit 1' HUP INT TERM
        git -C "$stage" init -q
        git -C "$stage" remote add origin https://github.com/friesentius/dotfiles.git
        git -C "$stage" fetch -q --depth=1 origin "$revision"
        git -C "$stage" switch -q --create main FETCH_HEAD
        git -C "$stage" config branch.main.remote origin
        git -C "$stage" config branch.main.merge refs/heads/main
        cmp -s "$0" "$stage/bootstrap.sh" || die 'Bootstrap differs from the checked-out revision.'
        mv -T --no-clobber "$stage" "$repo"
    fi
    [ "$(git -C "$repo" rev-parse HEAD)" = "$revision" ] ||
        die 'Existing Chezmoi checkout has a different revision. Review it before updating.'
    [ -z "$(git -C "$repo" status --porcelain)" ] || die 'Existing Chezmoi checkout has local changes.'
    cmp -s "$0" "$repo/bootstrap.sh" || die 'Bootstrap differs from the checked-out revision.'
fi
exec python3 -B "$repo/provision/manage.py" "$@"
