#!/usr/bin/env bash
# Build the app (Debug), install it on the justfile's simulator and launch it fresh.
# Arguments are passed to the app, e.g. `--uitesting-deeplink-video=<id>`.
set -euo pipefail

root="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
sim="$(just --justfile "$root/justfile" --evaluate sim)"
derived="$(just --justfile "$root/justfile" --evaluate derived)"
bundle=com.lacrowx.smarttube

just --justfile "$root/justfile" build-tvos
xcrun simctl boot "$sim" 2>/dev/null || true
xcrun simctl bootstatus "$sim" >/dev/null
xcrun simctl install "$sim" "$derived/Build/Products/Debug-appletvsimulator/SmartTube tvOS.app"
xcrun simctl terminate "$sim" "$bundle" 2>/dev/null || true
xcrun simctl launch "$sim" "$bundle" "$@"
