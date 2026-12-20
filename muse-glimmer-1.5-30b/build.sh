#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
root=$PWD
case ${ENGINE:-citri} in
  citri) exec bash citri/build.sh ;;
  hip) ;;
  *) echo 'Expected ENGINE=citri or ENGINE=hip' >&2; exit 2 ;;
esac
rev=075e6c75d97b12089026c8cfa78256ae3ba183da
export ROCM_PATH=${ROCM_PATH:-/opt/rocm}
export PATH="$ROCM_PATH/bin:$PATH"
if [[ ! -d llama.cpp/.git ]]; then
  git clone --no-checkout --filter=blob:none https://github.com/ggml-org/llama.cpp.git llama.cpp
  git -C llama.cpp checkout --detach "$rev"
fi
cd llama.cpp
[[ $(git rev-parse HEAD) == "$rev" ]] || { echo 'Wrong llama.cpp revision' >&2; exit 1; }
for patch in "$root"/{lds,prefix,long-context}.patch; do
  if ! git apply --recount --reverse --check "$patch" 2>/dev/null; then
    git apply --recount "$patch"
  fi
done
cmake -S . -B build-hip -DCMAKE_BUILD_TYPE=Release -DCMAKE_PREFIX_PATH="$ROCM_PATH" \
  -DGGML_HIP=ON -DGPU_TARGETS=gfx1100 -DGGML_HIP_GRAPHS=ON -DGGML_HIP_NO_VMM=ON -DGGML_NATIVE=ON
cmake --build build-hip --target llama-server -j "${JOBS:-2}"
