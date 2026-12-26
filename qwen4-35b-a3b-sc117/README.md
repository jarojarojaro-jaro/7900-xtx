# Qwen4-35B-A3B (SC117 uncensored) on one RX 7900 XTX: 259 t/s, 450K context

> **Writing code? Use the [DFlash2 setup](citri/).** Same weights and window: 418 tok/s on Python, 535 on JSON and 723 on a file edit at T=0, and it reads long documents faster too. The setup on this page (MTP) is for Polish and other languages the drafter does not know well.

One consumer Radeon, factory clocks, a 35B MoE model with a 450 560-token context fully in VRAM:

| what | result |
|---|---:|
| decode, median of 4 prompts, T=0 | **259.2 t/s** |
| decode, median of 4 prompts, T=0.7 | 262.1 t/s |
| English technical answer / Python code / JSON (T=0) | 249.7 / 268.7 / 297.3 t/s |
| Polish story (T=0) | 176.6 t/s |
| code edit (copy speculation) | 353.1 t/s |
| decode at 128K / 440K context depth | 251.5 / 234.5 t/s |
| prefill at 128K / 440K | 4 228 / 3 934 t/s |
| time to first token: short prompt / 128K / 440K | 0.11 s / 30.3 s / 111.8 s |
| second turn on a 128K chat (prefix cache) | 0.11 s (VRAM) / 0.19 s (RAM) |
| peak VRAM with the 450 560-token window allocated | **19 929 MiB** of 24 GiB (was 20 899) |

For comparison, stock llama.cpp on the same card, model and benchmark: about 111 t/s decode, 1 220 t/s prefill at 128K and 68 t/s decode at 128K. That makes this setup 2.3× faster in short chat, 3.5× faster in prefill and 3.6× faster at 128K.

All numbers come from `bench/qbench.py`: server-side timing, mean of 2 runs in an ABBA order, measured 2026-12-12 (setup S6). On 2026-12-22 we moved the token embeddings to system RAM: 970 MiB less VRAM, identical answers, same speed (`bench/results/s6.txt`). The second-turn times are from S5.

## What it is

