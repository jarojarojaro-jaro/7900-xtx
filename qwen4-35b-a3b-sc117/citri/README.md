# Qwen4 35B-A3B SC117 with DFlash2 on one RX 7900 XTX

| Average tok/s | HIP, 11 Dec | [MTP](../README.md) | This setup |
|---|---:|---:|---:|
| **Code** | 155 | 300 | **465** |
| **English prose** | 114 | 215 | **283** |
| **Reading a 32.8K-token prompt** | 1,911 | 4,215 | **4,900** |

26 December 2026 for this setup (three runs), the others 22 December. T=0, one user. Code is seven tasks (Python, Rust, Java, JSON and a file edit), prose is three, up to 400 tokens each, server-side rates weighted by tokens. The HIP column is our tuned llama.cpp build with MTP drafts and Q4_0 KV, one run. All three use the same SC117 model file and a 450,560-token window. The MTP prefill run had 2K of the 32.8K tokens cached.

**The fast lane for code.** Same weights, same 450,560-token window and same Q8_0 KV cache as our [MTP setup](../README.md), but with the DFlash2 drafter and our sampling patch: **+20 to 23%** overall and **+29 to 35%** on code, JSON and edits.

**Custom inference setup by Enigma LABZ, built on [Citri](https://github.com/kazuho/citri-qwen4-rx7900xtx) by Kazuho Oku**, who wrote the Vulkan engine and its DFlash2 decoding (MIT).

| Decode, tok/s, MTP → DFlash2 | T=0 | T=0.7 | T=1.0 |
|---|---:|---:|---:|
| Editing a file | 353 → **572** | 353 → **545** | 355 → **571** |
| JSON | 312 → **466** | 318 → **459** | 320 → **460** |
| Python | 280 → **337** | 267 → **335** | 263 → **363** |
| Rust | 282 → **310** | 281 → **337** | 277 → **311** |
| Java | 275 → **303** | 280 → **332** | 267 → **323** |
| Code with thinking on | 250 → **292** | 237 → **294** | 223 → **247** |
| English prose | 215 → **234** | 214 → **228** | 212 → **239** |
| All of the above | 265 → **318** | 260 → **320** | 255 → **311** |
| Polish prose | **198** → 157 | **198** → 159 | **194** → 173 |

22 December 2026, stock card, one user. Two runs per engine in alternating order, up to 400 tokens per answer, server-side rates weighted by tokens. [Raw results](results/). These rows and the long chats below predate the latest patches. The averages above are from 26 December ([raw](results/common-test-26-dec.jsonl), [the build without `cheaper-rounds.patch`, in turn](results/common-test-26-dec-morning.jsonl)).

| Long chats, T=0, code and English | 8K | 32K | 128K | 440K |
|---|---:|---:|---:|---:|
| Decode, tok/s | 263 → **339** | 247 → **263** | 246 → **250** | 227 → **255** |
| Next question on the same text, first token, s | 0.6 → **0.1** | 0.7 → **0.2** | 0.7 → **0.4** | 1.4 → **0.5** |
| First read of the text, s | **2.4** → 3.1 | **7.3** → 8.2 | **27.6** → 32.4 | **113.3** → 128.8 |

One run per length, before [`block-cutoff.patch`](block-cutoff.patch) and everything after it. With it this setup reads 440K tokens in **111.1 s instead of 126.1 s** (same command, one run each, [log](results/block-cutoff.txt)), level with the MTP engine. Both engines found a code hidden in the middle of the 8K, 128K and 440K texts, and both missed the 32K one. Peak VRAM 19,567 MiB.

**Pick this one** for coding, structured output, edits and long sessions. **Pick [MTP](../README.md)** for Polish and other languages the drafter does not know well.

| Our [first test](../README.md) of 12 December, T=0 | Then, MTP | Now |
|---|---:|---:|
| Decode, median of four prompts, tok/s | 254.7 | **384.8** |
| Python / English technical text, tok/s | 264.1 / 245.4 | **410.0 / 359.6** |
| Editing a file, tok/s | 350.4 | **693.9** |
| Reading 128K / 440K tokens, tok/s | 4,233 / 3,941 | **5,049 / 4,798** |
| Polish / 128 tokens after 440K, tok/s | **172 / 231.7** | 166.2 / 223.8 |

Same script and prompts, 26 December, average of three runs, one at 440K, [raw lines](results/12-dec-test-now.txt). Four answers of 300 tokens each, so single tasks move more than the averages at the top.

## What we changed

* **Better drafting at any temperature.** Citri chooses how many tokens to draft by their expected value only when decoding greedily. At other temperatures it drafted almost the full window every time and threw most of it away. [`sampled-window.patch`](sampled-window.patch) decides token by token whether one more is worth its time, and learns from what the current text accepts. In a paired test against unpatched Citri: **279 → 313 tok/s at T=0.7 (+12%)** and **282 → 314 at T=1.0 (+11%)**, Polish excluded. The output distribution stays the target model's: the rule sees only tokens already drawn, and [a statistical test](sampled_window_test.rb) checks it.
* **Reading very long prompts, +13.5% at 440K.** Qwen4's sparse attention picks 512 of up to 112,640 blocks for every token. The original shader reads all scores four times. [`block-cutoff.patch`](block-cutoff.patch) guesses a cutoff from a sample, collects candidates in one read, and falls back to the original method whenever the count does not prove the guess safe. The result is exact: after 440K tokens the whole model state has the same checksums. No change at 32K and below.
* **Reading prompts of any length, +5%.** The five matrix shaders used to wait for weights between two barriers. [`load-ahead.patch`](load-ahead.patch) requests the next weights and inputs before multiplying the current ones, and spaces the rows in shared memory 34 words apart instead of 36. 32K: 4,050 → 4,246 tok/s, 128K: 4,111 → 4,314, 440K: 3,941 → 4,127 ([log](results/load-ahead.txt)). The model state after 128K tokens has the same checksums.
* **Reading prompts, another +18%.** [`prompt-kernels.patch`](prompt-kernels.patch) rebuilds most of what is not a big matrix. The recurrent layers used to go token by token. Sixteen tokens now form one small triangular system, and its products run on the matrix units: 19.6 → 6.9 µs per token. The four-stream mixer runs in windows of 1,024 tokens that fit the card's 96 MB cache: 13.6 → 8.2 µs. Causal convolutions, the small BF16 matrices and the shared expert run in tiles, expert outputs travel in FP16, and small steps no longer start a workgroup for every 32 values. The 440K prompt went from 111 to 90 s. Cold prompts: 32K 4,279 → 5,029 tok/s, 128K 4,342 → 5,145, 440K 4,127 → 4,885 ([log](results/prompt-kernels.txt)). The last bits change, so we compared the loss on 3,840 tokens of real text after long prompts: −0.0008 ± 0.0012, no larger than changing the batch size (+0.0008 ± 0.0012).
* **Rewriting a file, +13%.** When the answer repeats at least 16 tokens from the chat, [`context-copy.patch`](context-copy.patch) takes the next ones from there and skips the drafter. The model still checks every token. Three alternating pairs at T=0: file edit 571 → 646 tok/s, everything else within ±1.1%. [Test](context_copy_test.rb). `CITRI_CONTEXT_COPY=0` turns it off.
* **No naps between rounds, +3% on code.** After every round the CPU core that waits for the card fell asleep and woke up 0.3 to 0.4 ms late. [`poll-short-runs.patch`](poll-short-runs.patch) keeps asking for up to 30 ms instead. Same day, alternating runs at T=0: code 395 → 407 tok/s, prose 243 → 248, reading 4,815 → 4,910. The price is one busy core while the model writes (6% before), and none when idle.
* **Cheaper rounds, +14% on code and +16% on prose.** Every round drafts a few tokens and checks them in one pass. [`cheaper-rounds.patch`](cheaper-rounds.patch) makes both steps shorter. Checking 4 tokens took 7.95 ms and now takes 7.35, checking 7 went from 11.2 to 9.3, and drafting from 1.86 to 1.25 ms:
  * Each check width from 2 to 8 has its own shader. Widths 3, 5, 6 and 7 used to share a general one.
  * Matrices with few rows get two to four waves per row. With one, most of the card waited.
  * Steps that do not depend on each other run together, and every small step has its own pipeline, because fetching the code of one big shader took longer than running it.
  * The drafter scores only the 98,304 most frequent tokens. That covers 99.9% of code and English. When an answer uses rarer ones, it goes back to the whole vocabulary.

  Three alternating pairs at T=0: code 408 → 465 tok/s, prose 245 → 283. The loss on 6,137 tokens of real text is the same, 0.4367 against 0.4367 (paired difference 0.0000 ± 0.0025).
* **New chats behind the same system message start at once.** The engine could only go back to multiples of 8,192 tokens, so agents paid for their system message in every new chat. [`system-checkpoint.patch`](system-checkpoint.patch) saves the state right after it, from 1,024 tokens up. Behind 5,800 tokens the first token of a new chat came after **0.09 s instead of 1.38 s**, with no change in speed elsewhere. The idea is from Citri Muse 0.4.1. [Test](system_checkpoint_test.rb).
* **Going back to a long chat.** [`live-fork.patch`](live-fork.patch) keeps the original conversation in system RAM when you edit a message or ask a side question. Returning to a 121K-token chat took 0.8 s, against 30 s for reading it again.
* **Our weights.** Two small patches let the engine use Unsloth's n-gram table from the main setup, so you download it once.
* **Serving.** [`server.rb`](server.rb) adds forced and named tool calls.

At T=0 the window width follows measured time, so a repeated prompt can give a slightly different answer. The MTP engine repeats exactly.

## Build and run

You need everything from the [main setup](../README.md#setup-step-by-step) except Rust: Mesa RADV 26.2.8 or newer, and enough RAM for the 21.8 GB n-gram table plus up to 8 GB of saved chats (we have 64 GB).

```bash
sudo apt install git cmake build-essential curl patch xz-utils ruby ruby-dev rake libvulkan-dev mesa-vulkan-drivers vulkan-tools glslc spirv-tools
git clone https://github.com/jarojarojaro-jaro/enigma-labz.git
cd enigma-labz/qwen4-35b-a3b-sc117
MODELS=$HOME/models/qwen4 ./scripts/download-model.sh    # skip if you already run the MTP setup
cd citri
bash build.sh
bash download-drafter.sh                                 # 0.8 GB
bash run.sh
```

The shaders need `glslc` from shaderc 2025.2 or later. Ubuntu 24.04 has an older one, so `build.sh` then downloads the Vulkan SDK (367 MB) and takes only the compiler from it. `JOBS` sets build parallelism (default 2). `PORT`, `CTX`, `CPUS`, `MODELS` and `CACHE_MIB` override the launcher.

```bash
curl -fsS http://127.0.0.1:18796/health
python3 bench.py 18796        # add 0.7 or 1.0 for another temperature
```

OpenAI-compatible base URL `http://127.0.0.1:18796/v1`, model `qwen4-sc117`. **Set 450560 in your client too.** Switching between T=0 and other temperatures rebuilds the GPU graph, about 7 s, so keep one temperature per session.

## What we verified

This folder builds from scratch on Ubuntu 24.04, and the same scripts, with the downloaded drafter, ran on our card: Python 352, JSON 477 and file edits 586 tok/s at T=0; 345, 451 and 534 at T=0.7 (one run each of `bench.py`). On that machine Ruby and the Vulkan loader were already unpacked, so the `apt` line was tested only on the build machine.

Patches: MIT, like Citri. Weights and drafter keep their own licenses.
