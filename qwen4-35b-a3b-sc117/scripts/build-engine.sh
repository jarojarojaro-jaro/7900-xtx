#!/usr/bin/env bash
# Clone AMD-XTX-Qwen4-Engine at the base commit, apply our 20 patches and build the server.
# CPU only, no GPU needed. Requires: git, Rust (rustup), glslangValidator in PATH.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENGINE_DIR="${ENGINE_DIR:-$HOME/src/amd-xtx-qwen4}"
BASE=fdb3d1f6569fa1a7672a31ca0d95102bc33e95a7
JOBS="${JOBS:-$(nproc)}"

command -v glslangValidator >/dev/null || { echo "glslangValidator not found in PATH (see README, step 2)"; exit 1; }
command -v cargo >/dev/null || { echo "cargo not found (install rustup)"; exit 1; }

if [ ! -d "$ENGINE_DIR/.git" ]; then
  git clone https://github.com/Maggus407/AMD-XTX-Qwen4-Engine "$ENGINE_DIR"
fi
cd "$ENGINE_DIR"
if git rev-parse --verify -q sc117-s6 >/dev/null; then
  echo "branch sc117-s6 already exists in $ENGINE_DIR, skipping patch step"
  git checkout -q sc117-s6
else
  git checkout -q -b sc117-s6 "$BASE"
  git -c user.name="${GIT_NAME:-builder}" -c user.email="${GIT_EMAIL:-builder@localhost}" am -q "$HERE"/patches/*.patch
fi
git log --oneline -1

# rust-toolchain.toml pins a toolchain; rustup installs it on first use.
# We built with 1.91.1 (RUSTUP_TOOLCHAIN=1.91.1); set RUSTUP_TOOLCHAIN to override.
cargo build -j"$JOBS" --locked --release -p server --bin amd-engine-server \
  -p engine --example verify_sc117_kernels --example sc117_oracle_parity

ls -la target/release/amd-engine-server
echo "Built. Next: scripts/download-model.sh, then scripts/run.sh"
