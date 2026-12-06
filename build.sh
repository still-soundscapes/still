#!/bin/bash
set -eu
cd "$(dirname "$0")"
bundle_id="${STILL_BUNDLE_ID:-local.still.noise}"
signing_dir=""
staging=""
cleanup() {
    if [ -n "$staging" ]; then
        rm -rf "$staging"
    fi
    if [ -n "$signing_dir" ]; then
        rm -f "$signing_dir/entitlements.plist"
        rmdir "$signing_dir" 2>/dev/null || true
    fi
}
trap cleanup EXIT
if [ -n "${STILL_SIGNING_IDENTITY:-}${STILL_PROVISIONING_PROFILE:-}" ]; then
    : "${STILL_SIGNING_IDENTITY:?Set STILL_SIGNING_IDENTITY for an authorized spatial build}"
    : "${STILL_PROVISIONING_PROFILE:?Set STILL_PROVISIONING_PROFILE to a matching Mac spatial profile}"
    signing_dir=$(mktemp -d "${TMPDIR:-/tmp}/still-signing.XXXXXX")
    python3 Tests/check_spatial_signing.py --profile "$STILL_PROVISIONING_PROFILE" \
        --identity "$STILL_SIGNING_IDENTITY" --bundle-id "$bundle_id" \
        --write-entitlements "$signing_dir/entitlements.plist"
fi
build_root="$HOME/Library/Developer/Projects/Still"
scratch="$build_root/Build/Intermediates.noindex"
app="$build_root/Build/Products/Release/Still.app"
staging="$app.staging"
export CLANG_MODULE_CACHE_PATH="$build_root/Cache/clang"
export SWIFT_MODULECACHE_PATH="$CLANG_MODULE_CACHE_PATH"
mkdir -p "$CLANG_MODULE_CACHE_PATH" "$build_root/Cache/swiftpm"
swift build -c release --build-system native --scratch-path "$scratch" --cache-path "$build_root/Cache/swiftpm" --disable-sandbox
rm -rf "$staging"
mkdir -p "$staging/Contents/MacOS" "$staging/Contents/Resources"
cp "$scratch/release/Still" "$staging/Contents/MacOS/Still"
cp macOS-Info.plist "$staging/Contents/Info.plist"
if [ "$bundle_id" != "local.still.noise" ]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $bundle_id" "$staging/Contents/Info.plist"
fi
cp PrivacyInfo.xcprivacy "$staging/Contents/Resources/PrivacyInfo.xcprivacy"
if [ -f Resources/AppIcon.icns ]; then
    cp Resources/AppIcon.icns "$staging/Contents/Resources/AppIcon.icns"
fi
if [ -n "${STILL_SIGNING_IDENTITY:-}" ]; then
    cp "$STILL_PROVISIONING_PROFILE" "$staging/Contents/embedded.provisionprofile"
fi
xattr -cr "$staging"
if [ -n "${STILL_SIGNING_IDENTITY:-}" ]; then
    codesign --force --sign "$STILL_SIGNING_IDENTITY" --entitlements "$signing_dir/entitlements.plist" "$staging"
    python3 Tests/check_spatial_signing.py "$staging"
else
    codesign --force --sign - "$staging"
    python3 Tests/check_spatial_signing.py "$staging" --basic
fi
backup="$app.previous"
rm -rf "$backup"
if [ -e "$app" ]; then
    mv "$app" "$backup"
fi
if mv "$staging" "$app"; then
    rm -rf "$backup"
else
    if [ -e "$backup" ] && [ ! -e "$app" ]; then
        mv "$backup" "$app"
    fi
    exit 1
fi
printf 'Built: %s\n' "$app"
