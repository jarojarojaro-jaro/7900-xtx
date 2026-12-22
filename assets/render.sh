#!/usr/bin/env bash
# speed.html -> speed.png, 3200x1800
set -euo pipefail
cd "$(dirname "$0")"
"${CHROME:-google-chrome}" --headless --disable-gpu --hide-scrollbars --force-device-scale-factor=2 --window-size=1600,900 \
  --virtual-time-budget=3000 --screenshot="$PWD/speed.png" "file://$PWD/speed.html"
