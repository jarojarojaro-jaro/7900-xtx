# Qwen3.8 27B on a single Radeon RX 7900 XTX

**Custom inference infrastructure by Enigma LABZ, built on [llama.cpp](https://github.com/ggml-org/llama.cpp).** ROCm / HIP, 4-bit KV, the model's own MTP drafter, the full native **262,144-token** window on one stock 24 GB card.

| | Unsloth UD-Q4_K_XL (default) | OrcaRouter Uncensored Q4_K_M |
|---|---:|---:|
| Decode, 4 short prompts, median, T=0 / T=0.7 | **122.3 / 124.5 tok/s** | **126.3 / 129.3 tok/s** |
| Prefill, 254,977 tokens | 497.0 tok/s | 492.0 tok/s |
| Peak VRAM at that depth | 23,236 MiB | 23,322 MiB |
| Decode after 255K tokens | 73.8 tok/s | not measured on this build |
| Measured | 30 Nov 2026 | 28 Nov 2026 |

One user, text only, no overclock or power tuning. The 27B has 27B active parameters per token, so without speculation it runs at 41 to 42 tok/s here. The rest comes from verifying several tokens per step.

## Against stock llama.cpp

19 Oct 2026, same card, same GGUF, an earlier build of this engine against upstream `4c3c5810f`. Six prompts, three seeds, T=1. Copy means rewriting a file already in the prompt, T=0.

| Decode, tok/s | llama.cpp | llama.cpp + its MTP | Ours |
|---|---:|---:|---:|
| UD-Q4_K_XL, chat | 35.8 | 60.1 | **114.8** |
| Uncensored Q4_K_M, chat | 36.8 | 55.8 | **111.4** |
| UD-Q4_K_XL, copy | | 89.1 | **419.9** |
| Uncensored Q4_K_M, copy | | 84.7 | **434.9** |

Do not compare these rows with the table above: different scripts and prompts. Upstream has moved since then.

## Build and launch

You need Linux, access to `/dev/kfd` and `/dev/dri/render*`, about 17 GB for one model, and ROCm with HIP. We used ROCm core 10.0. Keep the GPU free.

```bash
sudo apt install git cmake build-essential curl python3 util-linux libssl-dev
git clone https://github.com/jarojarojaro-jaro/enigma-labz.git
cd enigma-labz/qwen3.8-27b
export ROCM_PATH=/opt/rocm/core-10.0   # /opt/rocm on other installations
"$ROCM_PATH/bin/rocminfo" | grep gfx1100
bash build.sh
bash download.sh
bash run.sh
```

For the uncensored model, accept the terms of [orcarouter/Qwen3.8-27B-Uncensored-GGUF](https://huggingface.co/orcarouter/Qwen3.8-27B-Uncensored-GGUF), then `HF_TOKEN=... MODEL=uncensored bash download.sh` and `MODEL=uncensored bash run.sh`.

`JOBS` sets build parallelism (default 2). `PORT`, `CTX`, `CPUS` and `EFFORT` (`low`, `medium`, `xhigh`) override the launcher. The first start converts the MTP layer and stores it in `~/.cache/llama-mtp`; later starts reuse it.

**Prompt cache.** Conversations you switch between are kept in system RAM. The launcher allows 8 GiB; we run it with `CACHE_RAM=40960` on a machine with enough memory. This changes how often long chats are read again, not decode speed.

**If the card falls asleep.** With runtime power management on, an idle card can move the model to system RAM and decode drops to about 4 tok/s. Keep it awake: `echo on | sudo tee /sys/class/drm/card*/device/power/control`.

## Check it

```bash
curl -fsS http://127.0.0.1:8080/health
python3 bench.py 8080 test
```

OpenAI-compatible base URL `http://127.0.0.1:8080/v1`, model `qwen3.8-27b`. **Set 262144 in your client too**, otherwise it may compact the chat much earlier. `bench.py` is the script behind the first table: code, a technical explanation, a Polish story and JSON, 300 tokens each, thinking off. The Polish story is the slowest because fewer drafts are accepted (73.1 tok/s at T=0 on UD).

## What we changed

`engine.patch` applies to llama.cpp `e60eff95f`.

* **Speculation.** MTP drafts four tokens from a 65,536-token vocabulary (`draft-vocab.txt`), with the draft head converted to IQ4_XS at load. Text already in the context is proposed as well and verified in windows of up to 16. The target model checks every token. At T=0 our regression prompts gave the same output hashes across these optimizations.
* **Kernels for RDNA3.** Matrix products for 1 to 16 columns, gated delta-net, 4-bit KV attention read directly from VRAM. For UD that last one removes a 16-bit copy of the KV during prefill and is what lets the full window fit.
* **Less launch overhead.** Compute graphs are recorded once and replayed as PM4 command buffers.
* **Server.** Prompt reuse across sessions, checkpoints for the recurrent layers, parallel tokenization, and user text that can no longer inject special tokens or tool-call markers.

**PM4 safety.** On this GPU, PM4 replay without `GGML_HIP_PM4_WA=2` can hang and reset the card. The published patch leaves replay off unless you ask for it, and `run.sh` always sets the tested combination. `PM4=0 bash run.sh` turns it off and costs a few percent.

## What we have not verified

On 22 December 2026 we built this folder from scratch with these scripts on a clean Ubuntu 24.04 machine with ROCm core 10.0 and checked the UD download. The gated uncensored download was not tested. That machine has no AMD GPU, so **the clean build has not been run on the card yet**. It did load the UD model there and answer a short prompt correctly on the CPU, with 24 of 26 drafts accepted. The speeds come from our development builds of the same source. The uncensored numbers were measured one patch earlier, without the direct 4-bit attention that `MODEL=ud` selects; `run.sh` keeps the kernel it was measured with. Other cards, Windows and multi-user serving are untested. Speed depends on the text: expect less than the median on languages other than English.

`engine.patch` is MIT, like llama.cpp. Model weights keep their own licenses.
