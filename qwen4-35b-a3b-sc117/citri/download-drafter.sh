#!/usr/bin/env bash
# The DFlash2 drafter, 0.8 GB. Run ../scripts/download-model.sh first for the model and the n-gram table.
set -euo pipefail
q=${MODELS:-$HOME/models/qwen4}
mkdir -p "$q" && cd "$q"
file=Qwen4-35B-A3B-DFlash2-BF16.gguf sha=f06ee2892f8fb7c7124eb8487c1c36a7739dce41fb295cc6e29f3fe4941b7d5b
if [[ ! -f $file ]]; then
  curl -fL --retry 4 -C - -o "$file.part" "https://huggingface.co/gufo-org/Qwen4-35B-A3B-DFlash2-GGUF/resolve/66d7eb473e4a26ce6331e7cf78a2551b439e341a/$file"
  printf '%s  %s.part\n' "$sha" "$file" | sha256sum -c -
  mv "$file.part" "$file"
else
  printf '%s  %s\n' "$sha" "$file" | sha256sum -c -
fi
