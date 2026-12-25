#!/bin/zsh
# Local helper: rebuild Leela release binary and install it into Leela.app.
set -euo pipefail
cd "$(dirname "$0")/.."

pkill -f "Leela" || true

swift build -c release

mkdir -p "Leela.app/Contents/MacOS"
cp .build/release/FMStatsApp "Leela.app/Contents/MacOS/Leela"
touch "Leela.app"
