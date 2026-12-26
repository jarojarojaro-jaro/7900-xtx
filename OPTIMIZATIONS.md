# Everything that made these models faster

One list for Qwen4 35B and Muse Glimmer 1.5 30B on one stock RX 7900 XTX. How the current setups compare with the previous ones is [at the end](#against-the-previous-setups).

Each row was measured on its own, before and after that one change. The rows do not add up: they speed up different things, and some belong to an engine we have since replaced.

## Qwen4 35B-A3B

| What | How it works | Gain | Measured on | Where |
|---|---|---:|---|---|
| Half-precision reading, bigger batches | Prompt math in FP16, 2,048 tokens per batch | **+88%** | reading 128K tokens, 2,247 → 4,230 tok/s | [run.sh](qwen4-35b-a3b-sc117/scripts/run.sh) |
| Vulkan engine instead of HIP | An engine written for this model and card, ported to our weights | **+59%** | decode, T=0, 140.0 → 222.6 | [0002](qwen4-35b-a3b-sc117/patches/0002-Support-SC117-quants-IQ3_S-IQ3_XXS-IQ2_S-IQ2_XS-IQ2_.patch), [0003](qwen4-35b-a3b-sc117/patches/0003-Add-LDS-LUT-mvr_iq-routed-expert-kernels-untiered-VR.patch) |
| Drafting 7 tokens ahead | DFlash2 proposes up to 7 tokens, MTP up to 3 | **+29%** | code, T=0, 299.9 → 386.3 (Polish gets slower) | [citri](qwen4-35b-a3b-sc117/citri/) |
| One-pass block selection | A sample guesses the cutoff, one read collects candidates, their count proves the guess | **+13.5%** | reading 440K tokens, 126.1 → 111.1 s, same state checksums | [block-cutoff.patch](qwen4-35b-a3b-sc117/citri/block-cutoff.patch) |
| Prompt kernels rebuilt | The recurrence runs in blocks of 16 tokens on the matrix units, the stream mixer works in cache-sized windows, convolutions, packing and small matrices run in tiles | **+18.5%** | reading 128K tokens, 4,342 → 5,145 tok/s; +17.5% at 32K, +18% at 440K; loss on real text within noise | [prompt-kernels.patch](qwen4-35b-a3b-sc117/citri/prompt-kernels.patch) |
| Copying from the chat | When the answer repeats earlier text, the next tokens come from there and the drafter rests | **+13%** | editing a file, T=0, 571 → 646 tok/s; other tasks unchanged | [context-copy.patch](qwen4-35b-a3b-sc117/citri/context-copy.patch) |
| Drafting only what pays off | When sampling, one more draft token only if it is worth its time | **+12%** | decode, T=0.7, 279 → 313 | [sampled-window.patch](qwen4-35b-a3b-sc117/citri/sampled-window.patch) |
| Cheaper rounds | A shader for each check width, more waves for small matrices, independent steps together, a pipeline per small step, and a drafter that scores the frequent 40% of the vocabulary | **+14%** | code, T=0, 408 → 465 tok/s; prose +16%, 245 → 283; same loss on real text | [cheaper-rounds.patch](qwen4-35b-a3b-sc117/citri/cheaper-rounds.patch) |
| Kernels reshaped for this model | Workgroup shapes for 4 columns, shared weight reads, wider mixer groups, mapped n-gram table | **+7%** | decode, T=0, 243.2 → 259.2 | [0016](qwen4-35b-a3b-sc117/patches/0016-Populate-n-gram-table-and-profile-4-columns.patch), [0019](qwen4-35b-a3b-sc117/patches/0019-S6-share-adjacent-IQ3_S-expert-reads-and-mix-8-posit.patch) |
| The CPU stays awake | Short GPU runs are polled instead of waited for: a sleeping core woke up 0.3 to 0.4 ms late, every round. One core is busy while the model writes | **+3%** | code, T=0, 395 → 407 tok/s; prose +2%, reading +2% | [poll-short-runs.patch](qwen4-35b-a3b-sc117/citri/poll-short-runs.patch) |
| New chats go on from the system message | A saved state right after it, whatever its length | **1.38 → 0.09 s** | first token of a new chat behind a 5,800-token system message | [system-checkpoint.patch](qwen4-35b-a3b-sc117/citri/system-checkpoint.patch) |
| Copying straight from your file | Drafts are taken from matching text in the prompt | **+6%** | rewriting a file | [0015](qwen4-35b-a3b-sc117/patches/0015-Adaptive-MTP-and-bounded-hybrid-suffix.patch) |
| Expert steps merged into one pass | Gate, up and SwiGLU in one dispatch: 78 fewer per window | **+4%** | decode, T=0, 231.1 → 239.9 | [0012](qwen4-35b-a3b-sc117/patches/0012-Add-AMD_ENGINE_MVR_IQ_FUSED_GU-1-fused-MoE-gate-up-s.patch) |
| Loading ahead | The next weights and inputs travel while the card multiplies the current ones, and shared-memory rows are 34 words apart | **+4.9%** | reading 128K tokens, 4,111 → 4,314 tok/s; +4.7% at 440K; same state checksums | [load-ahead.patch](qwen4-35b-a3b-sc117/citri/load-ahead.patch) |
| Embeddings moved to system RAM | The token table sits in RAM instead of VRAM | **−970 MiB** | peak VRAM, same answers and speed | [0020](qwen4-35b-a3b-sc117/patches/0020-Add-AMD_ENGINE_EMBED_HOST-1-token-embeddings-in-host.patch) |

## Muse Glimmer 1.5 30B

| What | How it works | Gain | Measured on | Where |
|---|---|---:|---|---|
| Vulkan engine instead of HIP | A Vulkan engine for this model, with our memory plan | **+56%** | code, T=0, 114.2 → 178.4 | [citri](muse-glimmer-1.5-30b/citri/) |
| A tree of drafts | 15 proposals branch where the drafter hesitates, and one pass checks them all | **+19%** | prose, T=0, 96.0 → 114.5 tok/s; code +8%, 200.8 → 216.9 | [draft-tree.patch](muse-glimmer-1.5-30b/citri/draft-tree.patch) |
| Cheaper checks of 16 drafts | A newer Citri by Kazuho Oku checks 16 drafted tokens in about 22 ms and needs less memory; our tree of drafts runs on top | **+27%** | code, T=0, 226 → 287 tok/s; prose +26%, 111 → 140; peak VRAM −3.4 GiB | [citri](muse-glimmer-1.5-30b/citri/) |
| Reading the 8-bit cache directly | Verification unpacks Q8_0 keys and values inside the matrix tile instead of converting the whole history first, plus a cheaper mask (HIP) | **+18%** | decode with 496K tokens in context | [long-context.patch](muse-glimmer-1.5-30b/long-context.patch) |
| Leaner memory plan, 2× batches | No buffers for steps the engine already fuses, so 512-token batches fit | **+15%** | reading 21K tokens, 808 → 931 tok/s | [citri](muse-glimmer-1.5-30b/citri/) |
| Attention split by prompt, not window | 16 parts of the filled history instead of 62 of the whole window | **+10.5%** | reading 64K tokens, 955 → 1,055 tok/s | [speed.patch](https://github.com/jarojarojaro-jaro/enigma-labz/blob/78f16405eb61d2fe8284bf642658a51639af95f5/muse-glimmer-1.5-30b/citri/speed.patch) |
| Whole words instead of bytes | The compiler took packed bytes apart and rebuilt them before every matrix product; one line stops it. Checking 16 drafted tokens: 31.7 → 26.8 ms | **+10%** | code, JSON and a file edit, T=0, 182 → 200 | [whole-words.patch](https://github.com/jarojarojaro-jaro/enigma-labz/blob/78f16405eb61d2fe8284bf642658a51639af95f5/muse-glimmer-1.5-30b/citri/whole-words.patch) |
| Batches doubled again | 512 → 1,024 tokens | **+8%** | reading, 928 → 1,001 tok/s | [speed.patch](https://github.com/jarojarojaro-jaro/enigma-labz/blob/78f16405eb61d2fe8284bf642658a51639af95f5/muse-glimmer-1.5-30b/citri/speed.patch) |
| Drafting up to 15 tokens ahead | The length follows what recent text accepted | **+8%** | code, T=0.7, three seeds, 173 → 187 | [speed.patch](https://github.com/jarojarojaro-jaro/enigma-labz/blob/78f16405eb61d2fe8284bf642658a51639af95f5/muse-glimmer-1.5-30b/citri/speed.patch) |
| Fetching ahead, narrower tiles | Attention requests the next keys while it multiplies the current ones; 64-row tiles suit how the driver now runs these shaders (from Citri 0.1.3) | **+8.2%** | reading 119K tokens, 927 → 1,003 tok/s; +5.6% at 30K; same logits | [prefill.patch](https://github.com/jarojarojaro-jaro/enigma-labz/blob/78f16405eb61d2fe8284bf642658a51639af95f5/muse-glimmer-1.5-30b/citri/prefill.patch) |
| 24-bit integer math | A cheaper multiply where the numbers fit in 24 bits (HIP) | **+3%** | decode, three tasks | [long-context.patch](muse-glimmer-1.5-30b/long-context.patch) |
| No padding on short prompts | Remainders run at 16 to 512 tokens instead of a full batch | **−33% wait** | first word in a short chat, 0.55 → 0.37 s | [speed.patch](https://github.com/jarojarojaro-jaro/enigma-labz/blob/78f16405eb61d2fe8284bf642658a51639af95f5/muse-glimmer-1.5-30b/citri/speed.patch) |
| Chat history kept in RAM | A side question or an edit no longer discards the original | **54 → 1.9 s** | first word back in a 97K-token chat | [live-fork.patch](muse-glimmer-1.5-30b/citri/live-fork.patch) |

The engines are not written from scratch: each folder names the project it builds on and its license.

## Against the previous setups

![Decode on code against our previous setups: Qwen4 35B +55%, Muse Glimmer 1.5 30B +152%](assets/speed.png)

| Average tok/s, before → now | Code | English prose | Reading a 30K prompt | Window |
|---|---:|---:|---:|---:|
| [Qwen4 35B](qwen4-35b-a3b-sc117/citri/) | 300 → **465** (+55%) | 215 → **283** (+32%) | 4,215 → **4,900** (+16%) | 450K |
| [Muse Glimmer 1.5 30B](muse-glimmer-1.5-30b/) | 114 → **287** (+152%) | 63 → **140** (+122%) | 758 → **1,226** (+62%) | 500K |

26 December 2026 for the current setups (three runs for Qwen4, two for Glimmer), stock card, one user, T=0. **Before** is what we showed last for each model: the [Vulkan + MTP setup](qwen4-35b-a3b-sc117/README.md) for Qwen4, first posted on 12 December, and our [HIP setup](muse-glimmer-1.5-30b/README.md#hip-with-q8_0-kv) for Glimmer from 19 and 20 December. Both were measured again on 22 December on the same tasks as the new setups, so these averages differ from the headline numbers we posted back then (254 tok/s for Qwen4, 135 on Python for Glimmer).

Code is seven tasks (Python, Rust, Java, JSON and a file edit), prose is three. Qwen4 answers without thinking, up to 400 tokens; Glimmer with low reasoning, up to 800, reasoning included. Answers differ between setups. Raw results: [Qwen4](qwen4-35b-a3b-sc117/citri/results/), [Glimmer](muse-glimmer-1.5-30b/citri/common-test.jsonl).

| Long context and waiting, before → now | Qwen4 35B | Muse Glimmer 1.5 30B |
|---|---:|---:|
| Decode with a long history, code and English | 227 → **255** tok/s at 440K | 61 → **94** tok/s at 119K |
| Reading a long prompt | 3,934 → **4,885** tok/s at 440K | 631 → **1,029** tok/s at 119K |
| First token, new 30K prompt | 7.3 → **6.6** s | 40.0 → **25.9** s |
| First token, next question on the same text | 1.37 → **0.55** s at 440K | **0.34** → 0.58 s at 30K |

One run per length. The reading rates and the first token of a new prompt are from 24 December, the Glimmer 119K rate from 26 December, the other two rows from 22 December, before the latest changes to both models. The 440K reading rates come from each engine's own timer, everything else from the same client. For Qwen4 the 30K row is 32.8K tokens, 2K of them cached in the old setup.
