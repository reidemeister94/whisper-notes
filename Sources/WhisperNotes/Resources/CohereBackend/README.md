# Cohere Backend

This directory is bundled with WhisperNotes and contains the local Python backend
for Cohere Transcribe 03-2026. It runs the model with MLX-Audio on Apple Silicon.

The app runs `cohere_transcribe.py <audio> --language <code>` with the Python of
`~/Library/Application Support/WhisperNotes/CohereBackend/venv` and reads the text
from stdout. Run `setup_cohere_backend.sh` once to create that venv with `uv`.
