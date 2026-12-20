# Radeon RX 7900 XTX: fast local LLM setups

One stock **RX 7900 XTX · 24 GB · Linux**. Pick a model below. Each folder includes its own build, weight downloads, launcher and measurements. Run one at a time.

## [Qwen4 35B-A3B · SC117](qwen4-35b-a3b-sc117/)

Vulkan / RADV · GSQ-RCO IQ3_XXS · adaptive MTP · 450,560-token window.
The published S5 recipe measured **254.7 tok/s** across four short prompts (median, greedy) and **231.7 tok/s** at 440K depth.

[Build and run Qwen](qwen4-35b-a3b-sc117/README.md) · [Raw results](qwen4-35b-a3b-sc117/results/)

## [Muse Glimmer 1.5 30B](muse-glimmer-1.5-30b/)

**Custom inference infrastructure by enigmalabz**, built on [Kazuho Oku’s Citri](https://github.com/kazuho/citri-museglimmer15-rx7900xtx). Our patches and serving configuration fit batch 512 and a 500,000-token window on one 24 GB card with Unsloth UD-Q4_K_XL and DFlash2.

**HIP → our Citri setup: 88.71 → 118.50 visible tok/s (+33.6%)** including prefill and reasoning across three short English tasks. Same GGUFs, different KV and outputs. [What we changed](muse-glimmer-1.5-30b/README.md#our-custom-inference-infrastructure)

[Build and run Glimmer](muse-glimmer-1.5-30b/) · [English results](muse-glimmer-1.5-30b/README.md#english-chat-results) · [Raw comparison](muse-glimmer-1.5-30b/citri/launchers.jsonl)

These are different workloads and timing methods, not a head-to-head ranking. Check the context limit in your client too. Neither setup requires overclocking or power tuning.

Scripts and patches: MIT. Models and engines keep their own licenses (see each section).
