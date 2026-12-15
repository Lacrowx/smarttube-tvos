#!/usr/bin/env bash
# Selects the runner's Xcode for CI and for release builds, so that releases are built with the
# Xcode CI tested: 26.6, or the newest one when the runner has no 26.6.
set -euo pipefail

xcode=$(ls -d /Applications/Xcode_26.6*.app 2> /dev/null | sort -V | tail -1 || true)
if [ -z "$xcode" ]; then
    xcode=$(ls -d /Applications/Xcode_*.app | sort -V | tail -1)
    echo "::warning::Xcode 26.6 not found on the runner, using $xcode"
fi
sudo xcode-select -s "$xcode"
echo "Using $xcode"
xcodebuild -version
