#!/usr/bin/env bash
# Selects the runner's Xcode for CI and for release builds, so that releases are built with the
# Xcode CI tested: 27.3, or the newest one when the runner has no 27.3.
set -euo pipefail

# By exact name: the runner also has an Xcode_27.3_Release_Candidate.app.
xcode=/Applications/Xcode_27.3.app
if [ ! -d "$xcode" ]; then
    xcode=$(ls -d /Applications/Xcode_*.app | sort -V | tail -1)
    echo "::warning::Xcode 27.3 not found on the runner, using $xcode"
fi
sudo xcode-select -s "$xcode"
echo "Using $xcode"
xcodebuild -version
