# Radeon RX 7900 XTX: fast local LLM setups

One stock **RX 7900 XTX · 24 GB · Linux**. Pick a model below. Each folder includes its own build, weight downloads, launcher and measurements. Run one at a time.

| Average tok/s | Code | English prose | Reading a 30K prompt | Window |
|---|---:|---:|---:|---:|
| [Qwen4 35B](qwen4-35b-a3b-sc117/citri/) | **386** | **234** | **3,983** | 450K |
| [Muse Glimmer 1.5 30B](muse-glimmer-1.5-30b/) | **190** | **93** | **1,106** | 500K |

Same tasks for both, T=0, 22 December 2026. Qwen4 answers without thinking, up to 400 tokens; Glimmer with low reasoning, up to 800. Details in each folder.

## [Qwen4 35B-A3B · SC117](qwen4-35b-a3b-sc117/)

Vulkan / RADV · GSQ-RCO IQ3_XXS · 450,560-token window with Q8_0 KV in under 20 GiB of VRAM. Two engines, same weights:

* **[DFlash2](qwen4-35b-a3b-sc117/citri/)**, for code and agents. **Python 337, JSON 466, file edits 572 tok/s** at T=0, and nearly the same with sampling. A **custom inference setup by enigmalabz**, built on Kazuho Oku's Citri.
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
