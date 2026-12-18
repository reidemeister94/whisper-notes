#!/usr/bin/env bash
# Creates or upgrades the Cohere backend venv with uv, then loads the model once so the
# first transcription does not wait for the 4 GB download. Safe to run again.
# Usage: setup_cohere_backend.sh [--no-model]
set -euo pipefail

BACKEND_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_SUPPORT="${WHISPER_NOTES_COHERE_HOME:-"$HOME/Library/Application Support/WhisperNotes/CohereBackend"}"
VENV_DIR="$APP_SUPPORT/venv"
PYTHON="$VENV_DIR/bin/python"

case "${1:-}" in
  "") LOAD_MODEL=1 ;;
  --no-model) LOAD_MODEL=0 ;;
  *) echo "Usage: $0 [--no-model]" >&2; exit 2 ;;
esac

if ! command -v uv >/dev/null 2>&1; then
  echo "uv not found. Install it with: brew install uv" >&2
  exit 1
fi

mkdir -p "$APP_SUPPORT"
# Without the stamp the app sees the venv as not ready, so no transcription starts on a half-replaced venv.
rm -f "$VENV_DIR/requirements.sha256"
uv venv --allow-existing --python 3.12 "$VENV_DIR"
# sync, not install: the venv then matches requirements.txt exactly, also after an upgrade.
uv pip sync --python "$PYTHON" "$BACKEND_DIR/requirements.txt"
# The app compares this stamp with its bundled requirements.txt to tell a current venv from a stale one.
shasum -a 256 "$BACKEND_DIR/requirements.txt" | cut -d ' ' -f 1 >"$VENV_DIR/requirements.sha256"

if [[ $LOAD_MODEL == 1 ]]; then
  echo "Loading Cohere Transcribe 2. The first run downloads about 4 GB."
  response="$(echo '{"id":"setup","op":"load"}' | "$PYTHON" "$BACKEND_DIR/cohere_transcribe.py" --serve)"
  if [[ $response != *'"ok": true'* ]]; then
    echo "Model load failed: $response" >&2
    exit 1
  fi
fi

echo "Cohere backend ready: $PYTHON"
