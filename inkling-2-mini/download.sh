#!/usr/bin/env bash
# Run after build.sh: the last step reads the tokenizer out of the GGUF.
set -euo pipefail
cd "$(dirname "$0")"
root=$PWD
mkdir -p weights
cd weights
fetch() {
  local url=$1 file=$2 sha=$3
  if [[ ! -f $file ]]; then
    curl -fL --retry 4 -C - -o "$file.part" "$url"
    printf '%s  %s.part\n' "$sha" "$file" | sha256sum -c -
    mv "$file.part" "$file"
  else
    printf '%s  %s\n' "$sha" "$file" | sha256sum -c -
  fi
}
hf=https://huggingface.co
gguf=Inkling-2-Mini-Uncensored-AD-Q4_K.gguf
fetch $hf/AtomicChat/Inkling-2-Mini-Uncensored-GGUF/resolve/2e6b4ff97f7db71b30bf472fb76d7bf66b60f9c8/$gguf $gguf \
  36e99f1f56ca33cb356f19d7e3822938f65af1cde978ad13170238928d4c955f
fetch $hf/thinkingmachines/Inkling-2-Mini/resolve/5703cc202c340ac1bfcaa761345d5fd4cfc1d21c/mtp.safetensors mtp.safetensors \
  7c3b651317f01f73bcf4e1dceba66ef8b7e1a1eac6bc171e882e690a4b10a1d2
# 32,834-token draft shortlist from Nib (Apache-2.0)
fetch https://raw.githubusercontent.com/Chromadera/nib/67290a3871893ffca0fe72b5c9d35cb1d8ab5fe9/models/draft_shortlist.bin \
  draft_shortlist.bin 6ce69b27d20cbc88a33b85b9acc73ddd35205d09256d207852d78feafeb412a5
cd "$root/maya"
"$root/venv/bin/python" tools/strata_tokenizer.py --gguf "$root/weights/$gguf" --out "$root/weights" \
  --chat-template tools/ik2/chat_template.jinja --check
