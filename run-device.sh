#!/bin/bash
# Build, install and launch on an explicitly selected physical iPhone/iPad.
set -euo pipefail
cd "$(dirname "$0")"
if [ "$#" -eq 0 ]; then
    xcrun devicectl list devices --timeout 30
    echo 'Usage: bash run-device.sh DEVICE_ID TEAM_ID UNIQUE_BUNDLE_ID [--spatial-capabilities]'
    echo 'If your phone is missing, unlock it, trust this Mac and enable Developer Mode.'
    exit 0
fi
if [ "$#" -ne 3 ] && { [ "$#" -ne 4 ] || [ "$4" != '--spatial-capabilities' ]; }; then
    echo 'Expected DEVICE_ID TEAM_ID UNIQUE_BUNDLE_ID [--spatial-capabilities].' >&2
    exit 2
fi
device_id="$1"
team_id="$2"
bundle_id="$3"
if [ "${4:-}" = '--spatial-capabilities' ]; then
    python3 generate_project.py --spatial-capabilities
else
    python3 generate_project.py
fi
mkdir -p build/device
xcodebuild -project Still.xcodeproj -scheme Still -configuration Release \
    -destination "id=$device_id" -derivedDataPath build/device \
    -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
    "DEVELOPMENT_TEAM=$team_id" "STILL_APP_BUNDLE_IDENTIFIER=$bundle_id" \
    build 2>&1 | tee build/device/build.log
if [ "${4:-}" = '--spatial-capabilities' ]; then
    python3 Tests/check_spatial_signing.py build/device/Build/Products/Release-iphoneos/Still.app
else
    python3 Tests/check_spatial_signing.py build/device/Build/Products/Release-iphoneos/Still.app --basic
fi
xcrun devicectl device install app --device "$device_id" \
    build/device/Build/Products/Release-iphoneos/Still.app --timeout 120
xcrun devicectl device process launch --device "$device_id" "$bundle_id" --timeout 30
