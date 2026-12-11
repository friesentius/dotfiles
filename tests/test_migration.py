#!/usr/bin/env python3
import errno
import fcntl
import io
import os
import pty
import re
import select as wait_io
import subprocess
import struct
import sys
import termios
import time
import tarfile
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

REPO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO / "provision"))
from artifacts import download, fingerprint, select, unpack
from dependencies import provision


class Migration(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="dotfiles-test-")
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.env = {
            "HOME": str(self.home),
            "PATH": os.environ["PATH"],
            "LANG": "C.UTF-8",
            "LC_ALL": "C.UTF-8",
            "TZ": "Etc/UTC",
            "TERM": "xterm-256color",
            "GIT_CONFIG_NOSYSTEM": "1",
            "XDG_CONFIG_HOME": str(self.home / ".config"),
            "XDG_DATA_HOME": str(self.home / ".local/share"),
            "XDG_STATE_HOME": str(self.home / ".local/state"),
            "XDG_CACHE_HOME": str(self.home / ".cache"),
        }
        self.state = self.home / ".local/state/dotfiles"

    def command(self, *args, success=True, **kwargs):
        result = subprocess.run(args, cwd=REPO, env=self.env, text=True, timeout=60,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, **kwargs)
        self.assertEqual(result.returncode == 0, success, result.stdout)
        return result.stdout

    def bootstrap(self, *args, success=True):
        return self.command(REPO / "bootstrap.sh", "--config-only", *args, success=success)

    def leaf(self, name):
        return self.home / name

    def write(self, name, data):
        target = self.leaf(name)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(data)
        target.chmod(0o644)
        return target

    def test_fresh_repeat_rollback(self):
        self.bootstrap("--profile", "developer")
        self.assertEqual(os.readlink(self.leaf(".zshrc")), ".config/zsh/zshrc")
        helper = self.leaf(".config/herdr/friesentius-setup/layout-picker.sh")
        self.assertEqual(helper.stat().st_mode & 0o777, 0o755)
        paths = {str(p): (fingerprint(p), p.lstat().st_mtime_ns)
                 for p in self.leaf(".config").rglob("*") if p.is_file()}
        snapshots = list(self.state.glob("snapshot-*"))
        self.assertEqual(len(snapshots), 1)
        self.bootstrap()
        self.assertEqual(list(self.state.glob("snapshot-*")), snapshots)
        self.assertEqual({p: (fingerprint(Path(p)), Path(p).lstat().st_mtime_ns)
                          for p in paths}, paths)
        local_history = self.write(".zsh_history", "untouched")
        local_app = self.write(".config/nvim/after/ftplugin/lua.lua", "-- local")
        self.bootstrap("rollback", snapshots[0])
        self.assertFalse(self.leaf(".zshrc").is_symlink())
        self.assertFalse(helper.exists())
        self.assertTrue(local_history.is_file() and local_app.is_file())

    def test_native_verify_uses_the_configured_umask(self):
        self.bootstrap("--profile", "developer")
        for mask in ("002", "077"):
            with self.subTest(mask=mask):
                self.command("sh", "-c", 'umask "$1"; exec chezmoi verify', "sh", mask)

    def test_conflict_and_changed_after_apply(self):
        self.bootstrap()
        live = self.write(".config/zsh/zshrc", "edited")
        self.assertIn("Conflicting destination", self.bootstrap(success=False))
        self.assertEqual(live.read_text(), "edited")
        snapshot, = self.state.glob("snapshot-*")
        self.assertIn("changed after migration", self.bootstrap("rollback", snapshot, success=False))
        self.assertTrue(self.leaf(".zshrc").is_symlink())

    def test_interactive_replacement_and_restore(self):
        self.bootstrap()
        old = self.write(".config/zsh/zshrc", "custom shell settings")
        old.chmod(0o600)
        old.parent.chmod(0o700)
        pid, fd = pty.fork()
        if pid == 0:
            os.chdir(REPO)
            os.execve(REPO / "bootstrap.sh", ["bootstrap.sh", "--config-only", "--replace"], self.env)
        fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 120, 0, 0))
        output = b""
        answered = False
        overwrite = False
        deadline = time.monotonic() + 30
        try:
            while time.monotonic() < deadline:
                ready, _, _ = wait_io.select([fd], [], [], 1)
                if not ready:
                    continue
                try:
                    data = os.read(fd, 8192)
                except OSError as error:
                    if error.errno != errno.EIO:
                        raise
                    break
                if not data:
                    break
                output += data
                visible = re.sub(rb"\x1b\[[0-?]*[ -/]*[@-~]", b"", output)
                if not answered and b"yes/no/all/quit" in visible:
                    os.write(fd, b"all\r")
                    answered = True
                if not overwrite and b"overwrite/all-overwrite/skip" in visible:
                    os.write(fd, b"all-overwrite\r")
                    overwrite = True
            else:
                self.fail(f"Interactive replacement timed out: {output[-1000:]!r}")
        finally:
            os.close(fd)
            _, status = os.waitpid(pid, 0)
        self.assertTrue(answered, output[-1000:])
        self.assertEqual(status, 0, output[-1000:])
        self.assertNotEqual(old.read_text(), "custom shell settings")
        snapshot = sorted(self.state.glob("snapshot-*"), key=lambda path: path.stat().st_mtime_ns)[-1]
        self.bootstrap("rollback", snapshot)
        self.assertEqual(old.read_text(), "custom shell settings")
        self.assertEqual(old.stat().st_mode & 0o777, 0o600)
        self.assertEqual(old.parent.stat().st_mode & 0o777, 0o700)

    def test_profile_reduction_stops_managing_without_removing(self):
        self.bootstrap("--profile", "developer")
        config = self.leaf(".config/chezmoi/chezmoi.toml")
        config.write_text(config.read_text().replace('profile = "developer"', 'profile = "minimal"'))
        nvim = self.write(".config/nvim/init.lua", "-- local editor config")
        self.bootstrap()
        managed = self.command("chezmoi", "managed")
        self.assertNotIn(".config/nvim", managed)
        self.assertNotIn(".config/herdr", managed)
        self.assertEqual(nvim.read_text(), "-- local editor config")

    def test_identical_adoption(self):
        self.bootstrap()
        snapshot, = self.state.glob("snapshot-*")
        self.bootstrap("rollback", snapshot)
        for path in ("zsh/zshrc", "starship/oneline.toml", "starship/twoline.toml"):
            leaf = self.write(".config/" + path, (REPO / "home/dot_config" / path).read_text())
            leaf.parent.chmod(0o755)
        self.leaf(".zshrc").symlink_to(".config/zsh/zshrc")
        self.bootstrap()
        self.assertEqual(len(list(self.state.glob("snapshot-*"))), 1)

    def test_broken_and_wrong_symlink(self):
        self.leaf(".zshrc").symlink_to(".config/zsh/zshrc")
        self.assertIn("Broken symlink", self.bootstrap(success=False))
        self.leaf(".zshrc").unlink()
        self.leaf(".zshrc").symlink_to("unrelated")
        self.assertIn("Conflicting destination", self.bootstrap(success=False))
        self.assertEqual(os.readlink(self.leaf(".zshrc")), "unrelated")

    def test_directory_mode_conflict_preserves_unrelated_files(self):
        private = self.leaf(".config/zsh")
        private.mkdir(parents=True)
        private.parent.chmod(0o755)
        private.chmod(0o700)
        local = self.write(".config/zsh/local.zsh", "# private preferences")
        self.assertIn("directory mode 0700", self.bootstrap(success=False))
        self.assertEqual(private.stat().st_mode & 0o777, 0o700)
        self.assertEqual(local.read_text(), "# private preferences")
        self.assertFalse(self.leaf(".zshrc").is_symlink())

    def test_symlink_parent(self):
        elsewhere = self.leaf("unrelated")
        elsewhere.mkdir()
        self.leaf(".config").symlink_to(elsewhere)
        self.assertIn("Unsafe parent", self.bootstrap(success=False))
        self.assertEqual(list(elsewhere.iterdir()), [])

    def test_dirty_bare(self):
        bare = self.leaf(".dotfiles")
        self.command("git", "init", "--bare", str(bare))
        git = ("git", "--git-dir", str(bare), "--work-tree", str(self.home))
        leaf = self.write(".config/zsh/zshrc", "tracked")
        self.command(*git, "add", str(leaf))
        self.command(*git, "-c", "user.name=Dotfiles", "-c", "user.email=test@example.invalid",
                     "commit", "-m", "Fixture", "--no-gpg-sign")
        leaf.write_text("changed")
        self.assertIn("unresolved changes", self.bootstrap("adopt-bare", success=False))
        self.assertEqual(leaf.read_text(), "changed")
        capture, = self.state.glob("bare-review-*")
        self.assertIn("+changed", (capture / "unstaged.patch").read_text())

    def test_zsh_and_prompt(self):
        self.bootstrap()
        self.assertFalse(self.leaf(".config/nvim").exists())
        self.assertFalse(self.leaf(".config/herdr").exists())
        self.command("zsh", "-n", str(self.leaf(".zshrc")))
        try:
            self.command("starship", "--version")
            self.command("fzf", "--version")
        except FileNotFoundError:
            message = "Starship and fzf are needed for prompt and keybinding checks"
            if os.environ.get("CI") == "true":
                self.fail(message)
            self.skipTest(message)
        self.command("zsh", "-ic", """
            bindkey '^R' | grep fzf-history-widget &&
            [[ $STARSHIP_CONFIG == */oneline.toml ]] && starship prompt > /tmp/dotfiles-prompt-test-one &&
            prompt-style twoline && [[ $STARSHIP_CONFIG == */twoline.toml ]] &&
            starship prompt > /tmp/dotfiles-prompt-test-two
        """.replace("/tmp/dotfiles-prompt-test-", str(self.home / "prompt-")))
        self.assertNotEqual(self.leaf("prompt-one").read_bytes(), self.leaf("prompt-two").read_bytes())
        self.env["DOTFILES_PROMPT"] = "oneline"
        self.command("zsh", "-ic", "[[ $STARSHIP_CONFIG == */oneline.toml ]]")

    def test_wrong_xdg(self):
        self.env["XDG_CONFIG_HOME"] = str(self.leaf("other"))
        self.assertIn("Custom XDG_CONFIG_HOME", self.bootstrap(success=False))
        self.assertFalse(self.leaf(".config").exists())


