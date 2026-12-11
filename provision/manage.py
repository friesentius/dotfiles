"""Bootstrap, conflict checks, configuration backup, and explicit sync commands."""
import argparse
import datetime
import fcntl
import hashlib
import json
import os
import shutil
import stat
import subprocess
import sys
import tarfile
import tempfile
import tomllib
from pathlib import Path

from artifacts import ROOT, check_parents, fingerprint, install, safe_member
from dependencies import PROFILES, command_for, mise_exec, provision

REPO = ROOT.parent
HOME = Path.home().absolute()
STATE = HOME / ".local/state/dotfiles"
CONFIG = HOME / ".config/chezmoi/chezmoi.toml"
BARE = HOME / ".dotfiles"


def private_directory(path):
    check_parents(path, HOME)
    if path.is_symlink() or (path.exists() and not path.is_dir()):
        raise ValueError(f"Unsafe state directory: {path}")
    path.mkdir(mode=0o700, parents=True, exist_ok=True)
    if path.stat().st_uid != os.getuid() or path.stat().st_mode & 0o077:
        raise ValueError(f"State directory must be private: {path}")


def chezmoi(*args, **kwargs):
    return subprocess.run(
        ["chezmoi", "--source", REPO, "--destination", HOME, "--config", CONFIG,
         "--no-pager", "--mode=file", "--force=false", *args],
        check=True, **kwargs,
    )


def data_for(profile=None, *, adoption=False):
    check_parents(CONFIG, HOME)
    if CONFIG.with_name("chezmoistate.boltdb").is_symlink():
        raise ValueError("Unsafe Chezmoi state symlink")
    if CONFIG.is_symlink() or (CONFIG.exists() and not CONFIG.is_file()):
        raise ValueError(f"Unsafe Chezmoi config: {CONFIG}")
    if not CONFIG.exists():
        choice = profile or "minimal"
        if adoption and profile is None:
            print("For bare-checkout parity use --profile developer.")
        chezmoi("init", env={**os.environ, "DOTFILES_BOOTSTRAP_PROFILE": choice})
    data = tomllib.loads(CONFIG.read_text()).get("data", {})
    selected = data.get("profile")
    if selected not in PROFILES:
        raise ValueError(f"Set profile in {CONFIG} to one of {', '.join(PROFILES)}")
    if profile and profile != selected:
        raise ValueError(f"Profile is already {selected}. Review and edit {CONFIG} to change it.")
    full = selected in ("developer", "workstation")
    data.setdefault("editor", full)
    data.setdefault("herdr", full)
    return data


def targets():
    with tempfile.TemporaryFile() as file:
        chezmoi("archive", "--format", "tar", stdout=file)
        file.seek(0)
        entries = {}
        with tarfile.open(fileobj=file) as archive:
            for member in archive:
                name = str(safe_member(member.name))
                if member.isdir():
                    entries[name] = ["directory", member.mode]
                elif member.issym():
                    entries[name] = ["link", member.linkname]
                elif member.isfile():
                    with archive.extractfile(member) as source:
                        digest = hashlib.file_digest(source, "sha256").hexdigest()
                    entries[name] = ["file", member.mode, digest]
                else:
                    raise ValueError(f"Unsupported Chezmoi target: {name}")
        return entries


def preflight(expected, *, replace=False):
    prior = {}
    conflicts = []
    for name, target in expected.items():
        path = HOME / name
        check_parents(path, HOME)
        old = fingerprint(path)
        if old == target and old[0] == "link" and not path.exists():
            # A dangling existing link is always an adoption conflict.
            raise ValueError(f"Broken symlink: {path}")
        if old is not None and old != target:
            if old[0] == target[0] == "directory":
                conflicts.append(f"{path} (directory mode {old[1]:04o}, expected {target[1]:04o})")
            elif old[0] in ("file", "link") and target[0] in ("file", "link"):
                conflicts.append(str(path))
            else:
                raise ValueError(f"Wrong destination object: {path}")
        if old != target:
            prior[name] = old
    if conflicts and not replace:
        raise ValueError("Conflicting destination paths:\n  " + "\n  ".join(conflicts)
                         + "\nReview chezmoi diff and docs/migration.md before adoption.")
    return prior


