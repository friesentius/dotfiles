#!/usr/bin/env python3
"""Interactive chezmoi init must wait for a full answer and Enter.

A single "t" used to submit immediately: chezmoi's promptChoice treats it as
twoline, and promptBool treats it as true. Fresh install and migrate.sh both
reach these questions through `chezmoi init`.
"""

import os
import pty
import re
import select
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
CHEZMOI = os.environ.get("CHEZMOI", str(Path.home() / ".local/bin/chezmoi"))
ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]|\x1b\][^\x07]*\x07|\r")


def visible(data: bytes) -> str:
    text = data.decode("utf-8", "replace")
    return ANSI.sub("", text)


def make_repo(root: Path) -> None:
    template = (REPO / "home/.chezmoi.toml.tmpl").read_text()
    (root / ".chezmoi.toml.tmpl").write_text(template)
    subprocess.run(["git", "init", "-q"], cwd=root, check=True)
    subprocess.run(["git", "config", "user.email", "test@example.com"], cwd=root, check=True)
    subprocess.run(["git", "config", "user.name", "test"], cwd=root, check=True)
    subprocess.run(["git", "add", ".chezmoi.toml.tmpl"], cwd=root, check=True)
    subprocess.run(["git", "commit", "-qm", "template"], cwd=root, check=True)


def run_pty(argv, home: Path, steps, timeout=25) -> str:
    master, slave = pty.openpty()
    env = os.environ.copy()
    env["HOME"] = str(home)
    env["TERM"] = "xterm-256color"
    env["PATH"] = f"{Path(CHEZMOI).parent}:{env.get('PATH', '')}"
    env.pop("DOTFILES_PROMPT", None)
    proc = subprocess.Popen(
        argv,
        stdin=slave,
        stdout=slave,
        stderr=slave,
        env=env,
        close_fds=True,
    )
    os.close(slave)
    buf = b""
    pending = list(steps)
    marked = 0
    started = time.time()

    def text() -> str:
        return visible(buf)

    try:
        while time.time() - started < timeout:
            if proc.poll() is not None and not pending:
                break
            readable, _, _ = select.select([master], [], [], 0.1)
            if readable:
                try:
                    chunk = os.read(master, 4096)
                except OSError:
                    break
                if not chunk:
                    break
                buf += chunk
                if b"\x1b[6n" in buf:
                    os.write(master, b"\x1b[1;1R")
                    buf = buf.replace(b"\x1b[6n", b"")
            if not pending:
                if proc.poll() is not None:
                    break
                continue
            kind = pending[0][0]
            current = text()
            if kind == "wait":
                if pending[0][1] in current:
                    pending.pop(0)
                    marked = len(current)
            elif kind == "send":
                time.sleep(pending[0][2])
                os.write(master, pending[0][1])
                pending.pop(0)
                marked = len(text())
            elif kind == "sleep":
                time.sleep(pending[0][1])
                pending.pop(0)
            elif kind == "absent":
                fresh = current[marked:]
                if pending[0][1] in fresh:
                    raise AssertionError(
                        f"saw {pending[0][1]!r} after a single key\n---\n{current}"
                    )
                pending.pop(0)
            else:
                raise AssertionError(kind)
        else:
            proc.kill()
            raise AssertionError(f"timed out\n--- output ---\n{text()}\n--- argv {argv} ---")
        if pending:
            proc.kill()
            raise AssertionError(f"unfinished {pending}\n---\n{text()}")
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait(timeout=5)
        os.close(master)
    code = proc.wait(timeout=5)
    if code != 0:
        raise AssertionError(f"exit {code}\n{text()}")
    return text()


def config_text(home: Path) -> str:
    path = home / ".config/chezmoi/chezmoi.toml"
    if not path.is_file():
        raise AssertionError(f"missing {path}")
    return path.read_text()


def check(label, argv_kind, script, style, herdr):
    parent = Path(tempfile.mkdtemp(prefix=f"prompt-{label}-"))
    try:
        repo = parent / "repo"
        home = parent / "home"
        repo.mkdir()
        home.mkdir()
        make_repo(repo)
        if argv_kind == "fresh":
            argv = [CHEZMOI, "init", str(repo)]
        elif argv_kind == "migrate":
            # migrate.sh reaches the questions with this same command.
            argv = ["sh", "-c", 'chezmoi init "$1"', "migrate", str(repo)]
        else:
            raise AssertionError(argv_kind)
        text = run_pty(argv, home, script)
        conf = config_text(home)
        if f'promptStyle = "{style}"' not in conf:
            raise AssertionError(f"{label}: style\n{conf}\n---\n{text}")
        if f"herdr = {herdr}" not in conf:
            raise AssertionError(f"{label}: herdr\n{conf}\n---\n{text}")
        print(f"ok {label} ({argv_kind})")
    finally:
        shutil.rmtree(parent, ignore_errors=True)


def main() -> None:
    if not Path(CHEZMOI).is_file():
        sys.exit(f"chezmoi not found at {CHEZMOI}")

    # A lone t must not advance. Then the rest of the word plus Enter does.
    full = [
        ("wait", "type oneline or twoline"),
        ("send", b"t", 0.2),
        ("sleep", 0.6),
        ("absent", "Install and configure herdr"),
        ("send", b"woline\r", 0.1),
        ("wait", "Install and configure herdr"),
        ("send", b"t", 0.2),
        ("sleep", 0.6),
        ("absent", "promptStyle"),
        ("send", b"rue\r", 0.1),
    ]
    check("full-words", "fresh", full, "twoline", "true")
    check("full-words-via-migrate-init", "migrate", full, "twoline", "true")

    # Enter accepts the defaults.
    defaults = [
        ("wait", "type oneline or twoline"),
        ("send", b"\r", 0.1),
        ("wait", "Install and configure herdr"),
        ("send", b"\r", 0.1),
    ]
    check("enter-defaults", "fresh", defaults, "oneline", "true")

    # t plus Enter is not a complete answer, so the style question repeats.
    rejected = [
        ("wait", "type oneline or twoline"),
        ("send", b"t\r", 0.1),
        ("wait", "full word oneline or twoline"),
        ("absent", "Install and configure herdr"),
        ("send", b"oneline\r", 0.1),
        ("wait", "Install and configure herdr"),
        ("send", b"no\r", 0.1),
    ]
    check("reject-single-t", "fresh", rejected, "oneline", "false")

    # No terminal: do not prompt, do not hang.
    parent = Path(tempfile.mkdtemp(prefix="prompt-notty-"))
    try:
        repo = parent / "repo"
        home = parent / "home"
        repo.mkdir()
        home.mkdir()
        make_repo(repo)
        env = os.environ.copy()
        env["HOME"] = str(home)
        env["PATH"] = f"{Path(CHEZMOI).parent}:{env.get('PATH', '')}"
        subprocess.run(
            [CHEZMOI, "init", str(repo)],
            env=env,
            stdin=subprocess.DEVNULL,
            check=True,
            timeout=30,
        )
        conf = config_text(home)
        if 'promptStyle = "oneline"' not in conf or "herdr = true" not in conf:
            raise AssertionError(conf)
        print("ok non-interactive defaults")
    finally:
        shutil.rmtree(parent, ignore_errors=True)


if __name__ == "__main__":
    main()
