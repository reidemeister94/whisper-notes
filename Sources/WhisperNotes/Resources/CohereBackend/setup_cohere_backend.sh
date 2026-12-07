#!/usr/bin/env bash
set -euo pipefail

BACKEND_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_SUPPORT="${WHISPER_NOTES_COHERE_HOME:-"$HOME/Library/Application Support/WhisperNotes/CohereBackend"}"
VENV_DIR="$APP_SUPPORT/venv"

if ! command -v uv >/dev/null 2>&1; then
  echo "uv not found. Install it with: brew install uv" >&2
  exit 1
fi

mkdir -p "$APP_SUPPORT"
uv venv --allow-existing --python 3.12 "$VENV_DIR"
uv pip install --python "$VENV_DIR/bin/python" -r "$BACKEND_DIR/requirements.txt"

cat <<EOF
Cohere backend ready: $VENV_DIR/bin/python

The model is gated. If the first transcription fails with an access error,
accept the terms at https://huggingface.co/CohereLabs/cohere-transcribe-03-2026
and run: $VENV_DIR/bin/hf auth login
EOF
