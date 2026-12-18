#!/bin/bash
# build.sh — builds Diashow and places the app at a predictable path:
#   <project root>/build/Diashow.app
set -euo pipefail

# Resolve the directory this script lives in, so it works from anywhere.
cd "$(dirname "$0")"

# Clean previous build output.
rm -rf build

# Build into ./build as the derived-data path.
xcodebuild -project Diashow.xcodeproj -scheme Diashow -configuration Debug \
  -derivedDataPath "$(pwd)/build" build

# Copy the finished app to a simple, flat path.
cp -R build/Build/Products/Debug/Diashow.app build/Diashow.app

echo
echo "Built: $(pwd)/build/Diashow.app"