#!/usr/bin/env bash
# Builds the Debug app and runs it in the foreground, so its logs show here and Ctrl-C quits it.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
app="$root/.build/Build/Products/Debug/Typewright.app"

signing=()
if [[ -n ${APPLE_TEAM_ID:-} ]]; then
  signing=("DEVELOPMENT_TEAM=$APPLE_TEAM_ID" CODE_SIGN_STYLE=Automatic "CODE_SIGN_IDENTITY=Apple Development" -allowProvisioningUpdates -allowProvisioningDeviceRegistration)
fi
xcodebuild -project "$root/macApp/Typewright.xcodeproj" -scheme Typewright -configuration Debug \
  -derivedDataPath "$root/.build" ${signing[@]+"${signing[@]}"} -quiet build

# One dev instance at a time; an installed release keeps running.
pkill -f "$app/Contents/MacOS/Typewright" && sleep 1 || true
# Launched directly, so set what Info.plist's LSEnvironment sets for Finder launches.
MallocSpaceEfficient=1 exec "$app/Contents/MacOS/Typewright"
