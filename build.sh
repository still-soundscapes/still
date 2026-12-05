#!/bin/bash
set -eu
cd "$(dirname "$0")"
bundle_id="${STILL_BUNDLE_ID:-local.still.noise}"
if [ -n "${STILL_SIGNING_IDENTITY:-}${STILL_PROVISIONING_PROFILE:-}" ]; then
    : "${STILL_SIGNING_IDENTITY:?Set STILL_SIGNING_IDENTITY for an authorized spatial build}"
    : "${STILL_PROVISIONING_PROFILE:?Set STILL_PROVISIONING_PROFILE to a matching Mac spatial profile}"
    signing_dir=$(mktemp -d "${TMPDIR:-/tmp}/still-signing.XXXXXX")
    trap 'rm -f "$signing_dir/entitlements.plist"; rmdir "$signing_dir"' EXIT
    python3 Tests/check_spatial_signing.py --profile "$STILL_PROVISIONING_PROFILE" \
        --identity "$STILL_SIGNING_IDENTITY" --bundle-id "$bundle_id" \
        --write-entitlements "$signing_dir/entitlements.plist"
fi
build_root="$HOME/Library/Developer/Projects/Still"
scratch="$build_root/Build/Intermediates.noindex"
app="$build_root/Build/Products/Release/Still.app"
export CLANG_MODULE_CACHE_PATH="$build_root/Cache/clang"
export SWIFT_MODULECACHE_PATH="$CLANG_MODULE_CACHE_PATH"
mkdir -p "$CLANG_MODULE_CACHE_PATH" "$build_root/Cache/swiftpm"
swift build -c release --build-system native --scratch-path "$scratch" --cache-path "$build_root/Cache/swiftpm" --disable-sandbox
mkdir -p "$app/Contents/MacOS"
cp "$scratch/release/Still" "$app/Contents/MacOS/Still"
cp macOS-Info.plist "$app/Contents/Info.plist"
if [ "$bundle_id" != "local.still.noise" ]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $bundle_id" "$app/Contents/Info.plist"
fi
rm -rf "$app/Contents/Resources/ThirdPartyLicenses"
mkdir -p "$app/Contents/Resources"
cp PrivacyInfo.xcprivacy "$app/Contents/Resources/PrivacyInfo.xcprivacy"
if [ -f Resources/AppIcon.icns ]; then
    cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
fi
xattr -cr "$app"
if [ -n "${STILL_SIGNING_IDENTITY:-}" ]; then
    cp "$STILL_PROVISIONING_PROFILE" "$app/Contents/embedded.provisionprofile"
    codesign --force --sign "$STILL_SIGNING_IDENTITY" --entitlements "$signing_dir/entitlements.plist" "$app"
    python3 Tests/check_spatial_signing.py "$app"
else
    rm -f "$app/Contents/embedded.provisionprofile"
    codesign --force --sign - "$app"
    python3 Tests/check_spatial_signing.py "$app" --basic
fi
printf 'Built: %s\n' "$app"