- **Model:** [SC117/Qwen4-35B-A3B-abliterated-GSQ-RCO-GGUF](https://huggingface.co/SC117/Qwen4-35B-A3B-abliterated-GSQ-RCO-GGUF), IQ3_XXS, 15.5 GB, Apache-2.0.
  - It is an abliterated build of ISTA-DASLab's GSQ-RCO quant: 78 of 911 tensors are edited, and the rest are byte-identical to the original.
  - It includes the official MTP head (synced 2026-12-07).
  - In our test it refused 0 of 12 prompts that the base model refuses.
- **N-gram table:** `engram/Qwen4-35B-A3B-engram-Q8_0.gguf_file` from [unsloth/Qwen4-35B-A3B-GGUF](https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF), 21.8 GB.
  - This is Qwen4's per-layer token embedding lookup.
  - It stays in system RAM.
- **Engine:** [Maggus407/AMD-XTX-Qwen4-Engine](https://github.com/Maggus407/AMD-XTX-Qwen4-Engine), MIT.
  - It is a Rust + Vulkan inference engine written for Qwen4 on the 7900 XTX.
  - We pin it at base commit `fdb3d1f` and apply the 20 patches in `patches/`.
  - The patches add the IQ quant types that SC117 needs, faster expert kernels, a 450K context with Q8_0 KV in VRAM, adaptive MTP and the other changes listed below.
- **Driver:** Mesa RADV 26.2.8 (Vulkan). No ROCm needed.
- **API:** OpenAI-compatible `/v1/chat/completions` with streaming, plus `/health` and `/metrics`.

### Our test machine

| part | detail |
|---|---|
| GPU | Radeon RX 7900 XTX 24 GB (gfx1100), stock clocks and power limit |
| CPU | Ryzen 7 5700X |
| RAM | 64 GB DDR4 |
| OS | Ubuntu 24.04 server, kernel 6.8 |
| driver | Mesa 26.2.8 RADV from the kisak-mesa PPA, unpacked in userspace |

RAM matters. The n-gram table (21.8 GB) and the host side of the prefix cache (up to 8 GB) live in system memory. We ran with 64 GB, and we have not tested 32 GB.

## Setup, step by step

### 1. Vulkan driver (Mesa ≥ 26.2.8)

Ubuntu 24.04 ships an older RADV. With sudo:

```bash
sudo add-apt-repository ppa:kisak/kisak-mesa
sudo apt update && sudo apt upgrade
vulkaninfo --summary | grep -i driverInfo   # should show Mesa 26.2.8 or newer
```

We measured on 26.2.8. The PPA now ships 26.3.x, which we have not measured.

Without sudo, download the `.deb` files from the PPA and run `scripts/mesa-userspace.sh <dir>`. It unpacks them into `~/.local/vk26` and writes an ICD file, and `run.sh` picks it up automatically.

### 2. Build tools

- Rust via [rustup](https://rustup.rs). The engine pins its toolchain in `rust-toolchain.toml`. We built with `RUSTUP_TOOLCHAIN=1.91.1`.
- `glslangValidator` in `PATH`, used to compile the GLSL shaders to SPIR-V. We used the Khronos release binary 16.6.0 from [KhronosGroup/glslang releases](https://github.com/KhronosGroup/glslang/releases).

### 3. Build the engine (CPU only)

```bash
git clone https://github.com/jarojarojaro-jaro/enigma-labz
cd enigma-labz/qwen4-35b-a3b-sc117
ENGINE_DIR=$HOME/src/amd-xtx-qwen4 ./scripts/build-engine.sh
```

The script clones the engine, checks out `fdb3d1f`, applies `patches/*.patch` with `git am` and builds `target/release/amd-engine-server` plus two correctness tools.

### 4. Download the model (37 GB)

```bash
MODELS=$HOME/models/qwen4 ./scripts/download-model.sh
```

The script also checks SHA-256 for both files.

### 5. Run

```bash
./scripts/run.sh                 # 127.0.0.1:18796, ctx 450560
PORT=8081 CTX=262144 ./scripts/run.sh   # any setting can be overridden
```

Test it:

```bash
curl -s http://127.0.0.1:18796/v1/chat/completions -H 'Content-Type: application/json' -d '{
  "messages": [{"role": "user", "content": "Explain a B-tree in three sentences."}],
  "max_tokens": 200, "temperature": 0, "stream": false}'
```

The model loads in about 4 to 6 seconds once the files are in the page cache.

To put it behind one port together with other local models, see `scripts/llama-swap.example.yaml` ([llama-swap](https://github.com/mostlygeek/llama-swap)). Only one model fits in 24 GB at a time.

### 6. Check correctness (optional)

The engine includes two checks:
- `target/release/examples/verify_sc117_kernels` checks every GPU kernel against the ggml CPU reference. Expected: `failures=0`.
- `target/release/examples/sc117_oracle_parity` compares logits against an FP32 CPU oracle. Expected: mean KL about 2.5e-10, top-1 16/16.

With our settings, these are the MD5 hashes of the T=0 answers to the four qbench prompts (300 tokens each). The same hardware and driver should reproduce them:

| prompt | MD5 |
|---|---|
| code | `7dbdc43b66c669f2185189dff6c0e16d` |
| tech | `77f8d3051b7a812cb7c42505645b58d1` |
| pl | `73c9a7846c282cc8fdb805bb651cf31d` |
| json | `dfcfd4742c4e909d4febfaa6ed332e76` |
| edit (512 tokens) | `f6a821cb8b4295df59e4a13cc61fcc8a` |

### 7. Benchmark (optional)

```bash
cd bench
./qbench.sh --skip-mid --skip-long myrun -- ../scripts/run.sh   # short run, about 20 s after load
./qbench.sh myrun-full -- ../scripts/run.sh                     # adds 8K/32K/128K axes, about 60 s
./qbench.sh --fill-only long440k.txt myrun-fill -- ../scripts/run.sh   # 440K fill, about 2 min
```

`qbench.sh` starts the server, runs the fixed prompts and writes JSON to `bench/results/`. The prompts are a Python LRU cache module, a B-tree explanation, a Polish story, a JSON list of 15 employees and a code edit. The long prompts are llama.cpp source code.

It pins the server to cores 2-5 and reads GPU power from `card0` hwmon. Some console labels are in Polish.

## Settings explained

`run.sh` sets everything. Every setting is an environment variable you can override.

| setting | value | what it does |
|---|---|---|
| `--ctx` | 450560 | context length. The KV cache is Q8_0, 5.4 GB, and all of it stays in VRAM |
| `--kv` | q8 | KV cache type |
| `--spec` / `--margins` | 3 / 0.5,1,2 | MTP speculation: up to 3 draft tokens per step, verified in one 4-column pass. The margins gate how deep it drafts |
| `AMD_ENGINE_ADAPT_MTP` | 1 | drafts shallower after several misses in a row, then returns to depth 3. Polish +6% |
| `--suffix` | hybrid:12 | copy speculation from the prompt and history, with bounded lookback. Code edits +3.4% |
| `AMD_ENGINE_DRAFT_VOCAB` | q4x-pl | calibrated 40 960-token shortlist for the draft head |
| `--prefill` / `PF_MAX_TOK` | f16 / 2048 | f16 prefill path with 2 048-token chunks |
| `AMD_ENGINE_PREFIX_CACHE_MB` | 8192 | prefix cache in VRAM and host RAM, with the system prompt and tools pinned |
| `AMD_ENGINE_SSE_FIRST_FLUSH` | 1 | send the first streamed token immediately. Short TTFT 207 → 118 ms |
| `AMD_ENGINE_MVR_IQ_FAST`, `_FUSED_GU`, `AMD_ENGINE_DENSE_VLPR` | 1 | bandwidth kernels: wide IQ loads, fused MoE gate+up+SwiGLU, narrow Q4_K rows. +3.8% decode |
| `AMD_ENGINE_MV_DECODE_ONCE`, `MVR_IQ_RPG_2048/512`, `ATTN_SPARSE_AHEAD` | 1, 16/64, 2 | kernel shapes tuned for SC117 and the 4-column window. +2.3 to +4.7% on every axis |
| `AMD_ENGINE_IQ3_WINDOW`, `AMD_ENGINE_HC_QUAD` | adaptive, 8 | share expert reads between neighbouring tokens and mix 8 positions per workgroup. +2.1% decode |
| `AMD_ENGINE_EMBED_HOST` | 1 | keep the token embedding table in system RAM. Each token reads one 4 KB row, so it frees 970 MiB of VRAM at no measurable cost |
| `AMD_ENGINE_PLE_POPULATE` | 1 | if the 21.8 GB n-gram table cannot be mlocked (memlock limit), pre-fault it once (1.3 s) |

Lower `CTX` if you need VRAM for something else. VRAM use is about 15.5 GB of weights plus KV that scales with context.

### Set the same context in your client

The server holds 450 560 tokens, but your agent or chat app may not know that. Before patch 0018 the context size was only in `GET /v1/models` under `data[0].meta.n_ctx`, which many clients do not read. Clients that cannot detect the size fall back to their own default, often 131 072 (128K), and then compact or cut the conversation at 128K although the server has room for 3.4× more. Since patch 0018 the server also reports it as `context_length` and `max_model_len` in `/v1/models` and in `/props`, so clients that read those fields pick it up by themselves. Still check it in your client.

Check what the server holds:

```bash
curl -s http://127.0.0.1:18796/v1/models | python3 -c 'import json,sys; print(json.load(sys.stdin)["data"][0]["meta"]["n_ctx"])'
```

Then set the context window (often called `context_length`, `contextWindow`, `max_context` or `num_ctx`) in the client to that number, and keep its compaction threshold below it with room for the reply. Example: 450 560 window, compact at about 400 000. If you changed `CTX`, use your value.

## How we got here

Each step was kept only if the output stayed bit-identical (MD5) and no benchmark axis dropped by more than 3%.

| step | median decode T=0 | change |
|---|---:|---|
| stock llama.cpp, MTP2 | ~111 | baseline |
| our llama.cpp fork (HIP, 15 switches) | 140.0 | +26% |
| this Vulkan engine + SC117 support (patches 0001-0004), MTP2 | 222.6 | prefill at 128K 1 189 → 2 246 t/s |
| S3: Q8_0 KV in VRAM, f16 prefill, bandwidth kernels (0005-0014), MTP3 | 241.9 | prefill 4 233 t/s at 128K |
| S4: adaptive MTP depth, bounded hybrid copy (0015) | 242.8 | Polish +6.1%, code edit +3.4% |
| S5: kernel shapes for 4 columns, n-gram table populate (0016) | 254.7 | +4.7% |
| S6: shared expert reads, wider Q8 mixer groups (0019) | **259.2** | +2.1% |
| embeddings in system RAM (0020) | 259 | VRAM 20 899 → 19 929 MiB |

Patch 0017 adds live counters to `/metrics` (`amd_engine_live_*`). It does not change speed or output.

Patch 0018 reports the context size in every field clients probe for it: `context_length` and `max_model_len` in `/v1/models`, and a llama-server style `/props` with `default_generation_settings.n_ctx`. It does not change speed or output.

### What did not help (measured and rejected)

- **IQ3_S expanded lookup table in LDS:** −3.9%.
- **A "quiet tail" draft window:** not bit-identical.
- **Smaller MTP margins (0,0.25,0.5 and others):** no win on English.
- **More draft columns:** the 4-column verify window is the limit, since every extra token costs about 1.8 ms.

## Credits and licenses

- Engine: Maggus407, [AMD-XTX-Qwen4-Engine](https://github.com/Maggus407/AMD-XTX-Qwen4-Engine), MIT. Our patches in `patches/` are released under the same MIT license.
- Model: [SC117](https://huggingface.co/SC117/Qwen4-35B-A3B-abliterated-GSQ-RCO-GGUF), based on [ISTA-DASLab GSQ-RCO](https://huggingface.co/ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF) and [Qwen/Qwen4-35B-A3B](https://huggingface.co/Qwen/Qwen4-35B-A3B), Apache-2.0.
- N-gram table: [Unsloth](https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF), Apache-2.0.
- Benchmark prompt files `bench/long*.txt` contain llama.cpp source code (MIT).
