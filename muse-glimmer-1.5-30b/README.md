# Muse Glimmer 1.5 30B on a single Radeon RX 7900 XTX

**Custom inference infrastructure by enigmalabz, built on Citri / Vulkan.** Three complete English answers took 65.93 s on our previous HIP setup and **49.95 s** on our Citri setup, including prefill and reasoning. That's **88.71 → 118.50 visible tok/s (+33.6%)**. This compares two complete stacks on short prompts, not our patches against stock Citri.

One user, text only, stock gfx1100, Ubuntu 24.04.5. Both engines use the same [Unsloth UD-Q4_K_XL and DFlash2 Q4_K_M files](https://huggingface.co/unsloth/Muse-Glimmer-1.5-30B-GGUF/tree/2f2d818a542e31d00203291df69713c8fbbf11bf) and a 500,000-token window. **The KV formats and answers differ.** If you require Q8_0 KV, keep [HIP](#hip-with-q8_0-kv).

## Our custom inference infrastructure

Kazuho Oku wrote the [Citri Vulkan engine](https://github.com/kazuho/citri-museglimmer15-rx7900xtx/tree/f7a581b753d9cb679cadb94314a5ae425e43608d) and [API core](https://github.com/kazuho/citri/tree/5169e4b08) (MIT). We use Citri's DFlash2 implementation and mixed KV layout: 16-bit KV in 39 sliding layers and asymmetric 4-bit KV in 13 full-attention layers.

Here is what we changed for the RX 7900 XTX:

* **Memory and prefill.** [Our allocation patch](citri/lean.patch) skips unused gate/up buffers and statistics on fused SwiGLU paths. At batch 256, peak VRAM fell from **23,116 to 22,462 MiB**. That freed enough space for batch 512 with the 500K window. On [RFC 9002](https://www.rfc-editor.org/rfc/rfc9002.txt) plus a summary request (21,097 input tokens), prefill rose from **808.15 to 931.43 tok/s (+15.3%)**. We ran 256 → 512 → 256 with the patch, averaging the two controls. All three output hashes matched. [Measurements](citri/prefill.jsonl)
* **Weight compatibility.** [Our GGUF patch](citri/unsloth.patch) supplies missing RoPE defaults and checks that every Q4_K block has uniform scale and minimum factors before packing. It does not rewrite the downloads. Arbitrary Q4_K files may not work.
* **Conversation reuse.** We raised Citri's checkpoint budget from 1 to 4 GiB of **system RAM**. After editing a 96,367-token prompt, the server reused **57,344 tokens instead of zero**. The follow-up took **117.02 → 53.07 s**. This saves repeated work rather than making the GPU read faster. [Measurements](citri/edit.jsonl)
* **Going back to a long chat.** Editing an earlier message or asking a side question used to throw away the tail of the original conversation. [Our patch](citri/live-fork.patch) keeps it in system RAM. On a 97K-token chat, first text after returning came in **54.3 → 1.9 s** after an edit and **102.3 → 2.6 s** after a side question. All six answers matched. The edit itself took 0.7 s longer, and the server used about 1.2 GB more RAM. One run per version, 22 Dec 2026. [Measurements](citri/branch.jsonl)
* **Serving and measurement.** [Our API adapter](citri/server.rb) adds `/tokenize`, `/apply-template`, engine details in `/props` and handling for required and named tool calls. The [build](citri/build.sh) pins source archives and checksums. The [benchmark](bench.py) separates visible decode from time spent on the full request.

## Build and launch

Tested with Mesa RADV 26.2.8 and Ruby 3.2. Use a recent RADV driver, Vulkan 1.3, Ruby 3.2+ and access to `/dev/dri/render*`. Allow 17.57 GB for the two weights plus sources and build files. Keep the GPU free. No system gem installation, second GPU or cloud API.

```bash
sudo apt install git cmake build-essential curl python3 util-linux patch ruby ruby-dev rake libvulkan-dev mesa-vulkan-drivers vulkan-tools glslc spirv-tools
vulkaninfo --summary
git clone https://github.com/jarojarojaro-jaro/7900-xtx.git
cd 7900-xtx/muse-glimmer-1.5-30b
bash build.sh
bash download.sh
bash run.sh
```

Upgrading? Stop the server, `git pull --ff-only`, `bash build.sh`, then `bash run.sh`. Reuse `weights/`. `bash download.sh` verifies existing files and resumes partial transfers. Set `JOBS` to change build parallelism (default 2). `CPUS=0-3 PORT=8081 bash run.sh` overrides CPU affinity and port. Use the same `PORT` for `bench.py`. Both servers listen on loopback only.

## HIP with Q8_0 KV

For the previous engine only, use AMDGPU and ROCm HIP development tools (we used ROCm core 10.0). `rocminfo` must show `gfx1100`; check access to `/dev/kfd` and `/dev/dri/render*`. In the same model folder:

```bash
sudo apt install libcurl4-openssl-dev
export ROCM_PATH=/opt/rocm/core-10.0  # change to /opt/rocm on a standard installation
"$ROCM_PATH/bin/rocminfo" | grep gfx1100
ENGINE=hip bash build.sh
bash download.sh
ENGINE=hip bash run.sh
```

With `ENGINE=hip`, `build.sh` pins [llama.cpp 075e6c75](https://github.com/ggml-org/llama.cpp/commit/075e6c75d97b12089026c8cfa78256ae3ba183da) and applies three patches. [HIP long-context results](#long-context-results).

## Check the client, not just the allocation

In another shell in this folder:

```bash
curl -fsS http://127.0.0.1:8080/health
curl -fsS http://127.0.0.1:8080/v1/models
curl -fsS http://127.0.0.1:8080/v1/chat/completions -H 'Content-Type: application/json' \
  -d '{"model":"muse-glimmer-1.5-30b","messages":[{"role":"user","content":"Reply only OK"}],"temperature":0,"max_tokens":512}'
python3 bench.py
```

OpenAI-compatible base URL `http://127.0.0.1:8080/v1`, model `muse-glimmer-1.5-30b`. Set **500000** in the client too. Reserve output space inside that budget. `bench.py` checks `/props` before timing. On Citri, check `engine`, `draft`, `kv` and `prefill_batch` there. The first generation loads the GPU graph. Changing between greedy and sampling can rebuild it, costing about 10 s here. If a reply is empty, check the finish reason: reasoning can consume the output budget. Use `chat_template_kwargs.reasoning_effort=low`, not just `enable_thinking=false`.

## English chat results

20 Dec 2026. [Launcher comparison](citri/launchers.jsonl) with the same `bench.py`, warmed servers, one run per setup, seed 1, greedy, low reasoning, DFlash2. All six responses stopped naturally before the 8,192-token cap. The rate below times visible text **after** the first visible chunk. Wall time starts at the request. The headline divides total visible tokens (5,849 vs 5,919) by total time, so Python contributes most of the result. A separate [HIP `updated/english`](long-context.jsonl) vs [Citri](citri/results.jsonl) run gave 88.77 → 118.35 tok/s.

| Task | Visible tok/s, HIP → Citri | First visible text, s | Wall time, s |
|---|---:|---:|---:|
| Python LRU + tests | 134.92 → 196.46 | 2.25 → 2.43 | 29.29 → 20.86 |
| Lighthouse story | 50.84 → 68.11 | 2.01 → 2.31 | 14.65 → 13.58 |
| B-tree explanation | 77.99 → 111.11 | 2.06 → 1.74 | 21.99 → 15.51 |

Citri finished sooner on all three, but first visible text was later on two. The outputs are not bit-identical. This is not a quality comparison or a minimum speed guarantee. Development builds used the same Vulkan shaders as this recipe but a native extension linked to our existing llama.cpp libraries for vocabulary and GGUF handling. The public build uses Citri's pinned static dependency instead.

## Citri at 499,712 input tokens

[Eight consecutive prefill segments](citri/window.jsonl), one continuous token history with state handed off in RAM, not eight independent prompts. We inserted three unique audit references at offsets 12,453, 241,007 and 482,133 among repeated source excerpts. **3/3 returned in order** in one greedy response. Peak VRAM **23,336 MiB**. The final 4,096 tokens after 495,616 cached took 14.22 s (**288.03 fresh tok/s**). This is in-engine timing excluding restoration, not HTTP time to first visible text. The question differs from the HIP test below. A single retrieval test is not a general quality guarantee.

## What the HIP patches do

* `prefix.patch`: draft 15 proposals in parallel, verify at most seven plus the anchor on the greedy path. Sampling can take a different path. Target weights UD-Q4_K_XL, draft Q4_K_M, both K and V Q8_0 for both models.
* `lds.patch`: reduce shared memory for the half-width RDNA3 WMMA reduction. HIP graphs and Flash Attention on, one slot, batch 512, microbatch 256. No experimental tree verification: it changed output hashes.

* `long-context.patch`: use a 24-bit integer multiply for bounded Q4_K scale products on gfx1100. For eligible small attention batches (up to 16 queries), unpack Q8_0 inside the WMMA tile instead of converting the whole history to FP16 first. Build the dense single-sequence mask from occupied cells and future positions. `run.sh` sets `K358_DIRECT=1 K358_MASK=fast`. Larger prefill batches keep the existing conversion path.

## Long-context results

**HIP only.** 20 Dec 2026, [raw A/B](long-context.jsonl). One warmed run per configuration, stock RX 7900 XTX, T=0, seed 1, low reasoning, standard target sampler. Baseline: the previous two patches. Updated: all three. No experimental GPU sampler or tree. The measurements used our development builds. The public patch extracts the active paths; we have not independently timed a clean build of this package.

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
