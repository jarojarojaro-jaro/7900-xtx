# Radeon RX 7900 XTX: fast local LLM setups

One stock **RX 7900 XTX · 24 GB · Linux**. Pick a model below. Each folder includes its own build, weight downloads, launcher and measurements. Run one at a time.

## [Qwen4 35B-A3B · SC117](qwen4-35b-a3b-sc117/)

Vulkan / RADV · GSQ-RCO IQ3_XXS · adaptive MTP · 450,560-token window.
The published S5 recipe measured **254.7 tok/s** across four short prompts (median, greedy) and **231.7 tok/s** at 440K depth.

[Build and run Qwen](qwen4-35b-a3b-sc117/README.md) · [Raw results](qwen4-35b-a3b-sc117/results/)

## [Muse Glimmer 1.5 30B](muse-glimmer-1.5-30b/)

Citri / Vulkan · Unsloth UD-Q4_K_XL · DFlash2 · mixed 16/4-bit KV · 500,000-token window.
**88.71 → 118.50 visible tok/s (+33.6%)** including prompt processing and reasoning across three complete, short English tasks. Python visible decode alone: **134.92 → 196.46 tok/s**. Same GGUFs, different KV and outputs. The previous HIP / Q8_0 setup remains available.

[Build and run Glimmer](muse-glimmer-1.5-30b/) · [English results](muse-glimmer-1.5-30b/README.md#english-chat-results) · [Raw comparison](muse-glimmer-1.5-30b/citri/launchers.jsonl)

These are different workloads and timing methods, not a head-to-head ranking. Check the context limit in your client too. Neither setup requires overclocking or power tuning.

Scripts and patches: MIT. Models and engines keep their own licenses (see each section).
