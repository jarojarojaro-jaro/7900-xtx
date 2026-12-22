# Radeon RX 7900 XTX: fast local LLM setups

One stock **RX 7900 XTX · 24 GB · Linux**. Pick a model below. Each folder includes its own build, weight downloads, launcher and measurements. Run one at a time.

![Decode on code, now against our previous setups: Qwen4 35B +29%, Muse Glimmer 1.5 30B +66%](assets/speed.png)

| Average tok/s, before → now | Code | English prose | Reading a 30K prompt | Window |
|---|---:|---:|---:|---:|
| [Qwen4 35B](qwen4-35b-a3b-sc117/citri/) | 300 → **386** (+29%) | 215 → **234** (+9%) | 4,215 → **3,984** (−5%) | 450K |
| [Muse Glimmer 1.5 30B](muse-glimmer-1.5-30b/) | 114 → **190** (+66%) | 63 → **93** (+48%) | 758 → **1,106** (+46%) | 500K |

22 December 2026, stock card, one user, T=0. **Before** is what we showed last for each model: the [Vulkan + MTP setup](qwen4-35b-a3b-sc117/README.md) for Qwen4, first posted on 12 December, and our [HIP setup](muse-glimmer-1.5-30b/README.md#hip-with-q8_0-kv) for Glimmer from 19 and 20 December. Both were measured again today on the same tasks as the new setups, so these averages differ from the headline numbers we posted back then (254 tok/s for Qwen4, 135 on Python for Glimmer).

Code is seven tasks (Python, Rust, Java, JSON and a file edit), prose is three. Qwen4 answers without thinking, up to 400 tokens; Glimmer with low reasoning, up to 800, reasoning included. Answers differ between setups. Raw results: [Qwen4](qwen4-35b-a3b-sc117/citri/results/), [Glimmer](muse-glimmer-1.5-30b/citri/speed.jsonl). The image is [code](assets/speed.html) too.

| Long context and waiting, before → now | Qwen4 35B | Muse Glimmer 1.5 30B |
|---|---:|---:|
| Decode with a long history, code and English | 227 → **255** tok/s at 440K | 61 → **94** tok/s at 119K |
| Reading a long prompt | 3,934 → 3,962 tok/s at 440K | 631 → **914** tok/s at 119K |
| First token, new 30K prompt | **7.3** → 8.2 s | 40.0 → **27.5** s |
| First token, next question on the same text | 1.37 → **0.55** s at 440K | **0.34** → 0.58 s at 30K |

One run per length. The 440K reading rates come from each engine's own timer, everything else from the same client. For Qwen4 the 30K row is 32.8K tokens, 2K of them cached in the old setup.

**[Everything that made them faster](OPTIMIZATIONS.md)**: 18 changes, each with its own measured gain.

## [Qwen4 35B-A3B · SC117](qwen4-35b-a3b-sc117/)

Vulkan / RADV · GSQ-RCO IQ3_XXS · 450,560-token window with Q8_0 KV in under 20 GiB of VRAM. Two engines, same weights:

* **[DFlash2](qwen4-35b-a3b-sc117/citri/)**, for code and agents. **386 tok/s on code** and **234 on English prose**, up from 300 and 215. A **custom inference setup by enigmalabz**, built on Kazuho Oku's Citri.
* **[MTP](qwen4-35b-a3b-sc117/README.md)**, for other languages and long documents. **259.2 tok/s** across four short prompts (median, greedy) and **234.5 tok/s** at 440K depth.

[Compare them](qwen4-35b-a3b-sc117/citri/README.md) · [Raw results](qwen4-35b-a3b-sc117/citri/results/)

## [Muse Glimmer 1.5 30B](muse-glimmer-1.5-30b/)

Vulkan / RADV · Unsloth UD-Q4_K_XL · DFlash2 drafting · 500,000-token window. A **custom inference setup by enigmalabz**, built on Kazuho Oku's Citri.
Our HIP setup → now: **code 114 → 190, English prose 63 → 93, reading prompts 758 → 1,106 tok/s**.

[Build and run Glimmer](muse-glimmer-1.5-30b/) · [What we changed](muse-glimmer-1.5-30b/README.md#what-we-changed) · [Raw results](muse-glimmer-1.5-30b/citri/speed.jsonl)

## [Qwen3.8 27B](qwen3.8-27b/)

**Custom inference infrastructure by enigmalabz**, built on llama.cpp. ROCm / HIP · Unsloth UD-Q4_K_XL or OrcaRouter Uncensored Q4_K_M · MTP plus context copies · full 262,144-token window.
Four short prompts, median, greedy: **122.3 tok/s** (UD) and **126.3 tok/s** (Uncensored). In October our engine ran UD at **114.8 tok/s** where stock llama.cpp with MTP reached 60.1.

[Build and run Qwen3.8](qwen3.8-27b/README.md) · [What we changed](qwen3.8-27b/README.md#what-we-changed)

## [Inkling 2 Mini](inkling-2-mini/)

**Custom inference infrastructure by enigmalabz**, built on Project Maya. ROCm / HIP · AtomicChat Uncensored AD-Q4_K · DSpark drafts · 696,969-token window, tested up to 633,877 input tokens.
Four short prompts, median: **161.1 tok/s** greedy, **156.7 tok/s** at T=0.7. Rewriting a file from the prompt: **453.9 tok/s**.

[Build and run Inkling](inkling-2-mini/README.md) · [What we changed](inkling-2-mini/README.md#what-we-changed)

These are different workloads and timing methods, not a head-to-head ranking. Check the context limit in your client too. None of them requires overclocking or power tuning.

Scripts and patches: MIT. Models and engines keep their own licenses (see each section).
