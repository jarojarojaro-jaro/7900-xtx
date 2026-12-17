# Radeon RX 7900 XTX: fast local LLM setups

Setups we run and measure on one AMD Radeon RX 7900 XTX (24 GB, gfx1100, stock clocks). Every section has the exact build, the model files, a start script, our benchmark and raw numbers, so you can reproduce it.

| section | model | decode | context | engine |
|---|---|---:|---:|---|
| [qwen4-35b-a3b-sc117](qwen4-35b-a3b-sc117/) | Qwen4-35B-A3B SC117 uncensored, GSQ-RCO IQ3_XXS | **254.7 t/s** (2.3× stock llama.cpp) | 450 560 | AMD-XTX-Qwen4-Engine (Vulkan) + 18 patches |

Rules for every number here:
- Same card, factory clocks and power limit.
- Fixed benchmark (`qbench`).
- An optimization counts only if the output stays bit-identical (MD5) and no axis gets more than 3% slower.

Scripts and patches: MIT. Models and engines keep their own licenses (see each section).
