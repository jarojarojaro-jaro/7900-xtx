#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
weights=$PWD/weights
case ${ENGINE:-citri} in
  citri)
    export PORT=${PORT:-8080} CITRI_FUSED_ONLY=1 OMP_THREAD_LIMIT=2 OMP_NUM_THREADS=2
    cd citri
    exec taskset -c "${CPUS:-2-5}" ruby --disable-gems -Ibuild/engine/lib -Ibuild/core -Ibuild/deps/lib server.rb \
      "$weights/Muse-Glimmer-1.5-30B-UD-Q4_K_XL.gguf" "$weights/dflash-Muse-Glimmer-1.5-30B-Q4_K_M.gguf" ;;
  hip) ;;
  *) echo 'Expected ENGINE=citri or ENGINE=hip' >&2; exit 2 ;;
esac
unset GLIMMER_TREE GLIMMER_COOL GLIMMER_PATH GLIMMER_TRACE GLIMMER_MMVQ
export GGML_HIP_PM4=0 GLIMMER_VERIFY_CAP=7 K358_DIRECT=1 K358_MASK=fast
export LD_LIBRARY_PATH=$PWD/llama.cpp/build-hip/bin:${ROCM_PATH:-/opt/rocm}/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
exec taskset -c "${CPUS:-2-5}" llama.cpp/build-hip/bin/llama-server --host 127.0.0.1 --port "${PORT:-8080}" --alias muse-glimmer-1.5-30b \
  -m "$weights/Muse-Glimmer-1.5-30B-UD-Q4_K_XL.gguf" -md "$weights/dflash-Muse-Glimmer-1.5-30B-Q4_K_M.gguf" \
  --spec-type draft-dflash2 --spec-draft-n-max 15 --spec-draft-sampling greedy -ngl 999 -fa on --jinja --fit off -np 1 -c 500000 \
  --kv-unified --kv-unified-per-slot 500000 -b 512 -ub 256 -ctk q8_0 -ctv q8_0 -ctkd q8_0 -ctvd q8_0 \
  --chat-template-kwargs '{"reasoning_effort":"low"}'
