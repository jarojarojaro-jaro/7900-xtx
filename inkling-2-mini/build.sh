#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
root=$PWD
export ROCM_PATH=${ROCM_PATH:-/opt/rocm/core-10.0}
"${PYTHON:-python3}" -m venv venv
venv/bin/pip install -q regex jinja2
if [[ ! -d maya/.git ]]; then
  git clone --depth 1 --branch v1.1.73 https://github.com/mw00/project-maya.git maya
fi
cd maya
[[ $(git describe --tags --exact-match) == v1.1.73 ]] || { echo 'Expected Project Maya v1.1.73' >&2; exit 1; }
git apply --reverse --check "$root/engine.patch" 2>/dev/null || git apply "$root/engine.patch"
cmake -S . -B build-hip -DCMAKE_BUILD_TYPE=Release -DCMAKE_PREFIX_PATH="$ROCM_PATH" \
  -DCMAKE_HIP_COMPILER="$ROCM_PATH/lib/llvm/bin/clang++" -DCMAKE_HIP_ARCHITECTURES=gfx1100 -DGPU_TARGETS=gfx1100 \
  -DSTRATA_ENABLE_HIP=ON -DSTRATA_ENABLE_CUDA=OFF -DSTRATA_PREFILL_MMQ=ON -DSTRATA_NATIVE_EXPERTS=ON -DSTRATA_PORTABLE=OFF
cmake --build build-hip --target maya-ik2 -j "${JOBS:-2}"
