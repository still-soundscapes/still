#!/bin/bash
# No Apple ID or signing is required for a simulator build.
set -euo pipefail
cd "$(dirname "$0")"
if [ ! -f Still.xcodeproj/project.pbxproj ]; then
    python3 generate_project.py
fi
mkdir -p build/simulator
xcodebuild -project Still.xcodeproj -scheme Still -configuration Debug \
    -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath build/simulator \
    CODE_SIGNING_ALLOWED=NO CODE_SIGN_ENTITLEMENTS="" STILL_APP_BUNDLE_IDENTIFIER=local.still.noise \
    build \
    > build/simulator/build.log 2>&1 || { tail -80 build/simulator/build.log; exit 1; }
echo 'iPhone simulator build succeeded.'
if [ "${1:-}" = '--build-only' ]; then exit 0; fi
device_id="${1:-}"
if [ -z "$device_id" ]; then
    xcrun simctl list devices available
    echo 'Run with an iPhone simulator UUID from the list above.'
    echo 'If the list is empty, install an iOS runtime in Xcode Settings > Components, then create an iPhone in Window > Devices and Simulators.'
    exit 0
fi
boot_state=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
devices = [d for group in json.load(sys.stdin)["devices"].values() for d in group]
device = next((d for d in devices if d["udid"] == sys.argv[1]), None)
if device is None:
    sys.exit("Selected simulator is unavailable.")
print(device["state"])
' "$device_id")
if [ "$boot_state" != 'Booted' ]; then xcrun simctl boot "$device_id"; fi
xcrun simctl bootstatus "$device_id" -b
open -a Simulator --args -CurrentDeviceUDID "$device_id"
xcrun simctl install "$device_id" build/simulator/Build/Products/Debug-iphonesimulator/Still.app
xcrun simctl launch "$device_id" local.still.noise
