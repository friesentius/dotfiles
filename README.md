# Dotfiles

Zsh, Neovim, Starship, and Herdr, applied with [chezmoi](https://www.chezmoi.io/).

## New machine

```sh
sh -c "$(curl -fsLS get.chezmoi.io)" -- init --apply friesentius
```

That installs chezmoi and applies this repo. Init asks two questions. Type the whole answer and press Enter. A single letter is not enough.

- Starship prompt style: `oneline` or `twoline` (press Enter for `oneline`)
- Whether to install and configure Herdr: `yes` or `no` (`true` and `false` work too; press Enter for `yes`)

A run without a terminal (no TTY) keeps those defaults and does not wait for input. Switch the prompt later from zsh. The next prompt picks it up, and the choice is saved for new shells:

```sh
prompt-style oneline
prompt-style twoline
```

`DOTFILES_PROMPT=oneline` or `DOTFILES_PROMPT=twoline` overrides the saved choice for that shell until you run `prompt-style`. The saved choice lives in `~/.config/dotfiles/prompt-style`, which chezmoi does not manage, so `chezmoi apply` leaves it alone. Machine-specific shell settings go in `~/.config/zsh/local.zsh`, which `.zshrc` sources when the file exists.

`dotctl` is an alias for `chezmoi`:

```sh
dotctl diff
dotctl update
```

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

The script moves `~/.dotfiles` to `~/.dotfiles-backup-<timestamp>`, copies aside any tracked file that differs from the chezmoi version, installs chezmoi if it is missing, and runs `chezmoi init` and `chezmoi apply`. Nothing is deleted. In a terminal, init asks the same two questions as a fresh install: type `oneline` or `twoline`, then `yes` or `no`, and press Enter after each. Piping the script into `sh` has no TTY, so init keeps the defaults instead of prompting.

## What gets installed

The bootstrap uses apt, dnf, pacman, zypper, or apk when sudo works, and otherwise installs official upstream builds into `~/.local/bin` (zsh plugins go in `~/.local/share/zsh`). It is safe to re-run. It installs git, curl, unzip, gcc, make, zsh and its plugins, Neovim 0.10 or newer, fzf 0.48 or newer, fd, ripgrep, bat, eza, zoxide, Starship, and Node.js (Mason uses npm for markdownlint). It also tries `xclip` and `wl-clipboard`. If either package is missing, which is normal on a headless machine, setup continues and Neovim uses OSC 52. On WSL it also installs `win32yank.exe`. When it can, it sets zsh as the login shell. Herdr is installed from the current stable release when you accept that prompt. It is not pinned to a specific version.

Neovim installs plugins on first launch with lazy.nvim and Mason.

Herdr's config is applied with the rest of the dotfiles. Install the matching plugins with:

```sh
~/.config/herdr/friesentius-setup/setup.sh
```

Plugins that build from source need Rust 1.97.1 or newer. The script installs stable Rust with rustup when the compiler is missing or older than that. Herdr does not have to be running. If it is, the script reloads its config.

## Clipboard

Neovim uses the system clipboard (`clipboard=unnamedplus`).

- On Wayland the bootstrap tries to install `wl-clipboard`. On X11 it tries to install `xclip`. If those packages are not available, setup still finishes. Neovim uses whichever display tool is actually running.
- On WSL the bootstrap downloads `win32yank.exe` into `~/.local/bin`. If that download fails, Neovim uses `clip.exe` and PowerShell.
- Over SSH, or anywhere else with no display tool, Neovim copies with OSC 52. The terminal has to allow it. Paste with `p` often does not work, because many terminals refuse OSC 52 reads. This needs Neovim 0.10 or newer.

Herdr forwards OSC 52 clipboard writes from programs inside a pane to the outer terminal. That has been on by default since Herdr 0.4.7.

## Nerd Font

The Starship prompt and Neovim icons need a Nerd Font on the machine that draws the terminal. Install one locally (for example JetBrainsMono Nerd Font) and select it in the terminal. The bootstrap does not install fonts.
