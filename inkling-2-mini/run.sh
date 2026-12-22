#!/usr/bin/env bash
# Overrides: PORT, CTX, CPUS.
set -euo pipefail
cd "$(dirname "$0")"
root=$PWD
CTX=${CTX:-696969} python3 - "$root" <<'PY'
import json, os, sys
root = sys.argv[1]
w = root + "/weights/"
on = lambda prefix, names: {prefix + n: "1" for n in names.split()}
env = {
    "LD_LIBRARY_PATH": os.environ.get("ROCM_PATH", "/opt/rocm/core-10.0") + "/lib",
    "IK2_KV": "q4",
    # one-token kernels
    **on("IK2_HIP_", "COMB EXPV FUSE MVF16 PCONV LGR"), "IK2_HIP_LGD": "2", "IK2_HIP_NT": "15",
    # drafter, draft shortlist and verify windows
    **on("IK2_K158_", "DGRAPH CONF GSORT SFXDS VATT VEXP VMVF16 VROUTE VQKV VCOMB EARLY DQ8 HSL GATE GATE_DEFER"),
    "IK2_K158_HSL_FILE": w + "draft_shortlist.bin", "IK2_K158_POLICY": "0", "IK2_K158_CMIN": "0", "IK2_K_CONF": "0.75",
    **on("IK2_K185_", "GEXP LGB DONLINE EMAG"),
    "IK2_K158R_QS": "0.7", "IK2_K158S": "1", "IK2_K158S_TLOOK": "0.8", "IK2_DRAFT_CTX": "65536",
    # copies from the context, up to 128 tokens at once
    "IK2_SUFFIX": "128",
    # attention on 4-bit KV, wider expert reads, prompt kernels and VRAM savings
    "IK2_K200": "1", "IK2_GEM_EXP_LDS": "2", **on("IK2_", "GEM_VOPT GEM_RMOE64 GEM_VRAM GEM2_LG_FUSE GEM2_DET_SAMPLE GEM4_VATT8"),
    # snapshots inside long prompts, for a second question about the same document
    "IK2_SNAP_EVERY": "4096",
}
json.dump({
    "exe": root + "/maya/build-hip/maya-ik2",
    "args": ["--model", w + "Inkling-2-Mini-Uncensored-AD-Q4_K.gguf", "--max-context", os.environ["CTX"],
             "--drafting", "on", "--draft", w + "mtp.safetensors"],
    "tokenizer": w + "tokenizer", "model_name": "inkling-2-mini", "log": root + "/maya-engine.log", "env": env,
}, open(root + "/maya.json", "w"), indent=1)
PY
cd maya
exec taskset -c "${CPUS:-2-5}" "$root/venv/bin/python" serve/server.py --engine maya --config "$root/maya.json" \
  --host 127.0.0.1 --port "${PORT:-8080}"