def bare_git(*args):
    return subprocess.run(["git", "--git-dir", BARE, "--work-tree", HOME, *args],
                          check=True, stdout=subprocess.PIPE).stdout


def inspect_bare(expected):
    if BARE.is_symlink() or not BARE.is_dir():
        raise ValueError(f"Expected a real bare Git directory at {BARE}")
    records = {
        "HEAD": bare_git("rev-parse", "HEAD"),
        "refs": bare_git("for-each-ref"),
        "staged.patch": bare_git("diff", "--cached", "--binary"),
        "unstaged.patch": bare_git("diff", "--binary"),
        "untracked": bare_git("ls-files", "--others", "-z", "--", *(
            name for name, entry in expected.items() if entry[0] != "directory")),
    }
    if any(records[key] for key in ("staged.patch", "unstaged.patch", "untracked")):
        folder = Path(tempfile.mkdtemp(prefix="bare-review-", dir=STATE))
        for name, content in records.items():
            (folder / name).write_bytes(content)
        raise ValueError(f"Bare checkout has unresolved changes. Review the private records in {folder}.")
    return records


def snapshot(prior, expected, bare=None):
    stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    folder = Path(tempfile.mkdtemp(prefix=f"snapshot-{stamp}-", dir=STATE))
    saved = folder / "files"
    saved.mkdir()
    for name, old in prior.items():
        if old is not None and old[0] != "directory":
            path = saved / name
            path.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(HOME / name, path, follow_symlinks=False)
            if fingerprint(path) != old:
                raise ValueError(f"Destination changed while taking snapshot: {HOME / name}")
    if bare is not None:
        shutil.copytree(BARE, folder / "bare.git", symlinks=True)
        records = folder / "bare-records"
        records.mkdir()
        for name, content in bare.items():
            (records / name).write_bytes(content)
    (folder / "snapshot.json").write_text(json.dumps({
        "home": str(HOME), "before": prior, "after": {name: expected[name] for name in prior},
    }, indent=2) + "\n")
    print(f"Configuration snapshot: {folder}", flush=True)
    return folder


def rollback(folder):
    folder = folder.absolute()
    if folder.parent != STATE or not folder.name.startswith("snapshot-") or folder.is_symlink():
        raise ValueError(f"Choose a snapshot directory under {STATE}")
    record = json.loads((folder / "snapshot.json").read_text())
    if record["home"] != str(HOME):
        raise ValueError("Snapshot belongs to another destination")
    before, after = record["before"], record["after"]
    changed = []
    for name, old in before.items():
        path = HOME / safe_member(name)
        check_parents(path, HOME)
        current = fingerprint(path)
        # The earliest snapshots recorded only the type of newly created directories.
        if after[name] == ["directory"] and current and current[0] == "directory":
            current = ["directory"]
        if current not in (old, after[name]):
            raise ValueError(f"Rollback stopped because {path} changed after migration")
        if current != old:
            source = folder / "files" / name
            if old is not None and old[0] != "directory" and fingerprint(source) != old:
                raise ValueError(f"Invalid snapshot entry: {source}")
            changed.append(name)
    for name in sorted(changed, key=lambda item: len(Path(item).parts), reverse=True):
        target = HOME / name
        old = before[name]
        if old is None:
            if after[name][0] == "directory":
                if not any(target.iterdir()):
                    target.rmdir()
            else:
                target.unlink()
        elif old[0] == "directory":
            target.chmod(old[1])
        else:
            with tempfile.TemporaryDirectory(prefix=".rollback-", dir=target.parent) as stage:
                staged = Path(stage) / "restore"
                shutil.copy2(folder / "files" / name, staged, follow_symlinks=False)
                staged.replace(target)


def prepare(options):
    if not command_for("chezmoi", {"minimum": "2.69.0"}):
        install("chezmoi", HOME)
    return data_for(options.profile, adoption=BARE.exists())


