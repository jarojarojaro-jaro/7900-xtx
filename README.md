# Radeon RX 7900 XTX: fast local LLM setups

One stock **RX 7900 XTX · 24 GB · Linux**. Pick a model below. Each folder includes its own build, weight downloads, launcher and measurements. Run one at a time.

## [Qwen4 35B-A3B · SC117](qwen4-35b-a3b-sc117/)

Vulkan / RADV · GSQ-RCO IQ3_XXS · adaptive MTP · 450,560-token window.
The published S5 recipe measured **254.7 tok/s** across four short prompts (median, greedy) and **231.7 tok/s** at 440K depth.

[Build and run Qwen](qwen4-35b-a3b-sc117/README.md) · [Raw results](qwen4-35b-a3b-sc117/results/)

## [Muse Glimmer 1.5 30B](muse-glimmer-1.5-30b/)

llama.cpp / ROCm HIP · Unsloth UD-Q4_K_XL · linear DFlash2 · Q8_0 KV · 500,000-token window.
**18.9% faster visible decode at 499,712 input tokens:** 41.09 → 48.86 tok/s on the same Python prompt, with matching output IDs. Peak VRAM **20,896 MiB**. This is a warm continuation with 495,616 cached tokens and 4,096 new ones, not a cold prefill rate.

[Build and run Glimmer](muse-glimmer-1.5-30b/README.md) · [Long-context results](muse-glimmer-1.5-30b/README.md#long-context-results) · [Raw A/B](muse-glimmer-1.5-30b/long-context.jsonl)

These are different workloads and timing methods, not a head-to-head ranking. Check the context limit in your client too. Neither setup requires overclocking or power tuning.

Scripts and patches: MIT. Models and engines keep their own licenses (see each section).
