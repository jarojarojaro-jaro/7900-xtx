#!/usr/bin/env bash
# qbench.sh: unified benchmark harness for Qwen4-35B-A3B SC117 @450560 on RX 7900 XTX.
# Measures all JARO 13:45 axes: TTFT (short/8K/32K/128K), prefill (8K/32K/128K),
# decode (T=0, T=0.7, 128K), decode power/energy (W, J/tok, t/s/W), VRAM, MD5,
# plus optional --fill-only mode (~440K depth).
#
# Usage:
#   qbench.sh [options] ARM -- <server command...>
# Options:
#   --engine NAME         Engine label (auto-detected if omitted)
#   --ctx N               Expected context size (default: 450560)
#   --port PORT           Test port (default: 18796; 8080 and 18797 forbidden)
#   --ref PATH            Reference JSON path (default: $DIR/ref.json)
#   --save-ref            Save this arm's T=0 outputs as ref.json
#   --prompt-8k PATH      8K prompt file (default: $DIR/long8k.txt)
#   --prompt-32k PATH     32K prompt file (default: $DIR/long32k.txt)
#   --long-prompt PATH    128K prompt file (default: $DIR/long128k.txt)
#   --skip-mid            Skip 8K and 32K prompts
#   --skip-long           Skip 128K long prompt test
#   --fill-only [PATH]    Run only ~440K fill test (default: $DIR/long440k.txt)
#   --out-dir PATH        Results dir (default: $DIR/results)
#   --timeout-s N         Max client run timeout in seconds (default: 820, <= 860)
#   --load-timeout N      Max server load timeout in seconds (default: 240)
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENGINE=""
CTX=450560
PORT=18796
REF="$DIR/ref.json"
SAVE_REF=0
PROMPT_8K="$DIR/long8k.txt"
PROMPT_32K="$DIR/long32k.txt"
LONG_PROMPT="$DIR/long128k.txt"
SKIP_MID=0
SKIP_LONG=0
FILL_ONLY=""
OUT_DIR="$DIR/results"
TIMEOUT_S=820
LOAD_TIMEOUT=240

while [[ $# -gt 0 ]]; do
  case "$1" in
    --engine) ENGINE="$2"; shift 2 ;;
    --ctx) CTX="$2"; shift 2 ;;
    --port) PORT="$2"; shift 2 ;;
    --ref) REF="$2"; shift 2 ;;
    --save-ref) SAVE_REF=1; shift ;;
    --prompt-8k) PROMPT_8K="$2"; shift 2 ;;
    --prompt-32k) PROMPT_32K="$2"; shift 2 ;;
    --long-prompt) LONG_PROMPT="$2"; shift 2 ;;
    --skip-mid) SKIP_MID=1; shift ;;
    --skip-long) SKIP_LONG=1; shift ;;
    --fill-only)
      if [[ $# -ge 2 && "$2" != "--" && "$2" != -* && -f "$2" ]]; then
        FILL_ONLY="$2"; shift 2
      else
        FILL_ONLY="$DIR/long440k.txt"; shift
      fi
      ;;
    --out-dir) OUT_DIR="$2"; shift 2 ;;
    --timeout-s) TIMEOUT_S="$2"; shift 2 ;;
    --load-timeout) LOAD_TIMEOUT="$2"; shift 2 ;;
    --) shift; break ;;
    -*) echo "Unknown option: $1" >&2; exit 2 ;;
    *) break ;;
  esac
done

ARM="${1:?Usage: qbench.sh [options] ARM -- <server command...>}"
shift
if [[ "${1:-}" == "--" ]]; then
  shift
