# Muse Glimmer 1.5 30B on a single Radeon RX 7900 XTX

| Average tok/s | Our HIP setup | Now |
|---|---:|---:|
| **Code** | 114 | **287** |
| **English prose** | 63 | **140** |
| **Reading a 30K-token prompt** | 758 | **1,226** |
| Reading a 119K-token prompt | 631 | **1,029** |

500,000-token window, one stock 24 GB card, DFlash2 drafting. 26 December 2026, T=0, low reasoning, one user. Code is seven tasks (Python, Rust, Java, JSON and a file edit), prose is three. Up to 800 tokens per answer, reasoning included, server-side rates weighted by tokens. Two runs now, one for HIP. Raw results: [now](citri/common-test.jsonl), [HIP](citri/speed.jsonl), [our 24 December build on the same day](citri/common-test-24-dec-build.jsonl)

**Custom inference setup by Enigma LABZ, built on [Citri](https://github.com/kazuho/citri-museglimmer15-rx7900xtx) by Kazuho Oku**, who wrote the Vulkan engine and its DFlash2 decoding (MIT). Both setups use the same [Unsloth UD-Q4_K_XL and DFlash2 Q4_K_M files](https://huggingface.co/unsloth/Muse-Glimmer-1.5-30B-GGUF/tree/2f2d818a542e31d00203291df69713c8fbbf11bf). **The KV formats differ**: Citri keeps 16-bit KV in 39 sliding layers and 4-bit KV in 13 full-attention layers, so the answers differ too. If you require Q8_0 KV, keep [HIP](#hip-with-q8_0-kv).

| Our first test of 19 December, T=0 | Then, HIP | Now |
|---|---:|---:|
| Python / technical text, visible tok/s | 134.9 / 77.6 | **329.2 / 154.3** |
| Reading 8K / 34K / 118K tokens, tok/s | 801 / 761 / 637 | **1,339 / 1,230 / 1,029** |
| Peak VRAM | 20.8 GiB | **19.9 GiB** |

Same prompts and [`bench.py`](bench.py), 26 December, [raw rows](19-dec-test-now.jsonl).

## What we changed

* **Newest, 26 December: code +27%, prose +26%, 3.4 GiB less VRAM.** We moved to [a newer Citri](https://github.com/kazuho/citri-museglimmer15-rx7900xtx/commit/986a3d5), where Kazuho Oku made the check of 16 drafted tokens much cheaper (about 22 ms in a short chat) and the memory plan smaller. Our tree of drafts and the 1,024-token batches run on top, in one patch: [`draft-tree.patch`](citri/draft-tree.patch). Two alternating runs at T=0: code 226 → 287 tok/s, prose 111 → 140, reading 1,165 → 1,226. Our tree was also 10% faster on code than the one in Citri 0.4.1 (287 against 261). On 60 plain questions about a 100K-token text it got 57 right, the previous build 56. The points below describe how the earlier builds got there, measured on those builds.
* **Reading prompts, +21% at 30K and +16% at 119K** over our Citri build from 20 December. Attention used to be split across the whole 500K window, even the empty part. Now the splits follow the prompt. The prompt batch also grew from 512 to 1,024 tokens.
* **A tree of drafts: prose +19%, code +8%.** The drafter used to propose one continuation. Now the fifteen proposals form a tree: one long chain where it is sure, several alternatives where it hesitates, and one pass of the model checks them all. Two alternating runs at T=0: prose 96.0 → 114.5 tok/s, code 200.8 → 216.9. Every token is still a plain sample of the target model, and the tree only decides which passes can be skipped, so the distribution stays the same at any temperature. [`draft-tree.patch`](citri/draft-tree.patch), [test](citri/draft_tree_test.rb). It replaced the length rule described below.
* **Reading, another +6% at 30K and +8% at 119K.** Attention asks for the next keys and values while it multiplies the current ones, and matrix tiles are 64 rows tall when the driver runs these shaders in CU mode (that part is from Citri 0.1.3). [`prefill.patch`](https://github.com/jarojarojaro-jaro/enigma-labz/blob/78f16405eb61d2fe8284bf642658a51639af95f5/muse-glimmer-1.5-30b/citri/prefill.patch). The top 20 candidates were identical at 96 of 96 places in a long text.
* **Longer drafts.** The drafter forecasts 15 tokens, but the engine used 7. It now verifies up to 15 when the text accepts them, and picks the length from what recent text accepted. Over three seeds at T=0.7: **code 173 → 187 (+8%)**, of which JSON 211 → 253 and file edits 229 → 299. Python, Rust, Java and prose stayed about the same. The rule sees only tokens already drawn, so sampling keeps the target model's distribution.
* **Cheaper long drafts, +10% on code, JSON and edits.** Before every matrix product the shader compiler took packed weights apart byte by byte and rebuilt them: 493 permutes for 32 products. [`whole-words.patch`](https://github.com/jarojarojaro-jaro/enigma-labz/blob/78f16405eb61d2fe8284bf642658a51639af95f5/muse-glimmer-1.5-30b/citri/whole-words.patch) assigns whole words instead. Checking 16 drafted tokens went from 31.7 to 26.8 ms with the same logits. The other points here were measured before it.
* **Faster follow-ups.** A new question about the same 30K-token text starts in **0.6 s instead of 7 s**, and a short chat in 0.37 s instead of 0.55 s. Short remainders no longer run a whole padded batch.
* **Going back to a long chat.** Editing an earlier message or asking a side question used to throw away the end of the conversation. Now it stays in system RAM. On a 96K-token chat, first text after going back came in **1.8 s** after an edit and 2.0 s after a side question, against 100.6 s for reading it again. All answers were right. [Measurements](citri/branch.jsonl)
* **Serving.** [Our API adapter](citri/server.rb) adds `/tokenize`, `/apply-template`, engine details in `/props` and required or named tool calls.

The patches of the earlier builds are in the history of this repository, the cache changes in [`live-fork.patch`](citri/live-fork.patch).

## Near the end of the window

One cold prompt of **407,136 tokens**, C++ sources with a service code hidden in the middle: read in 721 s (**564 tok/s** on average), and the code came back right. Follow-ups on the same text started in 3.1 s and wrote **61 tok/s** in code and English. Peak VRAM **23,888 MiB**. One run on the 24 December build or earlier. A single retrieval test is not a general quality guarantee.

## Build and launch

Tested with Mesa RADV 26.2.8 and Ruby 3.2. Use a recent RADV driver, Vulkan 1.3, Ruby 3.2+ and access to `/dev/dri/render*`. Allow 17.57 GB for the two weights plus sources and build files. Keep the GPU free. No system gem installation, second GPU or cloud API.

```bash
sudo apt install git cmake build-essential curl python3 util-linux patch xz-utils ruby ruby-dev rake libvulkan-dev mesa-vulkan-drivers vulkan-tools glslc spirv-tools
vulkaninfo --summary
git clone https://github.com/jarojarojaro-jaro/enigma-labz.git
cd enigma-labz/muse-glimmer-1.5-30b
bash build.sh
bash download.sh
bash run.sh
```

The shaders need `glslc` from shaderc 2025.2 or later. Ubuntu 24.04 has an older one, so `build.sh` then downloads the Vulkan SDK (367 MB) and takes only the compiler from it. If the card also drives a display and memory runs out, start with `CITRI_PREFILL_BATCH=512 bash run.sh`: it needs about 0.5 GiB less.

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

OpenAI-compatible base URL `http://127.0.0.1:8080/v1`, model `muse-glimmer-1.5-30b`. Set **500000** in the client too. Reserve output space inside that budget. `bench.py` checks `/props` before timing. On Citri, check `engine`, `draft`, `kv` and `prefill_batch` there. The first generation loads the GPU graph. Changing between greedy and sampling can rebuild it, costing about 15 s here. If a reply is empty, check the finish reason: reasoning can consume the output budget. Use `chat_template_kwargs.reasoning_effort=low`, not just `enable_thinking=false`.

## The three-task `bench.py`

It times only visible text and counts reasoning as waiting. Same script and settings on all three setups: T=0, seed 1, low reasoning, answers run to their natural end.

| | HIP | Citri, 20 Dec | Now |
|---|---:|---:|---:|
| Python LRU + tests, visible tok/s | 134.9 | 196.5 | **211.5** |
| Lighthouse story | 50.8 | **68.1** | 65.3 |
| B-tree explanation | 78.0 | **111.1** | 107.6 |
| First visible text, s | 2.3 / 2.0 / 2.1 | 2.4 / 2.3 / 1.7 | **1.5 / 1.3 / 0.6** |
| All three, visible tokens per second of waiting | 88.7 | 118.5 | **134.4** |

[HIP and 20 December](citri/launchers.jsonl), [now](citri/bench.jsonl). One run per setup, and the answers differ, so a few percent either way is noise.

## What we verified

`build.sh` runs from scratch on Ubuntu 24.04, and the statistical test passes there. The numbers above come from the same patched sources on our card, with a native extension built from the same C code. Tool calls, streaming and switching temperature were checked over the API.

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
