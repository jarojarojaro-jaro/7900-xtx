#!/usr/bin/env bash
# Start the OpenAI-compatible server: Qwen4-35B-A3B SC117 (GSQ-RCO IQ3_XXS, abliterated)
# on one Radeon RX 7900 XTX, 450 560-token context, KV Q8_0 fully in VRAM, adaptive MTP3.
# This is the exact configuration we benchmark (setup "S6", 2026-12-12, embeddings in RAM since 2026-12-22).
#
# Every setting can be overridden from the environment, e.g. PORT=8081 CTX=262144 ./run.sh
set -euo pipefail

# Optional: Mesa userspace driver without sudo (see scripts/mesa-userspace.sh).
MESA_ENV="${MESA_ENV:-$HOME/.local/vk26/env26.sh}"
if [ -f "$MESA_ENV" ]; then
  # shellcheck disable=SC1090
  source "$MESA_ENV"
fi

MODELS="${MODELS:-$HOME/models/qwen4}"
ENGINE_DIR="${ENGINE_DIR:-$HOME/src/amd-xtx-qwen4}"
ENGINE_BIN="${ENGINE_BIN:-$ENGINE_DIR/target/release/amd-engine-server}"

# Model and the 21.8 GB n-gram (engram / per-layer embedding) table, which stays in system RAM.
export AMD_ENGINE_MODEL="${AMD_ENGINE_MODEL:-$MODELS/Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-abliterated-00001-of-00002.gguf}"
export AMD_ENGINE_PLE="${AMD_ENGINE_PLE:-$MODELS/Qwen4-35B-A3B-engram-Q8_0.gguf_file}"

# Prefill chunk size (tokens per prefill step).
export PF_MAX_TOK="${PF_MAX_TOK:-2048}"
# Send the first SSE chunk immediately (short-prompt TTFT 207 -> 118 ms).
export AMD_ENGINE_SSE_FIRST_FLUSH="${AMD_ENGINE_SSE_FIRST_FLUSH:-1}"
# Calibrated 40 960-token draft vocabulary for the MTP head (English, code and Polish).
export AMD_ENGINE_DRAFT_VOCAB="${AMD_ENGINE_DRAFT_VOCAB:-q4x-pl}"
# Prefix cache in VRAM + host RAM (MB). A second turn on a 128K chat starts in 0.11-0.19 s instead of 30 s.
export AMD_ENGINE_PREFIX_CACHE_MB="${AMD_ENGINE_PREFIX_CACHE_MB:-8192}"
# Adaptive MTP depth: drafts fewer tokens while the draft keeps missing (+6% on Polish text).
export AMD_ENGINE_ADAPT_MTP="${AMD_ENGINE_ADAPT_MTP:-1}"
# If mlock of the n-gram table is refused (memlock limit), pre-fault it with MADV_POPULATE_READ instead.
export AMD_ENGINE_PLE_POPULATE="${AMD_ENGINE_PLE_POPULATE:-1}"
# Bandwidth kernels: wide IQ loads, fused MoE gate+up, narrow Q4_K rows for dense layers (+3.8%).
export AMD_ENGINE_MVR_IQ_FAST="${AMD_ENGINE_MVR_IQ_FAST:-1}"
export AMD_ENGINE_MVR_IQ_FUSED_GU="${AMD_ENGINE_MVR_IQ_FUSED_GU:-1}"
export AMD_ENGINE_DENSE_VLPR="${AMD_ENGINE_DENSE_VLPR:-1}"
# Kernel shapes tuned for the 4-column verify window (+2.3...+4.7% on every axis).
export AMD_ENGINE_MV_DECODE_ONCE="${AMD_ENGINE_MV_DECODE_ONCE:-1}"
export MVR_IQ_RPG_2048="${MVR_IQ_RPG_2048:-16}"
export MVR_IQ_RPG_512="${MVR_IQ_RPG_512:-64}"
export ATTN_SPARSE_AHEAD="${ATTN_SPARSE_AHEAD:-2}"

# S6: share neighbouring expert reads, mix 8 positions per workgroup (+2.1%).
export AMD_ENGINE_IQ3_WINDOW="${AMD_ENGINE_IQ3_WINDOW:-adaptive}" AMD_ENGINE_HC_QUAD="${AMD_ENGINE_HC_QUAD:-8}"
# Token embeddings in system RAM: 970 MiB less VRAM, same answers and speed.
export AMD_ENGINE_EMBED_HOST="${AMD_ENGINE_EMBED_HOST:-1}"

SPEC="${SPEC:-3}"
if [ -z "${MARGINS+x}" ]; then
  case "$SPEC" in
    3) MARGINS="0.5,1,2" ;;
    2) MARGINS="0.5,1" ;;
    *) MARGINS="" ;;
  esac
fi

EXTRA=()
if [ -n "$MARGINS" ]; then
  EXTRA+=(--margins "$MARGINS")
fi
# Copy speculation from the prompt/history (edits, code rewrites), bounded lookback.
SUFFIX="${SUFFIX:-hybrid:12}"
if [ "$SUFFIX" = "none" ] || [ "$SUFFIX" = "off" ]; then
  EXTRA+=(--no-suffix)
else
  EXTRA+=(--suffix "$SUFFIX")
fi

exec "$ENGINE_BIN" \
  --host "${HOST:-127.0.0.1}" \
  --port "${PORT:-18796}" \
  --ctx "${CTX:-450560}" \
  --kv "${KV:-q8}" \
  --spec "$SPEC" \
  --prefill "${PREFILL:-f16}" \
  "${EXTRA[@]}" \
  "$@"
