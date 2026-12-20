# Muse Glimmer 1.5 30B on a single Radeon RX 7900 XTX

Text only, one user. [Unsloth GGUF](https://huggingface.co/unsloth/Muse-Glimmer-1.5-30B-GGUF/tree/2f2d818a542e31d00203291df69713c8fbbf11bf) with its matching DFlash2 drafter. No second GPU or cloud API. We ran Ubuntu 24.04.5, ROCm core 10.0, gfx1100 at stock settings. This is a source recipe, not a prebuilt binary.

**20 Dec 2026: 41.09 → 48.86 visible tok/s (+18.9%) at 499,712 input tokens.** Same weights, drafter and Q8_0 KV. [Results and conditions](#long-context-results).

Already running the 19 Dec setup? Stop your server, run `git pull --ff-only` in this folder, then `bash build.sh` and `bash run.sh`. Keep the existing weights. Restarting the old binary alone will not enable the new kernels.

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

`build.sh` pins [llama.cpp 075e6c75](https://github.com/ggml-org/llama.cpp/commit/075e6c75d97b12089026c8cfa78256ae3ba183da) and applies three patches. `download.sh` resumes interrupted transfers and checks both SHA-256 digests. If a partial file fails verification, move it aside before retrying. `CPUS=0-3 PORT=8081 bash run.sh` overrides CPU affinity and port. Set the same `PORT` for the benchmark. The server binds to loopback only.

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

* `long-context.patch`: use a 24-bit integer multiply for bounded Q4_K scale products on gfx1100. For eligible small attention batches (up to 16 queries), unpack Q8_0 inside the WMMA tile instead of converting the whole history to FP16 first. Build the dense single-sequence mask from occupied cells and future positions. `run.sh` sets `K358_DIRECT=1 K358_MASK=fast`. Larger prefill batches keep the existing conversion path.

## Long-context results

20 Dec 2026, [raw A/B](long-context.jsonl). One warmed run per configuration, stock RX 7900 XTX, T=0, seed 1, low reasoning, standard target sampler. Baseline: the previous two patches. Updated: all three. No experimental GPU sampler or tree. The measurements used our development builds. The public patch extracts the active paths; we have not independently timed a clean build of this package.

| Cached + new input | Visible decode, tok/s before → after | Change | New input, tok/s before → after | First token, ms before → after |
|---|---:|---:|---:|---:|
| 0 + 320 | 82.62 → 85.04 | +2.9% | 726.19 → 727.30 | 441 → 440 |
| 131,072 + 320 | 53.76 → 57.46 | +6.9% | 397.69 → 400.28 | 840 → 850 |
| 495,616 + 320 | 40.52 → 48.15 | +18.8% | 193.78 → 194.45 | 1,768 → 1,778 |
| 495,616 + 4,096 | **41.09 → 48.86** | **+18.9%** | 224.11 → 224.17 | 18,404 → 18,405 |

The gain is in **decode**, not prompt processing. We filled the cache with token IDs from the [repeated source excerpt](../qwen4-35b-a3b-sc117/bench/long128k.txt), not zeros. Each warm test restored the same prefix before timing, then appended new input ending with a Python LRU task. Only fresh tokens count toward prefill. TTFT starts at the request and includes sending all prompt IDs, but not restoring the prefix.

All four 256-ID output hashes matched. The deepest run used **499,712 input + 256 output = 499,968 tokens** and peaked at **20,896 MiB** in both builds. `visible_tps` times the 164 visible IDs after the final answer header in that run; `decode` includes reasoning (40.18 → 47.85 tok/s). This tests speed and capacity, not recall across 500K.

On a separate Python task (merge two sorted lists) at 495,616 + 320, the complete answer reached **72.64 → 86.53 visible tok/s** with matching output through EOS. The first visible text arrived after 2.71 → 2.56 s.

`python3 bench.py` runs the **short** English suite, not the long-context test. Across three complete answers, visible tokens divided by total wall time including reasoning went from **86.18 to 88.77 tok/s** (5,849 tokens, 67.871 → 65.891 s). Visible decode alone reached 134.94 tok/s for Python, 50.93 for the story and 78.10 for the B-tree explanation. All three text hashes matched.

## Previous setup, 19 Dec 2026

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
