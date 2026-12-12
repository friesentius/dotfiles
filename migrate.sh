#!/bin/sh
# Move a bare ~/.dotfiles checkout (the layout from before chezmoi, including
# the PR #1 and PR #2 machines) onto chezmoi.
#
#   sh -c "$(curl -fsLS https://raw.githubusercontent.com/friesentius/dotfiles/main/migrate.sh)"
#
# The bare repository is moved to a timestamped backup. Files chezmoi would
# replace are copied there first. Nothing is deleted. A non-interactive run
# keeps the init defaults (one-line Starship prompt, Herdr on).
set -eu

say() { printf '%s\n' "$*"; }
die() {
  printf 'migrate: %s\n' "$*" >&2
  if [ -n "${backup:-}" ] && [ -d "$backup" ]; then
    printf 'migrate: previous files are in %s\n' "$backup" >&2
  fi
  exit 1
}

if [ -z "${HOME:-}" ] || [ "$HOME" = "/" ]; then
  die "HOME is not set to a usable directory"
fi

PATH="${HOME}/.local/bin:${PATH}"
export PATH

repo=${DOTFILES_REPO:-friesentius}
backup=""

fetch_to() {
  url=$1
  dest=$2
  if command -v curl >/dev/null 2>&1; then
    if curl -fsSL --retry 1 --retry-delay 1 --connect-timeout 10 --max-time 25 -o "$dest" "$url"; then
      return 0
    fi
    curl -4 -fsSL --retry 1 --retry-delay 1 --connect-timeout 10 --max-time 25 -o "$dest" "$url"
    return
  fi
  if command -v wget >/dev/null 2>&1; then
    wget -q --timeout=30 --tries=3 -O "$dest" "$url"
    return
  fi
  return 1
}

install_chezmoi() {
  if command -v chezmoi >/dev/null 2>&1; then
    return 0
  fi
  say "Installing chezmoi into ${HOME}/.local/bin"
  mkdir -p "${HOME}/.local/bin"
  installer=$(mktemp)
  fetch_to https://get.chezmoi.io "$installer" || die "could not download the chezmoi installer"
  sh "$installer" -b "${HOME}/.local/bin" || die "chezmoi install failed"
  rm -f "$installer"
  command -v chezmoi >/dev/null 2>&1 || die "chezmoi install failed"
}

same_path() {
  if [ -L "$1" ] || [ -L "$2" ]; then
    [ -L "$1" ] && [ -L "$2" ] && [ "$(readlink "$1")" = "$(readlink "$2")" ]
    return
  fi
  cmp -s "$1" "$2"
}

if [ ! -e "${HOME}/.dotfiles" ] && [ -d "${HOME}/.local/share/chezmoi/.git" ]; then
  install_chezmoi
  say "Chezmoi is already set up. Updating."
  exec chezmoi update
fi

install_chezmoi

if [ -e "${HOME}/.dotfiles" ]; then
  stamp=$(date +%Y%m%d%H%M%S)
  backup="${HOME}/.dotfiles-backup-${stamp}"
  if [ -e "$backup" ]; then
    backup="${backup}-$$"
  fi
  mkdir -m 700 -p "$backup"
  gitdir="${HOME}/.dotfiles"
  if git --git-dir="$gitdir" rev-parse HEAD >/dev/null 2>&1; then
    git --git-dir="$gitdir" --work-tree="${HOME}" rev-parse HEAD > "${backup}/HEAD" 2>/dev/null || true
    git -c status.showUntrackedFiles=no --git-dir="$gitdir" --work-tree="${HOME}" status --short > "${backup}/status.txt" 2>/dev/null || true
    git --git-dir="$gitdir" --work-tree="${HOME}" diff > "${backup}/unstaged.patch" 2>/dev/null || true
    git --git-dir="$gitdir" --work-tree="${HOME}" diff --cached > "${backup}/staged.patch" 2>/dev/null || true
    git --git-dir="$gitdir" --work-tree="${HOME}" ls-files > "${backup}/tracked.txt" 2>/dev/null || true
  else
    say "~/.dotfiles is not a git repository. Moving it aside without inspecting it."
  fi
  mv "$gitdir" "${backup}/dotfiles"
  say "Moved ~/.dotfiles to ${backup}/dotfiles"
fi

if [ ! -d "${HOME}/.local/share/chezmoi/.git" ]; then
  say "Initializing chezmoi from ${repo}"
  chezmoi init "$repo"
fi

if [ -z "$backup" ]; then
  stamp=$(date +%Y%m%d%H%M%S)
  backup="${HOME}/.dotfiles-backup-${stamp}"
  if [ -e "$backup" ]; then
    backup="${backup}-$$"
  fi
  mkdir -m 700 -p "$backup"
fi
mkdir -p "${backup}/files"

list=$(mktemp)
trap 'rm -f "$list"' EXIT HUP INT TERM
chezmoi managed > "$list"

while IFS= read -r rel; do
  [ -n "$rel" ] || continue
  case "$rel" in
    */) continue ;;
  esac
  dest="${HOME}/${rel}"
  if [ -d "$dest" ] && [ ! -L "$dest" ]; then
    continue
  fi
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    mkdir -p "${backup}/files/$(dirname "$rel")"
    cp -a "$dest" "${backup}/files/${rel}"
  fi
done < "$list"

say "Applying dotfiles"
chezmoi apply --force || die "chezmoi apply failed"

# Keep only the copies that actually differed from what chezmoi wrote.
kept=0
find "${backup}/files" -mindepth 1 \( -type f -o -type l \) > "$list" 2>/dev/null || true
while IFS= read -r saved; do
  [ -n "$saved" ] || continue
  rel=${saved#"${backup}/files/"}
  live="${HOME}/${rel}"
  if [ -e "$live" ] || [ -L "$live" ]; then
    if same_path "$saved" "$live"; then
      rm -f "$saved"
      continue
    fi
  fi
  kept=$((kept + 1))
done < "$list"
find "${backup}/files" -type d -empty -delete 2>/dev/null || true

if [ -d "${backup}/dotfiles" ] || [ "$kept" -gt 0 ]; then
  cat > "${backup}/README" << EOF
Backup created by the dotfiles migrate script.

dotfiles/ is the old ~/.dotfiles git directory, when there was one.
files/ holds copies of files that differed from the chezmoi versions.
The live home now uses chezmoi. Review files/ and copy anything you still
want into ~/.config/zsh/local.zsh or back into the chezmoi source.
EOF
else
  rm -rf "$backup"
  backup=""
fi

say "Dotfiles are now managed by chezmoi."
if [ -n "$backup" ]; then
  say "Backup: ${backup}"
  if [ "$kept" -eq 0 ]; then
    say "No live file differed from the chezmoi copy."
  else
    say "${kept} file(s) that differed are under ${backup}/files"
  fi
fi
say "Open a new shell with: exec zsh"
say "Later, update with: chezmoi update"
say "Inside Herdr, install plugins with: ~/.config/herdr/friesentius-setup/setup.sh"
