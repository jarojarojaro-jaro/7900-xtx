#!/usr/bin/env bash
# Download the model (15.5 GB) and the n-gram table (21.8 GB) and check SHA-256.
# Requires the Hugging Face CLI: pip install -U "huggingface_hub[cli]"
set -euo pipefail

MODELS="${MODELS:-$HOME/models/qwen4}"
mkdir -p "$MODELS"
cd "$MODELS"

MODEL_REPO=SC117/Qwen4-35B-A3B-abliterated-GSQ-RCO-GGUF
MODEL_FILE=Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-abliterated-00001-of-00002.gguf
MODEL_SHA=8c10000e08a4c97def0fdddf0aeda3bb9c801c832eb256d56aee03c0b5e4b4f3

PLE_REPO=unsloth/Qwen4-35B-A3B-GGUF
PLE_PATH=engram/Qwen4-35B-A3B-engram-Q8_0.gguf_file
PLE_FILE=Qwen4-35B-A3B-engram-Q8_0.gguf_file
PLE_SHA=0d6fdae2bf06db3dc0275cc307f147b2b4f74d0c1406f22713a6ee45ce4e31ec

[ -f "$MODEL_FILE" ] || hf download "$MODEL_REPO" "$MODEL_FILE" --local-dir .
if [ ! -f "$PLE_FILE" ]; then
  hf download "$PLE_REPO" "$PLE_PATH" --local-dir .
  mv "$PLE_PATH" "$PLE_FILE"
  rmdir engram 2>/dev/null || true
fi

echo "$MODEL_SHA  $MODEL_FILE" | sha256sum -c -
echo "$PLE_SHA  $PLE_FILE" | sha256sum -c -
