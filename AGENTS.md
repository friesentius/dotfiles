# Working in this repository

- The supported migration targets are Ubuntu 24.04 LTS, Arch Linux, and Arch Linux on WSL2 on x86-64. CI runs Ubuntu and Arch containers. Verify WSL interop and clipboard behavior separately on a Windows host.
- Run bootstrap, adoption, rollback, and editor tests with disposable homes and matching XDG paths. Use an isolated socket and disposable home for Herdr tests. Keep the live home, including the AWS symlink and its target, outside testing. If shell startup fails before Git with an AWS-related bubblewrap error, report the exact error and leave the AWS paths in place.
- Keep Ubuntu's container package setup noninteractive. The container has a TTY for Chezmoi tests, so apt can otherwise wait at the `tzdata` time-zone prompt until the job times out.
- Give container accounts an empty skeleton and reset XDG paths when changing test homes. Set fixture permissions explicitly, including directory modes, so the runner's umask does not turn identical adoption into a permissions conflict.
- Strip terminal escape sequences when detecting Chezmoi prompts in PTY tests. A directory change can prompt for approval and an edited file can then prompt independently for overwrite. Exercise both, and verify rollback restores the original modes.
- Read the failed job's log before changing the migration or rerunning the matrix. An image pull timeout or registry error occurs before the container executes. Keep retries limited to image acquisition so a real test failure remains visible.
- Use the pinned release for the target architecture and libc. A missing dynamic loader can surface as “No such file or directory” even when the downloaded executable exists. Check the archive layout and run its version command in a disposable environment before publishing a fallback.
- Run the clean-container editor smoke test in the same pinned Mise environment as editor sync. Mason can install Markdownlint successfully while its `/usr/bin/env node` launcher fails later if the smoke test starts Neovim without Mise on PATH. A host with a system Node can hide this failure.
- Check package names against the supported distro release before adding them to a native batch. Ubuntu 24.04 uses the pinned LazyGit artifact. One unavailable apt package can reject the entire transaction even when verified fallbacks later install every tool.
- Mise `-C` changes the command working directory. Restore the disposable project directory before editor smoke tests write fixtures.

## Before pushing CI changes

- Review the complete workflow against a clean supported environment, from container setup through the last profile and smoke test. Check what each job shares with earlier steps, especially native packages, PATH, and the working directory.
- Group fixes into one reviewed change. Run the available checks locally, identify stages that need CI or a WSL host, and show the proposed changes and verification results before asking for approval to push to PR #3.
- Keep Ubuntu migration, developer, and workstation jobs in separate containers. Changing HOME alone leaves apt packages shared between profiles and can hide a missing dependency.
- Keep Chezmoi’s configured umask at `0o022` to match the bootstrap. A direct `chezmoi verify` under a different login-shell umask can otherwise fail after bootstrap has applied and verified identical contents. Test direct verification under both `002` and `077`.
- Launch CI suites without distro login profiles and give them an explicit environment. Local migration fixtures should preserve the tool lookup path while excluding ambient Git settings, Zsh startup overrides, and prompt preferences. In CI, missing Starship or fzf must fail the prompt check.
- When Docker Desktop integration is unavailable on WSL, validate the pinned Linux images using disposable rootless user, mount, and PID namespaces. Verify the image and layer digests, give each suite a separate filesystem, and bind only a scratch checkout read-only. Keep the hosted workflow check for Docker and runner-specific behavior.
