#!/usr/bin/env bash
# Builds SmartTube with separate data for each Apple TV user and installs it on an Apple TV.
# Usage: scripts/install-on-tv.sh <team-id> <app-id> <device-udid>   (udid: `xcrun devicectl list devices`)
# The app ID is one of your own, such as com.yourname.smarttube; the app is a new one to the Apple TV then.
# Needs a paid developer team; see SmartTubeApp/AppleTVUsers/AppleTVUsers.xcconfig.
set -euo pipefail

team=${1:?team ID missing}
app_id=${2:?app ID missing}
device=${3:?device UDID missing}
root=$(cd "$(dirname "$0")/.." && pwd)
derived=${SMARTTUBE_DERIVED_DATA:-$HOME/DevTemp/smarttube/derived-data/xcode}-device

xcodebuild build -workspace "$root/SmartTube.xcworkspace" -scheme "SmartTube tvOS" -configuration Release \
    -destination "platform=tvOS,id=$device" -derivedDataPath "$derived" \
    -xcconfig "$root/SmartTubeApp/AppleTVUsers/AppleTVUsers.xcconfig" \
    -allowProvisioningUpdates -allowProvisioningDeviceRegistration DEVELOPMENT_TEAM="$team" \
    APPLE_TV_USERS_APP_ID="$app_id" -quiet

app="$derived/Build/Products/Release-appletvos/SmartTube tvOS.app"
for bundle in "$app" "$app/PlugIns/TopShelf.appex"; do
    codesign -d --entitlements - --xml "$bundle" 2>/dev/null | grep -q runs-as-current-user || {
        echo "error: $bundle was signed without the User Management capability" >&2
        exit 1
    }
done
xcrun devicectl device install app --device "$device" "$app"