fi
if [[ $# -eq 0 ]]; then
  echo "Missing server command after --" >&2
  exit 2
fi

if [[ "$PORT" == "8080" || "$PORT" == "18797" ]]; then
  echo "ERROR: port $PORT is forbidden by GPU rules (use 18796)" >&2
  exit 2
fi

mkdir -p "$OUT_DIR"
STAMP="$(date +%Y%m%d-%H%M%S)"
OUT_JSON="$OUT_DIR/${STAMP}-${ARM}.json"
SRV_LOG="$OUT_DIR/${STAMP}-${ARM}.server.log"
VRAM_LOG="$OUT_DIR/${STAMP}-${ARM}.vram.log"
TELEM_LOG="$OUT_DIR/${STAMP}-${ARM}.telemetry.log"

if ss -tln 2>/dev/null | grep -qE ":${PORT}\b"; then
  echo "ERROR: port $PORT already in use before qbench start" >&2
  exit 1
fi

BASE_VRAM="$(cat /sys/class/drm/card0/device/mem_info_vram_used 2>/dev/null || echo 0)"
START_TS="$(python3 -c 'import time; print(f"{time.time():.6f}")')"

# 0.2s VRAM backup sampler (captures startup before Python sampler begins)
(
  while :; do
    echo "$(date +%s.%N) $(cat /sys/class/drm/card0/device/mem_info_vram_used 2>/dev/null || echo 0)"
    sleep 0.2
  done
) > "$VRAM_LOG" &
VM_PID=$!

# Pin server to cores 2-5 unless caller already wrapped in taskset
CMD=("$@")
if [[ "${CMD[0]}" != "taskset" ]]; then
  CMD=(taskset -c 2-5 "${CMD[@]}")
fi
CMD_STR="$(printf '%q ' "${CMD[@]}")"

"${CMD[@]}" > "$SRV_LOG" 2>&1 9>&- &
SRV_PID=$!

stop() {
  kill -TERM "$SRV_PID" 2>/dev/null || true
  pkill -TERM -P "$SRV_PID" 2>/dev/null || true
  for _ in $(seq 25); do
    kill -0 "$SRV_PID" 2>/dev/null || break
    sleep 1
  done
  kill -9 "$SRV_PID" 2>/dev/null || true
  pkill -9 -P "$SRV_PID" 2>/dev/null || true
  kill "$VM_PID" 2>/dev/null || true
  wait "$SRV_PID" "$VM_PID" 2>/dev/null || true
}
trap stop EXIT
trap 'exit 1' TERM INT

PY_ARGS=(
  --arm "$ARM"
  --port "$PORT"
  --ctx "$CTX"
  --server-pid "$SRV_PID"
  --start-ts "$START_TS"
  --base-vram-bytes "$BASE_VRAM"
  --load-timeout "$LOAD_TIMEOUT"
  --ref "$REF"
  --vram-log "$VRAM_LOG"
  --telemetry-log "$TELEM_LOG"
  --server-log "$SRV_LOG"
  --out-json "$OUT_JSON"
  --cmd-str "$CMD_STR"
)
[[ -n "$ENGINE" ]] && PY_ARGS+=(--engine "$ENGINE")
[[ "$SAVE_REF" -eq 1 ]] && PY_ARGS+=(--save-ref)

if [[ -n "$FILL_ONLY" ]]; then
  PY_ARGS+=(--fill-only "$FILL_ONLY" --fill-timeout "$((TIMEOUT_S - 20))")
else
  if [[ "$SKIP_MID" -eq 1 ]]; then
    PY_ARGS+=(--skip-mid)
  else
    PY_ARGS+=(--prompt-8k "$PROMPT_8K" --prompt-32k "$PROMPT_32K")
  fi
  if [[ "$SKIP_LONG" -eq 1 ]]; then
    PY_ARGS+=(--skip-long)
  else
    PY_ARGS+=(--long-prompt "$LONG_PROMPT")
  fi
fi

timeout "$TIMEOUT_S" python3 "$DIR/qbench.py" "${PY_ARGS[@]}"
RC=$?
if [[ $RC -ne 0 ]]; then
  echo "QBENCH_ERROR arm=$ARM rc=$RC (tail of $SRV_LOG):" >&2
  tail -n 30 "$SRV_LOG" >&2
fi
exit $RC
