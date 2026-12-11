# Linux dotfiles

Chezmoi deploys Zsh, two Starship themes, and optional Neovim and Herdr configuration. Dependency setup and plugin builds are explicit commands.

If you use the old bare checkout, freeze it at `legacy-bare` and follow the [migration guide](docs/migration.md) before pulling the new layout into your home.

## Install

Start with Git, Python 3.11 or later, CA certificates, a POSIX shell, an HTTPS downloader, and `sha256sum`. Install those prerequisites from your distro’s signed repositories. For example, on Ubuntu 24.04 or Debian stable use `sudo apt-get install ca-certificates curl git python3`. On Alpine use `doas apk add ca-certificates curl git python3` or have the administrator install them.

For a fresh machine, this command downloads the bootstrap from the pinned
commit, checks its SHA-256, and installs the minimal profile.

```sh
(
  set -eu
  bootstrap_revision=6f81d03f4629203be63355e6ca8f4cd7ef698969
  bootstrap_tmp=$(mktemp -d)
  trap 'rm -rf -- "$bootstrap_tmp"' 0
  curl --proto '=https' --tlsv1.2 -fsSL \
    "https://raw.githubusercontent.com/friesentius/dotfiles/$bootstrap_revision/bootstrap.sh" \
    -o "$bootstrap_tmp/bootstrap.sh"
  printf '%s  %s\n' '25411cf1e5cbc7f979f686a834b6cc7a682c1209864809cbc46bdc2124d31ddf' \
    "$bootstrap_tmp/bootstrap.sh" | sha256sum -c -
  DOTFILES_REVISION="$bootstrap_revision" sh "$bootstrap_tmp/bootstrap.sh"
)
```

From a regular checkout at a reviewed revision, choose one of these commands.

```sh
./bootstrap.sh
./bootstrap.sh --profile developer --system-packages   # explicit sudo opt-in
./bootstrap.sh --profile developer --config-only       # configuration deployment alone
```

Choose one command for initial setup. The default **minimal** profile is saved locally. Installation previews selected targets and stops on conflicts. If a dependency cannot be provisioned, the summary identifies it and the command exits unsuccessfully before applying config. Run `./bootstrap.sh provision` to provision an existing profile separately.

With Chezmoi already installed, use its native config-only workflow.

```sh
DOTFILES_BOOTSTRAP_PROFILE=minimal chezmoi init 'https://github.com/friesentius/dotfiles.git'
chezmoi diff
chezmoi --interactive apply
chezmoi verify
```

Initialize from a reviewed source revision and review the diff before applying. For an occupied home, the bootstrap additionally checks parent paths and can take a rollback snapshot. See the [migration guide](docs/migration.md).

## Profiles

| Profile | Contents |
| --- | --- |
| minimal | Zsh, autosuggestions, syntax highlighting, Starship with both themes |
| server | Minimal plus fzf, ripgrep, fd, and zoxide |
| developer | Server plus bat, eza, Neovim, native build prerequisites, Herdr, and Mise-managed Node and Rust |
| workstation | Developer plus btop, lazygit, lazydocker, lnav, and clipboard providers selected for the host session |

| Platform | Setup |
| --- | --- |
| Arch, Debian stable, Ubuntu LTS, Fedora, openSUSE Tumbleweed | Native adapters and verified x86-64 or arm64 assets where available. The Arch adapter performs a full upgrade when packages are requested. |
| Alpine stable | Native musl packages and compatible assets for minimal and server. Developer and workstation report unavailable components such as the pinned Herdr binary. Use config-only for the features you can supply locally. |
| WSL | Uses the underlying distro’s adapter. Workstation selects win32yank on x86-64 when WSL interop is available. |
| Other Linux distributions | Installed commands and matching verified assets, subject to the host’s libc and native prerequisites. |

The workflow exercises the container platforms and architectures listed in [install.yml](.github/workflows/install.yml). Interactive terminal, compositor, clipboard, and WSL checks are tracked separately in the [troubleshooting guide](docs/troubleshooting.md).

## Editor and Herdr

Run the editor sync after applying the developer or workstation profile.

```sh
./bootstrap.sh editor-sync
```

Neovim 0.11.3 or later is required. This installs the locked Lazy plugins, frozen Treesitter parsers, and pinned Mason tools. Ordinary startup uses what is already installed. On platforms where Mason lacks a compatible clangd release, install the native server. Go debugging uses Delve where a Go toolchain is already available.

Start Herdr and run the sync **inside the intended local Herdr session**.

```sh
./bootstrap.sh herdr-sync
```

Review the proposed plugin sources, commits, and build steps before confirming. `--reconcile` adds differing installed revisions to that review. The command preserves local links and unrelated plugins, seeds missing split defaults, and reloads the running session after activation.

Select a Nerd Font in your terminal to display the prompt and editor icons. Docker, Compose, and journald layouts need those services available on the host.

## Daily use

- Start a new Zsh session after applying. Use `prompt-style oneline` or `prompt-style twoline` to save a choice. `DOTFILES_PROMPT` takes precedence for that shell, followed by the saved choice and `oneline`.
- Keep local shell preferences in `~/.config/zsh/local.zsh` and editor preferences in `~/.config/nvim/after/` or `~/.config/nvim/lua/local_config.lua`. To expose the scoped Mise tools in Zsh, add `eval "$(mise -C /path/to/dotfiles/provision env -s zsh)"` to the local file.
- Run `chezmoi edit` or `chezmoi cd`, review `chezmoi diff`, and use `chezmoi --interactive apply`. Commit changes in the regular source clone. Use `chezmoi merge PATH` to reconcile live edits.
- For updates, use `chezmoi cd`, check status, then `git pull --ff-only`. Review the diff before applying. Re-run provisioning or either sync command when the relevant dependency pins change.
- Edit the `[data]` table in `~/.config/chezmoi/chezmoi.toml` to change `profile`, `editor`, `herdr`, or `navigatorRoots`. Changing the profile selects its default apps. Add an explicit `editor` or `herdr` boolean to override config selection. Excluded paths stay on disk. Review cleanup separately.
