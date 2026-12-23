# Inkling 2 Mini on a single Radeon RX 7900 XTX

**Custom inference infrastructure by Enigma LABZ, built on [Project Maya](https://github.com/mw00/project-maya).** ROCm / HIP, AtomicChat's uncensored AD-Q4_K, 4-bit KV, the DSpark drafter and a **696,969-token** window on one stock 24 GB card.

| | Result |
|---|---:|
| Decode, 4 short prompts, median, T=0 / T=0.7 | **161.1 / 156.7 tok/s** |
| Rewriting a file from the prompt | 453.9 tok/s |
| Editing a file from the prompt | 377.2 tok/s |
| Prefill, 128K / 546K tokens | 2,083 / 916 tok/s |
| 633,877-token prompt, five hidden facts | 5 of 5 found, answer at 91.5 tok/s |
| Second question about the same 128K document, time to first token | 60.2 s → 2.8 s |

Measured between 27 Nov and 4 Dec 2026 on our own builds, one user, text only, no overclock or power tuning. The prefill figures come from slightly earlier builds, the decode figures and the second-question test from this one.

## Build and launch

You need Linux, access to `/dev/kfd` and `/dev/dri/render*`, about 18 GB for the weights, and ROCm with HIP, hipBLAS and hipBLASLt. We used ROCm core 10.0.

```bash
sudo apt install git cmake build-essential curl python3 python3-venv util-linux
git clone https://github.com/jarojarojaro-jaro/enigma-labz.git
cd enigma-labz/inkling-2-mini
export ROCM_PATH=/opt/rocm/core-10.0   # /opt/rocm on other installations
"$ROCM_PATH/bin/rocminfo" | grep gfx1100
bash build.sh
bash download.sh
bash run.sh
```

`JOBS` sets build parallelism (default 2), `PYTHON` another interpreter for the server environment. `PORT`, `CTX` and `CPUS` override the launcher.

**The full window needs the whole card.** At 696,969 tokens the engine peaks at 23.97 of 23.98 GiB. If a desktop or another program uses the GPU, start with `CTX=524288 bash run.sh` or less.

## Check it

```bash
curl -fsS http://127.0.0.1:8080/v1/models
python3 bench.py 8080 test
```

OpenAI-compatible base URL `http://127.0.0.1:8080/v1`, model `inkling-2-mini`. **Set the same context size in your client**, otherwise it may compact the chat much earlier. `bench.py` is the script behind the first row: code, a technical explanation, a Polish story and JSON, 300 tokens each, thinking off.

## What we changed

`engine.patch` applies to Project Maya `v1.1.73`. `run.sh` writes the full configuration to `maya.json`.

* **AD-Q4_K runs natively.** Experts are read straight from their Q4_K and Q5_0 blocks, without converting the file.
* **4-bit KV.** Attention reads it directly. This is what makes the window larger than 262K practical on 24 GB.
* **Drafting at any temperature.** The drafter runs on the GPU with a 32,834-token shortlist from [Nib](https://github.com/Chromadera/nib). The window width follows its confidence, and drafting pauses when it does not pay. The target model checks every token.
* **Copies.** Text already in the context is verified up to 128 tokens at a time, which is where the rewrite and edit speeds come from.
* **Snapshots inside long prompts.** Every 4,096 tokens, so a second question about the same document does not read it again.
* **RDNA3 kernels** for experts, attention, short convolutions and routing, plus smaller buffers.

Several of these started as ideas from other open engines, mainly Nib and Tintero. Project Maya wrote the engine, the server and the tokenizer.

## What we have not verified

On 22 December 2026 we built this folder from scratch with these scripts on a clean Ubuntu 24.04 machine with ROCm core 10.0 and checked the downloads. That machine has no AMD GPU, so **the clean build has not been run on the card yet**. The speeds come from our development builds of the same source. Other cards, Windows, images and multi-user serving are untested with this configuration. The 696,969-token window was tested up to 633,877 input tokens. The model is an uncensored derivative and will answer requests the original refuses.

`engine.patch` is MIT, like Project Maya. The weights, drafter and shortlist keep their own licenses and are downloaded from their authors.
