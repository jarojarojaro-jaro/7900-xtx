#!/usr/bin/env bash
# Overrides: PORT, CTX, CPUS, MODELS, CACHE_MIB.
set -euo pipefail
cd "$(dirname "$0")"
MESA_ENV="${MESA_ENV:-$HOME/.local/vk26/env26.sh}"
# shellcheck disable=SC1090
if [ -f "$MESA_ENV" ]; then set +u; source "$MESA_ENV"; set -u; fi
q=${MODELS:-$HOME/models/qwen4}
name=Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-abliterated
# The engine looks for the n-gram table next to the model, under the second shard's name.
mkdir -p build/weights
ln -sfn "$(realpath "$q/$name-00001-of-00002.gguf")" "build/weights/$name-00001-of-00002.gguf"
ln -sfn "$(realpath "$q/Qwen4-35B-A3B-engram-Q8_0.gguf_file")" "build/weights/$name-00002-of-00002.gguf"
export PORT=${PORT:-18796} CTX=${CTX:-450560} CACHE_MIB=${CACHE_MIB:-8192} OMP_THREAD_LIMIT=4 OMP_NUM_THREADS=4
exec taskset -c "${CPUS:-2-5}" ruby --disable-gems -Ibuild/engine/lib -Ibuild/core -Ibuild/deps/lib server.rb \
  "$PWD/build/weights/$name-00001-of-00002.gguf" "$q/Qwen4-35B-A3B-DFlash2-BF16.gguf"
