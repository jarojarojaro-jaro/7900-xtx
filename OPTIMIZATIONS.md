# Everything that made these models faster

![+150% faster code on one RX 7900 XTX](assets/optimizations.png)

One list for Qwen4 35B and Muse Glimmer 1.5 30B on one stock RX 7900 XTX. **+150%** is Qwen4 writing code, average of seven tasks at T=0: 154.5 tok/s with our llama.cpp HIP setup of 11 December, 386.3 with the current one, same client, same card, both measured on 22 December. Glimmer went from 114.2 to 189.6 on the same tasks.

Each row was measured on its own, before and after that one change. The rows do not add up: they speed up different things, and some belong to an engine we have since replaced.

## Qwen4 35B-A3B

| What | How it works | Gain | Measured on | Where |
|---|---|---:|---|---|
| Half-precision reading, bigger batches | Prompt math in FP16, 2,048 tokens per batch | **+88%** | reading 128K tokens, 2,247 → 4,230 tok/s | [run.sh](qwen4-35b-a3b-sc117/scripts/run.sh) |
| Vulkan engine instead of HIP | An engine written for this model and card, ported to our weights | **+59%** | decode, T=0, 140.0 → 222.6 | [0002](qwen4-35b-a3b-sc117/patches/0002-Support-SC117-quants-IQ3_S-IQ3_XXS-IQ2_S-IQ2_XS-IQ2_.patch), [0003](qwen4-35b-a3b-sc117/patches/0003-Add-LDS-LUT-mvr_iq-routed-expert-kernels-untiered-VR.patch) |
| Drafting 7 tokens ahead | DFlash2 proposes up to 7 tokens, MTP up to 3 | **+29%** | code, T=0, 299.9 → 386.3 (Polish gets slower) | [citri](qwen4-35b-a3b-sc117/citri/) |
| One-pass block selection | A sample guesses the cutoff, one read collects candidates, their count proves the guess | **+13.5%** | reading 440K tokens, 126.1 → 111.1 s, same state checksums | [block-cutoff.patch](qwen4-35b-a3b-sc117/citri/block-cutoff.patch) |
| Drafting only what pays off | When sampling, one more draft token only if it is worth its time | **+12%** | decode, T=0.7, 279 → 313 | [sampled-window.patch](qwen4-35b-a3b-sc117/citri/sampled-window.patch) |
| Kernels reshaped for this model | Workgroup shapes for 4 columns, shared weight reads, wider mixer groups, mapped n-gram table | **+7%** | decode, T=0, 243.2 → 259.2 | [0016](qwen4-35b-a3b-sc117/patches/0016-Populate-n-gram-table-and-profile-4-columns.patch), [0019](qwen4-35b-a3b-sc117/patches/0019-S6-share-adjacent-IQ3_S-expert-reads-and-mix-8-posit.patch) |
| Copying straight from your file | Drafts are taken from matching text in the prompt | **+6%** | rewriting a file | [0015](qwen4-35b-a3b-sc117/patches/0015-Adaptive-MTP-and-bounded-hybrid-suffix.patch) |
| Expert steps merged into one pass | Gate, up and SwiGLU in one dispatch: 78 fewer per window | **+4%** | decode, T=0, 231.1 → 239.9 | [0012](qwen4-35b-a3b-sc117/patches/0012-Add-AMD_ENGINE_MVR_IQ_FUSED_GU-1-fused-MoE-gate-up-s.patch) |
| Embeddings moved to system RAM | The token table sits in RAM instead of VRAM | **−970 MiB** | peak VRAM, same answers and speed | [0020](qwen4-35b-a3b-sc117/patches/0020-Add-AMD_ENGINE_EMBED_HOST-1-token-embeddings-in-host.patch) |

## Muse Glimmer 1.5 30B

| What | How it works | Gain | Measured on | Where |
|---|---|---:|---|---|
| Vulkan engine instead of HIP | A Vulkan engine for this model, with our memory plan | **+56%** | code, T=0, 114.2 → 178.4 | [citri](muse-glimmer-1.5-30b/citri/) |
| Reading the 8-bit cache directly | Verification unpacks Q8_0 keys and values inside the matrix tile instead of converting the whole history first, plus a cheaper mask (HIP) | **+18%** | decode with 496K tokens in context | [long-context.patch](muse-glimmer-1.5-30b/long-context.patch) |
| Leaner memory plan, 2× batches | No buffers for steps the engine already fuses, so 512-token batches fit | **+15%** | reading 21K tokens, 808 → 931 tok/s | [citri](muse-glimmer-1.5-30b/citri/) |
| Attention split by prompt, not window | 16 parts of the filled history instead of 62 of the whole window | **+10.5%** | reading 64K tokens, 955 → 1,055 tok/s | [speed.patch](muse-glimmer-1.5-30b/citri/speed.patch) |
| Batches doubled again | 512 → 1,024 tokens | **+8%** | reading, 928 → 1,001 tok/s | [speed.patch](muse-glimmer-1.5-30b/citri/speed.patch) |
| Drafting up to 15 tokens ahead | The length follows what recent text accepted | **+8%** | code, T=0.7, three seeds, 173 → 187 | [speed.patch](muse-glimmer-1.5-30b/citri/speed.patch) |
| 24-bit integer math | A cheaper multiply where the numbers fit in 24 bits (HIP) | **+3%** | decode, three tasks | [long-context.patch](muse-glimmer-1.5-30b/long-context.patch) |
| No padding on short prompts | Remainders run at 16 to 512 tokens instead of a full batch | **−33% wait** | first word in a short chat, 0.55 → 0.37 s | [speed.patch](muse-glimmer-1.5-30b/citri/speed.patch) |
| Chat history kept in RAM | A side question or an edit no longer discards the original | **54 → 1.9 s** | first word back in a 97K-token chat | [live-fork.patch](muse-glimmer-1.5-30b/citri/live-fork.patch) |

The engines are not written from scratch: each folder names the project it builds on and its license.
