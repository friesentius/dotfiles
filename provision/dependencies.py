"""Explicit profile provisioning. Only the package adapter can invoke sudo."""
import os
import platform
import re
import shutil
import subprocess
import tempfile
import tomllib
from pathlib import Path

from artifacts import ROOT, UnavailableArtifact, install, version

PROFILES = ("minimal", "server", "developer", "workstation")
TOOLS = tomllib.loads((ROOT / "packages.toml").read_text())["tool"]
NATIVE = {
    "arch": ("pacman", "-Syu", "--needed", "--noconfirm"),
    "debian": ("apt-get", "install", "-y"),
    "fedora": ("dnf", "install", "-y"),
    "suse": ("zypper", "--non-interactive", "install"),
    "alpine": ("apk", "add"),
}


def distribution():
    release = platform.freedesktop_os_release()
    for system in (release["ID"], *release.get("ID_LIKE", "").split()):
        if system in NATIVE:
            return system
        if system == "ubuntu":
            return "debian"
        if system.startswith(("opensuse", "sles")):
            return "suse"
    return None


def command_for(tool, spec):
    for candidate in (tool, *spec.get("aliases", [])):
        path = shutil.which(candidate)
        if not path:
            continue
        try:
            if spec.get("probe") == "compile":
                with tempfile.TemporaryDirectory() as scratch:
                    subprocess.run(
                        [path, "-x", "c++" if tool == "c++" else "c", "-o", scratch + "/test", "-"],
                        input=b"#include <stdio.h>\nint main(void) { return 0; }\n",
                        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30, check=True,
                    )
            elif "minimum" in spec or "exact" in spec:
                actual = version(path)
                if not actual:
                    continue
                if "exact" in spec and actual[1] != spec["exact"]:
                    continue
                if "minimum" in spec:
                    parse = lambda value: tuple(int(part) for part in value.split("."))
                    if parse(actual[1]) < parse(spec["minimum"]):
                        continue
            elif tool == "win32yank.exe":
                if not version(path):
                    continue
        except (OSError, subprocess.SubprocessError):
            continue
        return path
    return None


def enabled(spec, data):
    if PROFILES.index(spec.get("profile", "minimal")) > PROFILES.index(data["profile"]):
        return False
    if spec.get("feature") and not data.get(spec["feature"]):
        return False
    capability = spec.get("capability")
    if capability == "wayland":
        return bool(os.environ.get("WAYLAND_DISPLAY"))
    if capability == "x11":
        return bool(os.environ.get("DISPLAY"))
    if capability == "wsl":
        return ("microsoft" in platform.release().lower()
                and bool(Path("/proc/sys/fs/binfmt_misc/WSLInterop").exists()
                         or os.environ.get("WSL_INTEROP")))
    return True


def provision(home, data, system_packages, report=print):
    selected = {tool: spec for tool, spec in TOOLS.items() if enabled(spec, data)}
    available = {tool: command_for(tool, spec) for tool, spec in selected.items()}
    distro = distribution()
    failed = False
    if system_packages and distro:
        packages = sorted({pkg for tool, spec in selected.items() if not available[tool]
                           for pkg in spec.get(distro, "").split()})
        if packages:
            sudo = [] if os.geteuid() == 0 else ["sudo"]
            try:
                if sudo and not shutil.which("sudo"):
                    raise ValueError("sudo is unavailable")
                if distro == "debian":
                    subprocess.run([*sudo, "apt-get", "update"], check=True)
                subprocess.run([*sudo, *NATIVE[distro], *packages], check=True)
            except (OSError, ValueError, subprocess.SubprocessError) as error:
                report(f"failed native packages: {error}")
                failed = True
    elif system_packages:
        report("unavailable: native package adapter for this distribution")
        failed = True

    for tool, spec in selected.items():
        recognized = command_for(tool, spec)
        if recognized:
            state = "reused" if available[tool] else "installed"
            report(f"{state}: {tool} ({recognized})")
            continue
        try:
            installed = install(spec.get("artifact", tool), home)
            report(f"installed: {tool} ({installed})")
        except UnavailableArtifact as error:
            report(f"unavailable: {tool}: {error}")
            failed = True
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            report(f"failed: {tool}: {error}")
            failed = True

    for tool, native in (
        ("zsh-autosuggestions", ["/usr/share/zsh-autosuggestions", "/usr/share/zsh/plugins/zsh-autosuggestions"]),
        ("zsh-syntax-highlighting", ["/usr/share/zsh-syntax-highlighting", "/usr/share/zsh/plugins/zsh-syntax-highlighting"]),
    ):
        path = home / ".local/share/zsh" / tool / (tool + ".zsh")
        if path.is_file() or any((Path(base) / path.name).is_file() for base in native):
            report(f"reused: {tool}")
            continue
        try:
            install(tool, home, path)
            report(f"installed: {tool}")
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            report(f"failed: {tool}: {error}")
            failed = True

    if "mise" in selected and command_for("mise", selected["mise"]):
        try:
            subprocess.run(["mise", "trust", ROOT / "mise.toml"], cwd=ROOT, check=True)
            subprocess.run(["mise", "install", "--locked", "node", "rust"], cwd=ROOT, check=True)
        except (OSError, subprocess.SubprocessError) as error:
            report(f"failed: locked Mise toolchain: {error}")
            failed = True
    return not failed


def mise_exec(*args):
    return ["mise", "-C", ROOT, "exec", "node", "rust", "--", *args]
