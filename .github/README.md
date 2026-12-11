# Dotfiles

My personal Linux dotfiles

## Currently includes

- Herdr
- Neovim
- Starship
- Zsh

## Installation

Clone this repo as a bare repository:

`git clone --bare git@github.com:friesentius/dotfiles.git ~/.dotfiles`

Create the `dotfiles` alias

`alias dotfiles='/usr/bin/git --git-dir=$HOME/.dotfiles/ --work-tree=$HOME'`

Check out the configuration

`dotfiles checkout`

Hide untracked files:

`dotfiles config --local status.showUntrackedFiles no`

Install tools and apply the shell setup:

`~/.config/dotfiles/setup.sh`

The script is a full bootstrap for apt, dnf, pacman, zypper, and apk. It installs everything these dotfiles use: git, curl, unzip, gcc, make, zsh and its plugins, Neovim 0.10 or newer, fzf 0.48 or newer (`fzf --zsh`), fd, ripgrep, bat, eza, zoxide, starship, xclip, wl-clipboard, and Node.js (Mason uses npm for markdownlint). A distro package is used when it exists and is new enough. Otherwise the official upstream release goes into `~/.local/bin`, and the zsh plugins are cloned into `~/.local/share/zsh`. Those fallbacks do not need sudo. If sudo is missing, system packages are skipped and the fallbacks still run. Re-running skips anything already new enough, then prints what was installed, skipped, and failed.

## Starship prompt

The default prompt is one line. Choose two lines at install time:

`~/.config/dotfiles/setup.sh --prompt twoline`

Or switch later from zsh. The next prompt picks it up:

`prompt-style oneline`

`prompt-style twoline`

`DOTFILES_PROMPT=oneline` or `DOTFILES_PROMPT=twoline` overrides the saved choice for that shell. The saved choice lives in `~/.config/dotfiles/prompt-style` and is not part of the dotfiles checkout.

## Clipboard

Neovim uses the system clipboard (`clipboard=unnamedplus`).

- On Wayland, the setup script installs `wl-clipboard`. On X11, it installs `xclip`. Neovim picks whichever display is actually running.
- On WSL, the script downloads `win32yank.exe` into `~/.local/bin` so yank and paste reach the Windows clipboard. If that download fails, Neovim uses `clip.exe` and PowerShell.
- Over SSH, or anywhere else with no display tool, Neovim copies with OSC 52. The terminal has to allow it. Paste with `p` often does not work, because many terminals refuse OSC 52 reads. Press Ctrl-C if Neovim says it is waiting for a clipboard response, and use the terminal's own paste. This needs Neovim 0.10 or newer. Older distro packages are left as they are; the script only warns.

## herdr

herdr forwards OSC 52 clipboard writes from programs inside a pane to the outer terminal. That has been on by default since herdr 0.4.7. There is no config key to turn it on. `ui.copy_on_select` only covers herdr's own mouse selection, so this repo does not ship a herdr config.

Use herdr 0.4.7 or newer, and an outer terminal that accepts OSC 52. Neovim inside herdr uses OSC 52 when no Wayland or X11 clipboard tool is available, which is the usual SSH and headless case. herdr is not tmux, so Neovim does not use its tmux clipboard integration there. When `$TMUX` is set, Neovim's own tmux provider is left in charge.

## Nerd Font

The Starship prompt and Neovim icons need a Nerd Font on the machine that draws the terminal. That is the laptop or desktop, including when Neovim itself is on a VPS. Install one locally (for example JetBrainsMono Nerd Font) and select it in the terminal. The setup script does not install fonts. `vim.g.have_nerd_font` is on, so Neovim expects that font.

## Usage

Use `dotfiles` in place of `git` when managing configuration files:

```sh
dotfiles status
dotfiles add ~/.config/nvim
dotfiles commit -m "Update neovim config"
dotfiles push
```

## Herdr setup

Install Herdr and start a local session. From a terminal in that session,
run the setup script. With the bare checkout above, run it from your home
directory. With a regular clone, run it from the clone root.

```sh
bash .config/dotfiles/setup.sh --herdr
```

The flag runs only the Herdr setup. It copies the config into `${XDG_CONFIG_HOME:-$HOME/.config}/herdr`,
keeps existing files at the destination, installs missing plugins at the
recorded versions, and reloads Herdr. A bare checkout already puts the
configuration files in place.

The workspace picker uses Bash, fzf, and Python 3. The Neovim integration
expects `nvim`. The popup shortcuts use `btop`, `lazydocker`, `lazygit`, and
`lnav`. Install the tools for the shortcuts you use.
