#!/usr/bin/env bash
# usage: render.sh [speed|optimizations]     NAME.html -> NAME.png, 3200x1800
set -euo pipefail
cd "$(dirname "$0")"
name=${1:-speed}
"${CHROME:-google-chrome}" --headless --disable-gpu --hide-scrollbars --force-device-scale-factor=2 --window-size=1600,900 \
  --virtual-time-budget=3000 --screenshot="$PWD/$name.png" "file://$PWD/$name.html"
