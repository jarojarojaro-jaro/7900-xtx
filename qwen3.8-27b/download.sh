#!/usr/bin/env bash
# MODEL=ud (default) or MODEL=uncensored. The uncensored repository is gated: accept its terms and set HF_TOKEN.
set -euo pipefail
cd "$(dirname "$0")"
auth=()
case ${MODEL:-ud} in
  ud) repo=unsloth/Qwen3.8-27B-GGUF rev=4af51b3542f775b0a8e4b310bfb3f17e01c306c9
      file=Qwen3.8-27B-UD-Q4_K_XL.gguf sha=2a5f3565f39cf885103da591182c1266da64745737b42b452fd3e675369f1211 ;;
  uncensored) repo=orcarouter/Qwen3.8-27B-Uncensored-GGUF rev=5675e6442292523505cb269a89ee9db9393e76c4
      file=Qwen3.8-27B-Uncensored-Q4_K_M.gguf sha=3445102e9cde5d562508642c100a2f5ac3368a5a3f748442811d7a95daee3bec
      [[ -z ${HF_TOKEN:-} ]] || auth=(-H "Authorization: Bearer $HF_TOKEN") ;;
  *) echo 'Expected MODEL=ud or MODEL=uncensored' >&2; exit 2 ;;
esac
mkdir -p weights
cd weights
if [[ ! -f $file ]]; then
  curl -fL --retry 4 -C - "${auth[@]}" -o "$file.part" "https://huggingface.co/$repo/resolve/$rev/$file"
  printf '%s  %s.part\n' "$sha" "$file" | sha256sum -c -
  mv "$file.part" "$file"
else
  printf '%s  %s\n' "$sha" "$file" | sha256sum -c -
fi
