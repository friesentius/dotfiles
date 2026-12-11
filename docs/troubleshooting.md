# Troubleshooting

- **Old native packages or no sudo.** Check the summary from `./bootstrap.sh provision` or its private log at `~/.local/state/dotfiles/provision.log`. It prefers suitable installed commands, uses native packages only with `--system-packages`, and falls back to listed artifacts. For a missing Zsh or compiler, ask the host administrator or use `--config-only` until those dependencies are available.
- **A local executable blocks a fallback.** Inspect the path before moving it. Fallback installation preserves existing files in `~/.local/bin`. Old distro versions outside that directory can coexist with the verified fallback when `~/.local/bin` comes first on PATH.
- **Digest mismatch or interrupted download.** The temporary download is discarded. Check the reviewed release URL, architecture, libc, and pinned SHA-256 in `provision/releases.toml`; verify upstream release metadata before changing a digest. Release hashes are pinned in the reviewed manifest. If Cosign is available, the Chezmoi fallback also checks the pinned upstream signing key and signed checksums. Win32yank and source archives record a hash of the downloaded upstream artifact.
- **Clipboard.** Neovim selects win32yank under WSL, local Wayland or X11 providers when reachable, then the existing tmux or OSC 52 behavior for remote and headless use. In WSL, first verify Windows interop works. In SSH or Herdr, enable OSC 52 in the outer terminal. Real desktop clipboard, terminal theme rendering, and compositor interactions require host checks.
- **Herdr build failure.** Check the pinned manifest, the linker, and the scoped Mise Rust installation. Run the sync from a pane of the intended local session. GitView builds from locked Cargo sources, herdr-nvim’s nested prebuilt is verified or built from its Cargo lockfile, and herdr-last verifies its release checksum and version with a Go fallback. Review the logged failed build before retrying. `herdr plugin list --json` shows installed sources and revisions.
- **Missing popup capability.** Make sure the popup executable is visible on PATH and the host exposes Docker, the Compose project, or journald where the chosen layout uses them.


## Arch on WSL2

Use disposable Linux homes for migration tests. The Arch container jobs cover the Linux package adapter. On WSL2, a separate host check covers a fresh bootstrap, repeat deployment, and Zsh startup. Test Windows interop, clipboard round trips, and terminal rendering separately in a Windows terminal. The Linux CI containers lack those host facilities.
