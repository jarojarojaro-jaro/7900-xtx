# Muse Glimmer 1.5 30B on a single Radeon RX 7900 XTX

Text only, one user. [Unsloth GGUF](https://huggingface.co/unsloth/Muse-Glimmer-1.5-30B-GGUF/tree/2f2d818a542e31d00203291df69713c8fbbf11bf) with its matching DFlash2 drafter. No second GPU or cloud API. We ran Ubuntu 24.04.5, ROCm core 10.0, gfx1100 at stock settings. This is a source recipe, not a prebuilt binary.

## Build and launch

Start from a Linux host with working AMDGPU and ROCm HIP development tools. `rocminfo` must show `gfx1100`; check access to `/dev/kfd` and `/dev/dri/render*` before building. Keep the GPU free. The two downloads total 17.57 GB; allow additional space for sources and build files.

```bash
sudo apt install git cmake build-essential curl libcurl4-openssl-dev python3 util-linux
git clone https://github.com/jarojarojaro-jaro/7900-xtx.git
cd 7900-xtx/muse-glimmer-1.5-30b
export ROCM_PATH=/opt/rocm/core-10.0  # change to /opt/rocm on a standard installation
"$ROCM_PATH/bin/rocminfo" | grep gfx1100
bash build.sh
bash download.sh
bash run.sh
```

`build.sh` pins [llama.cpp 075e6c75](https://github.com/ggml-org/llama.cpp/commit/075e6c75d97b12089026c8cfa78256ae3ba183da) and applies two patches. Use a fresh checkout. `download.sh` resumes interrupted transfers and checks both SHA-256 digests. If a partial file fails verification, move it aside before retrying. `CPUS=0-3 PORT=8081 bash run.sh` overrides CPU affinity and port. Set the same `PORT` for the benchmark. The server binds to loopback only.

## Check the client, not just the allocation

In another shell in this folder:

```bash
curl -fsS http://127.0.0.1:8080/health
curl -fsS http://127.0.0.1:8080/v1/models
curl -fsS http://127.0.0.1:8080/v1/chat/completions -H 'Content-Type: application/json' \
  -d '{"model":"muse-glimmer-1.5-30b","messages":[{"role":"user","content":"Reply only OK"}],"temperature":0,"max_tokens":512}'
python3 bench.py
```

OpenAI-compatible base URL `http://127.0.0.1:8080/v1`, model `muse-glimmer-1.5-30b`. Set **500000** in the client too. Reserve output space inside that budget. `bench.py` checks `/props` before timing. If a client shows an empty reply, inspect the finish reason: reasoning can consume the whole output budget. Use `chat_template_kwargs.reasoning_effort=low`, not just `enable_thinking=false`. Check the startup log for DFlash2 and Q8_0. On OOM, close other GPU users; a reduced window is a different benchmark.

## What the patches do

* `prefix.patch`: draft 15 proposals in parallel, verify at most seven plus the anchor on the greedy path. Sampling can take a different path. Target weights UD-Q4_K_XL, draft Q4_K_M, both K and V Q8_0 for both models.
* `lds.patch`: reduce shared memory for the half-width RDNA3 WMMA reduction. HIP graphs and Flash Attention on, one slot, batch 512, microbatch 256. No experimental tree verification: it changed output hashes.

## Measurements, 19 Dec 2026

### Cold prefill with DFlash2 active

Server prompt tokens/s, no cached tokens. [Raw measurements](prefill.jsonl). Same `../qwen4-35b-a3b-sc117/bench/long128k.txt` input, first 31,000 / 125,000 characters or the entire file. Actual token counts include the chat template. After warmup, greedy, seed 1, 128 generated tokens. These are not decode speeds at 500K depth.

| Batch / microbatch | 8,187 tokens | 34,172 tokens | 118,551 tokens |
|---|---:|---:|---:|
| 512 / 256 (launcher) | 794 | 753 | 629 |
| 4096 / 256 (optional: change `-b 512` to `-b 4096`) | 801 | 761 | 637 |

The optional setting matched output hashes at all three lengths. Peak 20.81 GiB on the longest optional run. Only one long run per setting; the ~1% difference may be noise. The 1024 / 1024 experiment reached 908 / 864 / 725 but changed output hashes, so it is not the recommended configuration.

### Visible decode

[Two linear controls](results.jsonl), short prompts, warm server, T=0, seed 1, low reasoning, 4096 output budget, no prompt reuse requested. All six ended naturally. Observed peak **20.38 GiB** with a 500,000-token allocation, **not** 500K of input. The public build isolates the two active patches from the development checkout; it has not been independently benchmarked from a clean build.

| English task | Visible decode, tok/s A / B | First visible text, s A / B | Visible tokens |
|---|---:|---:|---:|
| Python LRU cache + tests | 134.80 / 134.98 | 1.589 / 1.589 | 3562 |
| Lighthouse story | 47.21 / 47.17 | 1.551 / 1.549 | 834 |
| B-tree explanation | 77.57 / 77.64 | 1.991 / 1.993 | 1356 |

Visible decode retokenizes `content` without special tokens and excludes the first chunk from the timed interval. Across the three tasks, visible tokens divided by total wall time including reasoning: **86.23 / 86.28 tok/s**. This aggregate is weighted toward code. Hashes check repeatability, not correctness of generated code. No claim of full-window retrieval, tool-use quality or identical text across different speculative settings.
