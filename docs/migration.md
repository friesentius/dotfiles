# Adopt an existing home

The bootstrap compares each selected file, symlink, and parent directory against Chezmoi’s rendered target state. An identical file or relative symlink can be adopted. An edited file, different file or directory mode, broken link, wrong object type, or symlinked parent stops unattended application. The bootstrap leaves application state and paths outside the selected source state alone.

## Freeze the old bare checkout

Do this before the migrated tree reaches main. Fetch the legacy tag and keep the old work tree at its current committed revision. Inspect differences before switching anything.

```sh
git --git-dir="$HOME/.dotfiles" --work-tree="$HOME" fetch origin tag legacy-bare
git --git-dir="$HOME/.dotfiles" --work-tree="$HOME" rev-parse HEAD
git --git-dir="$HOME/.dotfiles" --work-tree="$HOME" diff --cached
git --git-dir="$HOME/.dotfiles" --work-tree="$HOME" diff
git --git-dir="$HOME/.dotfiles" --work-tree="$HOME" status --short
```

Use `legacy-bare` for any future review of the old layout. Keep the bare repository and stop pulling the migration branch or new main into your home directory.

Clone the migration separately and inspect it as a normal Git repository. Select `developer` for the old editor and Herdr scope, or specify a smaller profile.

```sh
./bootstrap.sh adopt-bare --profile developer --config-only
```

This checks the old Git index and work tree with explicit paths, captures HEAD, refs, staged and unstaged patches, and checks for untracked selected files. If it finds local changes it saves a private review record under `~/.local/state/dotfiles` and stops. Reconcile those changes deliberately before running adoption again. Preserve any wanted changes in the new source state or move them to local configuration. The old Zsh alias and some migrated settings will normally differ even in a clean bare checkout.

Use `chezmoi diff` to inspect the rendered changes. Options for a conflict:

- Use `chezmoi merge PATH` or merge manually, then review the source and destination. A matching destination can be adopted without rewriting it.
- Keep ownership local by putting a destination-relative pattern in `localIgnore` under `[data]`. For example, `localIgnore = [".config/herdr/plugins/config/herdr-navigator/config.toml"]` preserves your Navigator settings. Check that the path disappears from `chezmoi managed`.
- For reviewed replacement, run `./bootstrap.sh adopt-bare --profile developer --config-only --replace` from an interactive terminal. For a home without the bare checkout use `./bootstrap.sh --config-only --replace`. Resolve wrong object types and unsafe parents manually before retrying. Review the diff and prompts. If a directory has a more restrictive mode, review its other contents and keep private data within a directory Chezmoi leaves under local ownership.

A successful adoption takes a private snapshot of affected files and a copy of the bare repository. Snapshot records include absent paths, permissions, and symlink targets. Zsh history, Starship’s saved prompt style, Neovim state, Herdr sessions, and installed plugins live outside the affected paths. Smoke-test a fresh shell, then retire the old `dotfiles` alias in any previously running shell using `unalias dotfiles`. Keep the bare repository for recovery.

## Roll back

Select the timestamped snapshot printed before application.

```sh
./bootstrap.sh rollback "$HOME/.local/state/dotfiles/snapshot-…"
```

The rollback restores saved contents, modes, and symlinks. It preflights all entries and stops if a path now differs from both the recorded prior and deployed states. It removes a newly created file only while the file matches the applied state and removes newly created directories only when empty. Keep a separate copy of any changes you made after migration and reconcile those before retrying.

For a config regression, check out the previous reviewed **Chezmoi** revision in a separate worktree and invoke its bootstrap with `--config-only`. Review conflicts and use interactive backed-up replacement where appropriate. To return to the bare workflow, restore the snapshot, retain or restore the saved bare repository, and start a shell against the restored configuration. Package installations, Mise tools, Neovim plugin state, and Herdr plugin and session state should be recovered through their respective tools. Preserve active Herdr sessions when reviewing a plugin rollback.

## Custom XDG config directory

Bootstrap stops when `XDG_CONFIG_HOME` differs from `$HOME/.config`. Keep ownership with the existing application paths. Preview the repo with Chezmoi in a disposable destination using the selected profile. Copy individual reviewed files into the existing XDG paths, merge conflicts manually, preserve executable bits, and point your existing `.zshrc` at the intended Zsh config. The Zsh prompt reads Starship and local preferences from the configured XDG directory. Apply the same method to future updates, or add per-machine ignore patterns for those app trees and `.zshrc` if you use native Chezmoi to manage other files.
