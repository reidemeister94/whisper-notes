"""The setup script, with a stub uv on PATH."""

import os
import subprocess
from pathlib import Path

import cohere_transcribe as backend

SETUP = Path(backend.__file__).with_name("setup_cohere_backend.sh")


def test_the_stamp_is_gone_while_the_venv_is_replaced(tmp_path: Path) -> None:
    stamp = tmp_path / "home" / "venv" / "requirements.sha256"
    stamp.parent.mkdir(parents=True)
    stamp.write_text("old\n")
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()
    uv = bin_dir / "uv"
    # The sync records whether the app would still see a ready venv, then fails.
    uv.write_text(
        f'#!/bin/bash\n[[ "$1 $2" == "pip sync" ]] || exit 0\n'
        f'[[ -e "{stamp}" ]] && echo stamped > "{tmp_path}/seen"\nexit 1\n'
    )
    uv.chmod(0o755)
    env = {
        **os.environ,
        "PATH": f"{bin_dir}:/usr/bin:/bin",
        "WHISPER_NOTES_COHERE_HOME": str(tmp_path / "home"),
    }

    result = subprocess.run(
        ["bash", str(SETUP), "--no-model"], env=env, capture_output=True, text=True, check=False
    )

    assert result.returncode == 1
    assert not (tmp_path / "seen").exists()
    assert not stamp.exists()
