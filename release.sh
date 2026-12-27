#!/bin/bash
# release.sh — builds a universal Release build and zips it for distribution:
#   <project root>/build/Diashow-<version>-universal.zip
#
# Before releasing, bump MARKETING_VERSION in project.pbxproj (Debug and
# Release) to match the release tag — both the zip name and the in-app
# update check derive from it.
# Upload the zip as an asset of a GitHub Release (not into the git history).
# NOTE: with a free Personal Team the app is only signed for local use —
# visitors will hit Gatekeeper. For a downloadable build, switch to a
# Developer ID Application certificate and notarize (see README).
set -euo pipefail

# Resolve the directory this script lives in, so it works from anywhere.
cd "$(dirname "$0")"

VERSION="$(grep -m1 'MARKETING_VERSION' Diashow.xcodeproj/project.pbxproj | sed 's/.*= \([0-9.]*\);.*/\1/')"
echo "Building Diashow $VERSION (Release, universal)..."

xcodebuild -project Diashow.xcodeproj -scheme Diashow -configuration Release \
  -arch arm64 -arch x86_64 \
  -derivedDataPath "$(pwd)/build" build

APP="build/Build/Products/Release/Diashow.app"
ZIP="build/Diashow-${VERSION}-universal.zip"

ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

echo
echo "Built: $(pwd)/$APP"
echo "Zipped: $(pwd)/$ZIP"
shasum -a 256 "$ZIP"