class Artifacts(unittest.TestCase):
    def test_selection(self):
        for arch in ("x86_64", "aarch64"):
            for libc in ("glibc", "musl"):
                for tool in ("chezmoi", "starship", "fzf", "rg", "fd", "zoxide", "mise"):
                    self.assertIsNotNone(select(tool, arch, libc), (tool, arch, libc))
            self.assertIsNone(select("herdr", arch, "musl"))
        self.assertIn("linux-musl_amd64", select("chezmoi", "x86_64", "musl")["url"])
        self.assertIsNone(select("chezmoi", "riscv64", "glibc"))
        self.assertIsNone(select("chezmoi", "x86_64", None))

    def test_bad_digest_and_interruption(self):
        class Response(io.BytesIO):
            def geturl(self):
                return "https://example.invalid/reviewed"

        class Interrupted(Response):
            def read(self, length):
                raise OSError("interrupted")

        with tempfile.TemporaryDirectory() as scratch:
            path = Path(scratch) / "asset"
            entry = {"url": "https://example.invalid/reviewed", "sha256": "0" * 64}
            with patch("urllib.request.urlopen", return_value=Response(b"wrong")):
                with self.assertRaisesRegex(ValueError, "Bad SHA-256"):
                    download(entry, path)
            path.unlink()
            with patch("urllib.request.urlopen", return_value=Interrupted(b"partial")):
                with self.assertRaisesRegex(OSError, "interrupted"):
                    download(entry, path)

    def test_missing_sudo_never_runs_native_packages(self):
        available = lambda tool, spec: None if tool == "zsh" else "/bin/true"
        with (
            tempfile.TemporaryDirectory() as scratch,
            patch("dependencies.distribution", return_value="arch"),
            patch("dependencies.command_for", side_effect=available),
            patch("dependencies.os.geteuid", return_value=1000),
            patch("dependencies.shutil.which", return_value=None),
            patch("dependencies.install", side_effect=ValueError("unavailable fixture")),
            patch("dependencies.subprocess.run") as run,
            patch("sys.stdout", new_callable=io.StringIO) as output,
        ):
            self.assertFalse(provision(Path(scratch), {"profile": "minimal"}, True))
            self.assertIn("sudo is unavailable", output.getvalue())
            run.assert_not_called()

    def test_archive_traversal(self):
        with tempfile.TemporaryDirectory() as scratch:
            folder = Path(scratch)
            blob = folder / "asset"
            with tarfile.open(blob, "w") as archive:
                archive.addfile(tarfile.TarInfo("../outside"))
            with self.assertRaisesRegex(ValueError, "Unsafe archive member"):
                unpack({"url": "https://example.invalid/asset.tar", "member": "binary"}, blob, folder)


if __name__ == "__main__":
    unittest.main()
