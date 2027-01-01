# Spatial Signing & Verification

## Paid-Team Spatial Capabilities
Apple restricts **Personalized Spatial Audio** (`com.apple.developer.spatial-audio.profile-access`) and **Head Pose** (`com.apple.developer.coremotion.head-pose`) to paid Apple Developer Program teams. Generic `.auto` spatialization still runs without them.

### iOS / iPadOS (Xcode Automatic Signing)
Enable both capabilities on your App ID in the Apple Developer Portal, then build & verify:
```bash
bash run-device.sh DEVICE_ID TEAM_ID com.yourname.still --spatial-capabilities
```
`run-device.sh` regenerates `Still.xcodeproj` with `Still.entitlements`, embeds `StillWidgets.appex` (`com.yourname.still.widgets`), runs `Tests/check_spatial_signing.py` to fail closed if entitlements or profile certs mismatch, then installs and launches.

### macOS (Manual Provisioning Profile)
Create a **macOS App Development** profile for your App ID with both capabilities enabled, then build:
```bash
STILL_BUNDLE_ID=com.yourname.still \
STILL_SIGNING_IDENTITY="Apple Development: Your Name (TEAMID)" \
STILL_PROVISIONING_PROFILE="/path/to/Still_Mac_Spatial.provisionprofile" \
bash build.sh
```
*(Note: macOS's `security find-identity -v` requires Apple's **Worldwide Developer Relations – G3** intermediate certificate in your login keychain.)*

## Automated Verification Suites

### Silent Verification (Safe for CI & Headless Runs)
- **C++ v3 DSP, PRNG & Swift Lifecycle:** `bash test.sh` (null/range guards, determinism, block invariance, queue overflow, VeilV3 spectral slopes, cross-world A-weighted balance, oversized callbacks & ring boundaries, contention, transitions, pause reset, `AudioLifecycle`, and Python unit tests).
- **Build, Localization & Signing Contracts:** `python3 -m unittest discover -s Tests -p "test_*.py"`.
- **Swift Offline Audio & UI Snapshots (genuinely silent):**
  ```bash
  (
    set -eu
    mkdir -p .test-build
    clang++ -std=c++17 -O3 -pthread -I Sources/NoiseDSP/include -c Sources/NoiseDSP/NoiseDSP.cpp -o .test-build/NoiseDSP.o
    sources=(Sources/Still/SceneConfiguration.swift Sources/Still/PlaybackScheduler.swift Sources/Still/NowPlayingCoordinator.swift Sources/Still/SpatialAudioEngine.swift Sources/Still/AudioModel.swift)
    for suite in ProductBaseline FireLoudness SpatialConfiguration; do
      swiftc -D AUDIO_TESTING -parse-as-library -I Sources/NoiseDSP/include \
        "${sources[@]}" "Tests/$suite.swift" .test-build/NoiseDSP.o -lc++ -o ".test-build/$suite"
      ".test-build/$suite"
    done
    swiftc -D AUDIO_TESTING -parse-as-library -I Sources/NoiseDSP/include \
      "${sources[@]}" Sources/Still/SceneArtwork.swift Sources/Still/ContentView.swift Tests/ProductUI.swift \
      .test-build/NoiseDSP.o -lc++ -o .test-build/ProductUI
    .test-build/ProductUI .test-build/product-ui
  )
  ```
- **iOS Simulator Compile Check:** `bash run-simulator.sh --build-only`.

### Live Audio Tests
- `test-spatial.sh` and `test-spatial-media.sh` compile and run `SpatialMedia` and `SpatialSmoke`, which play live audio — lower device volume before running.
