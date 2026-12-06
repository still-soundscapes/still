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
- **C++ DSP & PRNG:** `bash test.sh` (determinism, block invariance, spectral slope accuracy, A-weighted loudness matching, Poisson drift, queue overflow, timer silence).
- **Build & Signing Contracts:** `python3 -m unittest discover -s Tests -p "test_*.py"`.
- **Swift Offline Audio & UI Snapshots:**
  ```bash
  bash build.sh
  root="$HOME/Library/Developer/Projects/Still"
  # ProductBaseline, FireLoudness, SpatialConfiguration, SpatialRendering, ProductUI
  ```
- **iOS Simulator Compile Check:** `bash run-simulator.sh --build-only`.

### Live Listening & Blinded Spatial Perception
- `Tests/spatial_perception.py` prepares and runs a single-blind headphone test comparing continuous noise, ramped bursts, and dry speech through the production spatial graph (see [`SPATIAL-PERCEPTION.md`](SPATIAL-PERCEPTION.md)).
- `test-spatial.sh` and `test-spatial-media.sh` play live audio — lower device volume before running.
