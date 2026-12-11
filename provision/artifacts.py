"""Select and install reviewed Linux release assets."""
import hashlib
import os
import platform
import re
import shutil
import stat
import subprocess
import tarfile
import tempfile
import tomllib
import urllib.request
import zipfile
from pathlib import Path, PurePosixPath

ROOT = Path(__file__).resolve().parent
RELEASES = tomllib.loads((ROOT / "releases.toml").read_text())
ARTIFACTS = RELEASES["artifact"]


class UnavailableArtifact(ValueError):
    """No published and reviewed fallback matches this host."""


def platform_key():
    arch = {"amd64": "x86_64", "arm64": "aarch64"}.get(platform.machine(), platform.machine())
    try:
        libc = "glibc" if os.confstr("CS_GNU_LIBC_VERSION") else None
    except (OSError, ValueError):
        libc = None
    if libc is None and list(Path("/lib").glob("ld-musl-*.so.1")):
        libc = "musl"
    return arch, libc


def select(tool, arch, libc):
    if libc not in ("glibc", "musl"):
        return None
    return next((entry for entry in ARTIFACTS if entry["tool"] == tool
                 and entry["arch"] == arch and entry["libc"] in (libc, "any")), None)


def fingerprint(path):
    try:
        mode = path.lstat().st_mode
    except FileNotFoundError:
        return None
    if stat.S_ISLNK(mode):
        return ["link", os.readlink(path)]
    if stat.S_ISDIR(mode):
        return ["directory", stat.S_IMODE(mode)]
    if not stat.S_ISREG(mode):
        return ["special"]
    if not mode & 0o444:
        raise PermissionError(f"Unreadable file: {path}")
    with path.open("rb") as file:
        return ["file", stat.S_IMODE(mode), hashlib.file_digest(file, "sha256").hexdigest()]


def check_parents(path, home):
    for parent in reversed(path.relative_to(home).parents):
        target = home / parent
        if target.is_symlink() or (target.exists() and not target.is_dir()):
            raise ValueError(f"Unsafe parent: {target}")
        if target.exists() and not os.access(target, os.R_OK | os.X_OK):
            raise PermissionError(f"Unreadable parent: {target}")


def download(entry, path):
    url = entry["url"]
    if not url.startswith("https://"):
        raise ValueError(f"HTTPS required: {url}")
    with urllib.request.urlopen(url, timeout=60) as response:
        if not response.geturl().startswith("https://"):
            raise ValueError("Download redirected away from HTTPS")
        with path.open("xb") as file:
            shutil.copyfileobj(response, file)
    with path.open("rb") as file:
        actual = hashlib.file_digest(file, "sha256").hexdigest()
    if actual != entry["sha256"]:
        raise ValueError(f"Bad SHA-256 for {url}: {actual}")


def verify_signature(entry, stage):
    signature = RELEASES.get("signatures", {}).get(entry["tool"])
    cosign = shutil.which("cosign")
    if not signature or not cosign:
        return
    for kind, asset in signature.items():
        download(asset, stage / kind)
    subprocess.run([cosign, "verify-blob", "--key", stage / "key",
                    "--bundle", stage / "bundle", stage / "checksums"],
                   check=True, timeout=120)
    expected = [entry["sha256"], entry["url"].rsplit("/", 1)[-1]]
    if not any(line.split() == expected for line in (stage / "checksums").read_text().splitlines()):
        raise ValueError("Signed upstream checksums do not match the selected artifact")


def safe_member(name):
    path = PurePosixPath(name)
    if (not path.parts or path.is_absolute() or ".." in path.parts
            or "\\" in name or ":" in name):
        raise ValueError(f"Unsafe archive member: {name}")
    return path


def unpack(entry, blob, directory):
    member = entry.get("member")
    if not member:
        return blob
    if entry["url"].endswith(".zip"):
        with zipfile.ZipFile(blob) as archive:
            for item in archive.infolist():
                safe_member(item.filename)
                if stat.S_ISLNK(item.external_attr >> 16):
                    raise ValueError(f"Archive symlink: {item.filename}")
            with archive.open(member) as source, (directory / "binary").open("xb") as target:
                shutil.copyfileobj(source, target)
        return directory / "binary"
    with tarfile.open(blob) as archive:
        for item in archive.getmembers():
            if item.name == "." and item.isdir():
                continue
            relative = safe_member(item.name)
            if entry.get("skip_symlinks") and item.issym():
                continue
            if not item.isfile() and not item.isdir():
                raise ValueError(f"Unsupported archive object: {item.name}")
            if item.isdir() or (not entry.get("tree") and relative != PurePosixPath(member)):
                continue
            target = directory / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            with archive.extractfile(item) as source, target.open("xb") as file:
                shutil.copyfileobj(source, file)
            target.chmod(0o755 if item.mode & 0o111 else 0o644)
    return directory / member


def version(path, flags=("--version",), env=None):
    result = subprocess.run([path, *flags], text=True, stderr=subprocess.STDOUT,
                            stdout=subprocess.PIPE, timeout=15, check=True, env=env)
    return re.search(r"(?<![\d.])(\d+(?:\.\d+){1,2})(?![\d.])", result.stdout)


def install(tool, home, destination=None):
    entry = select(tool, *platform_key())
    if not entry:
        raise UnavailableArtifact(f"No verified asset for {tool} on {platform_key()}")
    name = "win32yank.exe" if tool == "win32yank" else tool
    target = destination or home / ".local/bin" / name
    check_parents(target, home)
    if target.exists() or target.is_symlink():
        raise ValueError(f"Keeping existing {target}. Move it after review to install a fallback.")
    target.parent.mkdir(parents=True, exist_ok=True)
    store = home / ".local/share/dotfiles/releases"
    check_parents(store / "artifact", home)
    store.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".stage-", dir=store) as stage:
        stage = Path(stage)
        blob = stage / "download"
        download(entry, blob)
        verify_signature(entry, stage)
        binary = unpack(entry, blob, stage)
        if binary == blob:
            binary = blob.rename(stage / name)
        if tool in ("zsh-autosuggestions", "zsh-syntax-highlighting"):
            subprocess.run(["zsh", "-n", binary], check=True)
        else:
            binary.chmod(0o755)
            probe = stage / "probe-home"
            probe.mkdir()
            env = {**os.environ, "HOME": str(probe), "XDG_CONFIG_HOME": str(probe / "config"),
                   "XDG_DATA_HOME": str(probe / "data"), "XDG_STATE_HOME": str(probe / "state"),
                   "XDG_CACHE_HOME": str(probe / "cache")}
            try:
                actual = version(binary, env=env)
            except subprocess.CalledProcessError as error:
                raise ValueError(f"{tool} failed the version probe: {error.stdout.strip()}") from error
            if not actual or actual[1] != entry["version"]:
                raise ValueError(f"{tool} did not report pinned version {entry['version']}")
        if entry.get("tree"):
            final = store / (tool + "-" + entry["sha256"])
            if final.exists() or final.is_symlink():
                raise ValueError(f"Review existing orphaned release directory {final}")
            (stage / entry["tree"]).rename(final)
            member = Path(entry["member"]).relative_to(entry["tree"])
            target.symlink_to(os.path.relpath(final / member, target.parent))
        else:
            with tempfile.TemporaryDirectory(prefix=".publish-", dir=target.parent) as publish:
                staged = Path(publish) / name
                shutil.copy2(binary, staged)
                os.link(staged, target)
    return target
