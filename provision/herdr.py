"""Review and reconcile pinned plugins from a live local Herdr pane."""
import json
import os
import shlex
import shutil
import subprocess
import sys
import tempfile
import tomllib
from pathlib import Path

from artifacts import ROOT, check_parents, download, platform_key, select
from dependencies import command_for, mise_exec

PINS = tomllib.loads((ROOT / "herdr-plugins.toml").read_text())["plugin"]


def herdr(*args, capture=False, **kwargs):
    result = subprocess.run(["herdr", *args], check=True, text=True,
                            stdout=subprocess.PIPE if capture else None, **kwargs)
    return result.stdout


def inventory(*, env=None):
    response = json.loads(herdr("plugin", "list", "--json", capture=True, env=env))
    return {plugin["plugin_id"]: plugin for plugin in response["result"]["plugins"]}


def saved_inventory():
    # Herdr installs into its registry. A running session sees changes after a reload.
    with tempfile.TemporaryDirectory(prefix="herdr-inventory-") as tmp:
        env = {**os.environ, "HERDR_SOCKET_PATH": str(Path(tmp) / "absent.sock")}
        env.pop("HERDR_SESSION", None)
        env.pop("HERDR_CLIENT_SOCKET_PATH", None)
        return inventory(env=env)


def reload_config():
    result = json.loads(herdr("server", "reload-config", capture=True))["result"]
    if result["status"] != "applied":
        raise ValueError(f"Herdr configuration reload failed: {result}")
    print("Herdr reloaded the configuration.", flush=True)


def matches(plugin, pin):
    source = plugin["source"]
    repo = f'{source.get("owner")}/{source.get("repo")}'
    return (source.get("kind") == "github" and repo.lower() == pin["source"].lower()
            and not source.get("subdir") and source.get("resolved_commit") == pin["commit"])


def seed_splits(home):
    for source in (ROOT / "split-defaults").glob("*/herdr-splits.conf"):
        directory = Path(herdr("plugin", "config-dir", source.parent.name, capture=True).strip())
        target = directory / source.name
        check_parents(target, home)
        try:
            with target.open("xb") as file:
                file.write(source.read_bytes())
        except FileExistsError:
            pass


def sync(home, reconcile):
    if not os.environ.get("HERDR_PANE_ID") or not (
        os.environ.get("HERDR_SESSION") or os.environ.get("HERDR_SOCKET_PATH")
    ):
        raise ValueError("Run herdr-sync in a pane of the intended local Herdr session")
    if not command_for("herdr", {"exact": "0.9.5"}):
        raise ValueError("Herdr 0.9.5 is required for this plugin set")
    herdr("workspace", "list", capture=True)
    installed = saved_inventory()
    pending = []
    blocked = False
    for pin in PINS:
        plugin_id = pin["id"]
        existing = installed.get(plugin_id)
        if existing and matches(existing, pin):
            print(f"reused: {plugin_id} at {pin['commit']}", flush=True)
            continue
        if existing:
            source = existing["source"]
            owner_repo = f'{source.get("owner")}/{source.get("repo")}'
            if (source["kind"] != "github" or source.get("subdir")
                    or owner_repo.lower() != pin["source"].lower()):
                print(f"keeping locally owned or unrelated {plugin_id}", flush=True)
                blocked = True
                continue
            print(f"revision drift: {plugin_id} at {source.get('resolved_commit')}", flush=True)
            if not reconcile:
                blocked = True
                continue
        print(f"{plugin_id}: {pin['source']} at {pin['commit']}"
              f" | build: {shlex.join(pin['build']) or 'none'}", flush=True)
        pending.append((pin, existing))
    if blocked:
        raise ValueError("Review local plugins and use --reconcile for revision drift")
    if not pending:
        seed_splits(home)
        live = inventory()
        if any(not matches(live.get(pin["id"], {"source": {}}), pin) for pin in PINS):
            reload_config()
        return
    if not sys.stdin.isatty() or input("Install the listed Herdr pins? [y/N] ").strip().lower() != "y":
        raise ValueError("Herdr plugin installation requires interactive approval")

    # Build in the caller environment using Mise. The Herdr server keeps running.
    runtime_env = dict(item.split("=", 1) for item in
                       subprocess.check_output(mise_exec("env", "-0"), text=True).split("\0") if item)
    runtime_path = runtime_env["PATH"]
    cargo = shutil.which("cargo", path=runtime_path)
    if not cargo:
        raise ValueError("Provision Cargo before installing Herdr plugins")
    with tempfile.TemporaryDirectory(prefix="dotfiles-herdr-build-") as tmp:
        wrappers = Path(tmp)
        script = wrappers / "cargo"
        script.write_text(
            '#!/bin/sh\n'
            'if [ "$1" = build ]; then\n'
            '  case " $* " in *" --locked "*) ;; *) set -- "$@" --locked ;; esac\n'
            'fi\n'
            f'exec {shlex.quote(cargo)} "$@"\n'
        )
        script.chmod(0o700)
        curl_script = wrappers / "curl"
        curl_script.write_text(f'#!{sys.executable}\n'
                               f'import sys\nsys.path.insert(0, {str(ROOT)!r})\n'
                               'from herdr import plugin_curl\nplugin_curl()\n')
        curl_script.chmod(0o700)
        env = {**runtime_env, "PATH": tmp + os.pathsep + runtime_path,
               "PYTHONDONTWRITEBYTECODE": "1"}
        for pin, _ in pending:
            if saved_inventory().get(pin["id"]) != installed.get(pin["id"]):
                raise ValueError(f"Inventory changed while reviewing {pin['id']}")
            herdr("plugin", "install", "--yes", "--ref", pin["commit"], pin["source"], env=env)

    seed_splits(home)
    reload_config()
    actual = inventory()
    for pin, previous in pending:
        plugin_id = pin["id"]
        if not matches(actual.get(plugin_id, {"source": {}}), pin):
            raise ValueError(f"Herdr did not activate the reviewed pin for {plugin_id}")
        if previous and not previous["enabled"]:
            herdr("plugin", "disable", plugin_id)


def plugin_curl():
    """Guard nested downloads from the reviewed Linux install scripts."""
    args = sys.argv[1:]
    urls = [arg for arg in args if arg.startswith("https://")]
    if len(urls) != 1:
        sys.exit("Unexpected plugin download invocation")
    url = urls[0]
    if url.startswith("https://github.com/ChmaraX/herdr-gitview/"):
        # Prefer the locked Cargo build to upstream tar extraction.
        sys.exit(1)
    if url.startswith("https://github.com/ChmaraX/herdr-nvim/"):
        entry = select("herdr-nvim", *platform_key())
        if not entry or url != entry["url"] or args != ["-fsSL", url, "-o", "bin/herdr-nvim.tmp"]:
            sys.exit(1)
        try:
            download(entry, Path(args[-1]))
        except (OSError, ValueError) as error:
            sys.exit(str(error))
        return
    if url.startswith("https://github.com/lmilojevicc/herdr-last/releases/download/"):
        tool = "herdr-last-checksums" if url.endswith("/SHA256SUMS") else "herdr-last"
        entry = select(tool, *platform_key())
        if not entry or url != entry["url"] or args[:-1] != [
            "--fail", "--silent", "--show-error", "--location", url, "--output",
        ]:
            sys.exit("Unexpected herdr-last release download")
        try:
            download(entry, Path(args[-1]))
        except (OSError, ValueError) as error:
            sys.exit(str(error))
        return
    sys.exit(f"Unexpected plugin download: {url}")
