#!/bin/zsh
# Builds Leela: icon -> icns -> release binary -> bundle -> launch.
set -euo pipefail
cd "$(dirname "$0")/.."

echo "==> Stopping running app"
pkill -f "Leela" || true

echo "==> Generating LE app icon"
swift Scripts/make_icon.swift AppIcon.iconset

echo "==> Compiling AppIcon.icns"
mkdir -p "Leela.app/Contents/Resources"
iconutil -c icns AppIcon.iconset -o "Leela.app/Contents/Resources/AppIcon.icns"

echo "==> Building release binary"
swift build -c release

echo "==> Installing binary into bundle"
cp .build/release/FMStatsApp "Leela.app/Contents/MacOS/Leela"

echo "==> Refreshing Finder / LaunchServices metadata"
touch "Leela.app"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$PWD/Leela.app" || true

echo "==> Opening Leela.app"
open "Leela.app"

echo "==> Done"