def provision_profile(data, system_packages):
    flags = os.O_APPEND | os.O_CREAT | os.O_WRONLY | os.O_NOFOLLOW
    with os.fdopen(os.open(STATE / "provision.log", flags, 0o600), "a") as log:
        def report(message):
            print(message, flush=True)
            print(message, file=log, flush=True)

        print(f"\n{datetime.datetime.now(datetime.timezone.utc).isoformat()} {data['profile']}", file=log)
        return provision(HOME, data, system_packages, report=report)


def deploy(options):
    if (BARE.exists() or BARE.is_symlink()) and not options.adopt_bare:
        marker = STATE / "bare-adopted"
        if not marker.is_file():
            raise ValueError("Legacy ~/.dotfiles found. Read docs/migration.md and run adopt-bare.")
    if options.replace and not sys.stdin.isatty():
        raise ValueError("Backed-up replacement requires an interactive terminal")
    data = prepare(options)
    expected = targets()
    bare = inspect_bare(expected) if options.adopt_bare else None
    prior = preflight(expected, replace=options.replace)
    chezmoi("diff" if options.replace else "status")
    if not options.config_only and not provision_profile(data, options.system_packages):
        raise ValueError("Profile provisioning is incomplete. Resolve the listed items or rerun --config-only.")
    if preflight(expected, replace=options.replace) != prior:
        raise ValueError("Destination changed during provisioning. Review and retry.")
    if prior or bare is not None:
        snapshot(prior, expected, bare)
    if prior:
        if preflight(expected, replace=options.replace) != prior:
            raise ValueError("Destination changed during backup. Review and retry.")
        args = ["--interactive"] if options.replace else ["--error-on-conflict"]
        chezmoi("apply", *args)
    chezmoi("verify")
    if options.adopt_bare:
        (STATE / "bare-adopted").touch(mode=0o600)
        print("Smoke-test a new shell and retire the old alias in any running shell.")


def editor_sync():
    if not data_for().get("editor"):
        raise ValueError("Enable the editor in local Chezmoi data and deploy it first")
    subprocess.run(mise_exec("nvim", "--headless",
                             "-c", "lua dofile(vim.env.DOTFILES_EDITOR_SCRIPT)", "-c", "qa!"),
                   check=True, env={**os.environ, "DOTFILES_EDITOR_SYNC": "1",
                                    "DOTFILES_EDITOR_SCRIPT": str(ROOT / "editor-sync.lua")})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", nargs="?", default="install",
                        choices=("install", "adopt-bare", "provision", "rollback", "editor-sync",
                                 "herdr-sync"))
    parser.add_argument("snapshot", nargs="?", type=Path)
    parser.add_argument("--profile", choices=PROFILES)
    parser.add_argument("--system-packages", action="store_true")
    parser.add_argument("--config-only", action="store_true")
    parser.add_argument("--replace", action="store_true", help="interactive backed-up adoption")
    parser.add_argument("--reconcile", action="store_true", help="review Herdr revision changes")
    options = parser.parse_args()
    if options.config_only and (options.system_packages or options.command == "provision"):
        parser.error("--config-only runs configuration deployment alone")
    options.adopt_bare = options.command == "adopt-bare"
    os.environ["PATH"] = str(HOME / ".local/bin") + os.pathsep + os.environ["PATH"]
    os.umask(0o022)
    if HOME.is_symlink() or not HOME.is_dir():
        raise ValueError(f"Expected a real home directory: {HOME}")
    private_directory(STATE)
    flags = os.O_APPEND | os.O_CREAT | os.O_WRONLY | os.O_NOFOLLOW
    with os.fdopen(os.open(STATE / "operation.lock", flags, 0o600), "a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if options.command == "rollback":
            if options.snapshot is None:
                parser.error("rollback requires a snapshot directory")
            rollback(options.snapshot)
        elif options.command == "provision":
            if not provision_profile(prepare(options), options.system_packages):
                raise ValueError("Profile provisioning is incomplete.")
        elif options.command == "editor-sync":
            editor_sync()
        elif options.command == "herdr-sync":
            from herdr import sync
            sync(HOME, options.reconcile)
        else:
            deploy(options)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(f"dotfiles: {error}", file=sys.stderr)
        sys.exit(1)
