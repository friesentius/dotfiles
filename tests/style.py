"""Run the same pinned StyLua check locally and in CI."""
import os
import subprocess
import sys
import tempfile
from pathlib import Path

repo = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(repo / "provision"))
from artifacts import install

with tempfile.TemporaryDirectory(prefix="dotfiles-stylua-") as temp:
    executable = install("stylua", Path(temp))
    subprocess.run([executable, "--config-path", repo / ".stylua.toml", *sys.argv[1:], "home/dot_config/nvim", "provision/editor-sync.lua", "tests/editor-smoke.lua"],
                   cwd=repo, check=True, env=os.environ)
