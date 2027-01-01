#!/bin/bash
# No Apple ID or signing is required for a simulator build.
set -euo pipefail
cd "$(dirname "$0")"
python3 - <<'PY'
import json, pathlib, plistlib, subprocess, sys

pbx = pathlib.Path("Still.xcodeproj/project.pbxproj")
args = [sys.executable, "generate_project.py"]
if pbx.is_file():
    raw = subprocess.check_output(["plutil", "-convert", "json", "-o", "-", str(pbx)])
    objs = json.loads(raw)["objects"]
    proj = next((o for o in objs.values() if o.get("isa") == "PBXProject"), None)
    if proj:
        pconfs = objs[proj["buildConfigurationList"]]["buildConfigurations"]
        bundle_id = objs[pconfs[0]]["buildSettings"].get("STILL_APP_BUNDLE_IDENTIFIER")
        if bundle_id:
            args.extend(["--bundle-id", bundle_id])
    target = next((o for o in objs.values() if o.get("isa") == "PBXNativeTarget" and o.get("name") == "Still"), None)
    if target:
        tconfs = objs[target["buildConfigurationList"]]["buildConfigurations"]
        tsettings = objs[tconfs[0]]["buildSettings"]
        if "STILL_SPATIAL_CAPABILITIES" in str(tsettings.get("SWIFT_ACTIVE_COMPILATION_CONDITIONS", "")):
            args.append("--spatial-capabilities")
        team_id = tsettings.get("DEVELOPMENT_TEAM")
        if team_id:
            args.extend(["--team-id", team_id])
        plist_path = pathlib.Path("macOS-Info.plist")
        proj_build = tsettings.get("CURRENT_PROJECT_VERSION")
        if proj_build and plist_path.is_file():
            with plist_path.open("rb") as f:
                plist_build = str(plistlib.load(f).get("CFBundleVersion", ""))
            # Preserve an explicit --build-number override unless macOS-Info.plist was bumped more recently.
            if str(proj_build) != plist_build and plist_path.stat().st_mtime <= pbx.stat().st_mtime:
                args.extend(["--build-number", str(proj_build)])
subprocess.check_call(args)
PY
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
