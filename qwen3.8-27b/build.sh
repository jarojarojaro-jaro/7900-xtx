#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
root=$PWD
rev=e60eff95f
export ROCM_PATH=${ROCM_PATH:-/opt/rocm/core-10.0}
if [[ ! -d llama.cpp/.git ]]; then
  git clone --no-checkout --filter=blob:none https://github.com/ggml-org/llama.cpp.git llama.cpp
  git -C llama.cpp checkout --detach "$rev"
fi
cd llama.cpp
[[ $(git rev-parse HEAD) == "$rev"* ]] || { echo 'Wrong llama.cpp revision' >&2; exit 1; }
git apply --reverse --check "$root/engine.patch" 2>/dev/null || git apply "$root/engine.patch"
cmake -S . -B build-hip -DCMAKE_BUILD_TYPE=Release -DCMAKE_PREFIX_PATH="$ROCM_PATH" \
  -DCMAKE_HIP_COMPILER="$ROCM_PATH/lib/llvm/bin/clang++" -DGGML_HIP=ON -DGPU_TARGETS=gfx1100 \
  -DGGML_HIP_GRAPHS=ON -DGGML_HIP_NO_VMM=ON -DGGML_NATIVE=ON -DLLAMA_BUILD_TESTS=OFF
cmake --build build-hip --target llama-server -j "${JOBS:-2}"
