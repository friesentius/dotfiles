# Dotfiles

Zsh, Neovim, Starship, and Herdr, applied with [chezmoi](https://www.chezmoi.io/).

## New machine

```sh
sh -c "$(curl -fsLS get.chezmoi.io)" -- init --apply friesentius
```

That installs chezmoi and applies this repo. Init asks two questions:

- Starship prompt style: `oneline` or `twoline` (default `oneline`)
- Whether to install and configure Herdr (default yes)

A run without a terminal (no TTY) keeps those defaults and does not wait for input. Switch the prompt later from zsh. The next prompt picks it up:

```sh
prompt-style oneline
prompt-style twoline
```

`DOTFILES_PROMPT=oneline` or `DOTFILES_PROMPT=twoline` overrides the saved choice for that shell. The saved choice lives in `~/.config/dotfiles/prompt-style`. Machine-specific shell settings go in `~/.config/zsh/local.zsh`, which `.zshrc` sources when the file exists.

## Update

```sh
chezmoi update
```

That pulls this repo and applies it. The package bootstrap runs again only when the bootstrap script itself changed.

## Migrate an existing bare checkout

Machines that still have the old `~/.dotfiles` bare repository (the layout from before chezmoi, including the PR #1 and PR #2 setups) can move over in one step:

```sh
sh -c "$(curl -fsLS https://raw.githubusercontent.com/friesentius/dotfiles/main/migrate.sh)"
```

The script moves `~/.dotfiles` to `~/.dotfiles-backup-<timestamp>`, copies aside any tracked file that differs from the chezmoi version, installs chezmoi if it is missing, and runs `chezmoi init` and `chezmoi apply`. Nothing is deleted. Piping the script into `sh` has no TTY, so init keeps the defaults instead of prompting.

## What gets installed

The bootstrap uses apt, dnf, pacman, zypper, or apk when sudo works, and otherwise installs official upstream builds into `~/.local/bin` (zsh plugins go in `~/.local/share/zsh`). It is safe to re-run. It installs git, curl, unzip, gcc, make, zsh and its plugins, Neovim 0.10 or newer, fzf 0.48 or newer, fd, ripgrep, bat, eza, zoxide, Starship, xclip, wl-clipboard, and Node.js (Mason uses npm for markdownlint). On WSL it also installs `win32yank.exe`. When it can, it sets zsh as the login shell. Herdr is installed from the current stable release when you accept that prompt. It is not pinned to a specific version.

Neovim installs plugins on first launch with lazy.nvim and Mason.

Herdr's config is applied with the rest of the dotfiles. From a terminal inside Herdr, install the matching plugins with:

```sh
~/.config/herdr/friesentius-setup/setup.sh
```

A few of those plugins build with Cargo. Install Rust if that script asks for it.

## Clipboard

Neovim uses the system clipboard (`clipboard=unnamedplus`).

- On Wayland the bootstrap installs `wl-clipboard`. On X11 it installs `xclip`. Neovim uses whichever display is actually running.
- On WSL the bootstrap downloads `win32yank.exe` into `~/.local/bin`. If that download fails, Neovim uses `clip.exe` and PowerShell.
- Over SSH, or anywhere else with no display tool, Neovim copies with OSC 52. The terminal has to allow it. Paste with `p` often does not work, because many terminals refuse OSC 52 reads. This needs Neovim 0.10 or newer.

Herdr forwards OSC 52 clipboard writes from programs inside a pane to the outer terminal. That has been on by default since Herdr 0.4.7.

## Nerd Font

The Starship prompt and Neovim icons need a Nerd Font on the machine that draws the terminal. Install one locally (for example JetBrainsMono Nerd Font) and select it in the terminal. The bootstrap does not install fonts.
