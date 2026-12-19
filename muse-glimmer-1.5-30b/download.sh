#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p weights
cd weights
base=https://huggingface.co/unsloth/Muse-Glimmer-1.5-30B-GGUF/resolve/2f2d818a542e31d00203291df69713c8fbbf11bf
fetch() {
  if [[ ! -f $1 ]]; then
    curl -fL --retry 4 -C - -o "$1.part" "$base/$1"
    printf '%s  %s.part\n' "$2" "$1" | sha256sum -c -
    mv "$1.part" "$1"
  else
    printf '%s  %s\n' "$2" "$1" | sha256sum -c -
  fi
}
fetch Muse-Glimmer-1.5-30B-UD-Q4_K_XL.gguf 638bff03d01a73b9a6efb869f8044e629f42664e947d1fc41956cdc192d584fa
fetch dflash-Muse-Glimmer-1.5-30B-Q4_K_M.gguf 06617fd223cfaaa9ced6eb06d926a63e28b91f3ddfe9601de39933203f0e4be9
