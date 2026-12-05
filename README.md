# Still

A native SwiftUI 3D procedural-noisescape prototype. Choose **Veil**, **Cabin**, **Ember**, **Canopy**, or **Undertow**, shape the sound with two simple sliders, and press Play. Each noisescape runs 100% procedurally across twelve Apple spatial-audio point sources with independent 3D regions, A-weighted loudness balancing, Poisson spectral drift, and continuous spatial motion. No accounts, runtime downloads, or audio recordings are used in active playback. Earlier SDT and sampled-Fire generators remain available to standalone C++ diagnostics.

- **Veil**: Dissolving 3D noise — low velvet bed breathing below, mid pink ring orbiting around, and airy canopy gliding over the top with Poisson spectral drift. Tune with **Shade** (*Deep · Bright*) and **Drift** (*Still · Swirl*).
- **Cabin**: Sheltered wooden interior surrounded by soft muffled rain on the roof overhead and distant weather outside the walls. Tune with **Weather** (*Calm · Rain*) and **Room** (*Open · Cozy*).
- **Ember**: Pure rich moving 3D hearth glow with organic thermal convection and capped warm ceiling (no discrete crackles). Tune with **Flicker** (*Steady · Lively*) and **Warmth** (*Muffled · Warm*).
- **Canopy**: Abstract 3D wind through trees with counter-rotating ground breeze, irregular gusts, and an overhead rustling leaf canopy. Tune with **Breeze** (*Calm · Gusty*) and **Leaves** (*Hushed · Airy*).
- **Undertow**: Abstract slow 3D ocean swells with time-delayed mist receding past your ears. Tune with **Swell** (*Calm · Rolling*) and **Spray** (*Deep · Mist*).
- Veil, paused, is the fresh-install default. Scene, per-scene slider positions, and sleep timer save automatically in `still.scenes.v2`; launch never autoplays.
- Use device volume and start low.

`still.scenes.v2` copies only a supported timer duration from older settings (`still.scenes.v1`, `still.product.v1`, `still.settings`) while leaving legacy blobs untouched byte-for-byte. Diagnostics remain standalone tests.

These are listening prototypes, not calibrated environmental simulations. Recognizability, balance and front/surround perception still need headphone listening; automated checks do not establish realism or health benefits.

## Run on this Mac

From this folder:

```bash
bash build.sh
open "$HOME/Library/Developer/Projects/Still/Build/Products/Release/Still.app"
```

Or run `python3 main.py`; the launcher builds and verifies the native app if needed.
Quit any running Still instance before switching to the newly built copy.
macOS 14+ and Xcode command-line tools are required. `Package.swift` is the desktop
source of truth; the Python launcher supports Craft Anything's entrypoint detection.

Mac build products live under `~/Library/Developer/Projects/Still/`: the app in
`Build/Products/Release/`, SwiftPM intermediates in `Build/Intermediates.noindex/`,
and compiler/package caches in `Cache/`. This keeps signed bundles outside managed
Documents folders that can reattach Finder metadata. The build cleans generated
bundle attributes before signing and fails if strict signature validation fails;
it does not weaken verification. See [Apple's metadata guidance](https://developer.apple.com/library/archive/qa/qa1940/_index.html).

Existing `build/Still.app`, `build/Still`, `.build` and `.cache` are left untouched;
the Mac build and launcher no longer use them. Source, saved diagnostic results,
and iOS device/simulator build paths are not relocated.

For a window capture: `python3 main.py --screenshot shots/now.png`. It opens the real app, lets about120 display intervals elapse, saves a PNG of its view, and exits. A logged-in graphical desktop is required. The capture's `launch.log` is saved beside the external app bundle. It does not substitute a generated mockup for a screenshot.

Run standalone PRNG, spectral, stability and timer tests with `bash test.sh`. Tests use their own FFT, no Python numerical packages. Historical baseline results remain in `docs/test-results.txt`. `CMakeLists.txt` also builds the core/tests with C11 and C++17 compilers. CMake is optional for the Mac build.

## Install on your iPhone or iPad with a free Apple ID

For a connected physical device, run `bash run-device.sh` to list devices visible to Xcode. Once your Apple ID is configured in Xcode, `bash run-device.sh DEVICE_ID TEAM_ID UNIQUE_BUNDLE_ID` builds a signed Release app, installs it on that device and launches it. Use the identifier from the device list, your Personal Team ID and your own bundle identifier. Signing settings are supplied at build time, so regenerating the project does not require editing the generator. The command checks the signed app and embedded profile before installation, and stops on failure. Its build log is saved under `build/device/build.log`. The default build omits restricted spatial entitlements: ordinary positioned/moving audio works without paid membership, but personalized-profile access and automatic listener head tracking do not.



1. Run `python3 generate_project.py` in this folder. It deterministically generates `Still.xcodeproj` from the source specification. No XcodeGen or other package installation is needed. Open that project in Xcode. Do not hand-edit its project file; regenerate from the script after structural changes.
2. In Xcode Settings → Accounts, add your Apple ID. Connect your unlocked iPhone by cable and accept Trust on both devices if asked. Enable Developer Mode under iPhone Settings → Privacy & Security when Xcode prompts; follow its restart/confirmation steps.
3. Select the Still project, then the Still target. Under Signing & Capabilities, enable Automatically manage signing and select your Personal Team. Change the bundle identifier to a unique value such as `com.yourname.still`. These signing choices are personal; if you regenerate, reselect them, or put your bundle ID/team into the generator's settings locally. No paid enrollment is required for this personal build.
4. Verify Background Modes → Audio, AirPlay, and Picture in Picture is enabled. The generated project declares Background Modes and includes `audio` in UIBackgroundModes. If Xcode does not show it, use + Capability → Background Modes and check Audio. No microphone permission or audio recording capability is needed.
5. Select your connected iPhone as the run destination and the Still scheme, then press Run. Let Xcode prepare the device and finish signing. If the phone asks to trust the developer, follow Settings → General → VPN & Device Management for your developer identity, then launch again. Exact labels can vary by OS version.
6. Start at low device volume. Press Play, lock the screen, and verify lock-screen controls and continued sound. Run the device checklist before relying on it overnight. App volume cannot guarantee hearing-safe acoustic output.
7. Personal Team provisioning profiles expire after7 days. Reconnect and rebuild/install from Xcode to refresh the app before expiry. Keep the same bundle ID to retain settings. Free accounts also have limits on registered devices and app IDs; use Xcode's actual account messages for your current limits.

## Try the iPhone simulator with headphones

Run `bash run-simulator.sh` to build without signing and list available simulators, then `bash run-simulator.sh SIMULATOR_UUID` to install and launch. Use `--build-only` to compile without launching. If no devices appear, install an iOS runtime in Xcode Settings → Components and create an iPhone in Window → Devices and Simulators.

Connect headphones to the Mac and select them in Simulator’s Audio Output menu. The simulator uses the same automatic object renderer, not a custom multichannel media bed. Head tracking is never requested in the simulator; its output classification is not proof of physical-device behavior. A physical iPhone is still needed to verify route changes, background playback and headphone listening on that device.

Simulator launch and listening remain unverified. Build logs are saved in `build/simulator/build.log`.

## Spatial output

One graph serves Mac and iOS: independent mono point sources →
`AVAudioEnvironmentNode` → main mixer → system output. Both environment output
and source rendering algorithm use `.auto` during live playback. Apple chooses
rendering for the route; no custom 7.1/10-channel media transport or second renderer
is used. The current scene-to-mixer connection remains stereo, not a multichannel
speaker-layout implementation. Wired output classification has platform limits:
Apple defaults an unidentified wired route to headphones.

Spatial rendering is always used underneath the product controls. The system
Spatial Audio badge is not an acceptance test for this graph. Mac output-device
changes pause playback regardless of device name; press Play to continue on the
new route. iOS pauses when its old output becomes unavailable. Hardware changes
rebuild the graph while preserving remaining timer duration. The full physical
handoff/interruption matrix still needs device testing.

`Sources/Still/SceneConfiguration.swift` defines bounded rectilinear, cylindrical
and spherical regions. Each layer uses four point emitters, normalized for
independent noise or coherent tones. Geometry changes ease positions; scene
changes fade generator state without resetting playback or the sleep timer.
Playback is dry, with no room-reflection simulation. Perceived distance and
externalization remain listener-dependent.

### Optional authorized spatial capabilities

Apple's [macOS](https://developer.apple.com/help/account/reference/supported-capabilities-macos)
and [iOS](https://developer.apple.com/help/account/reference/supported-capabilities-ios)
capability matrices exclude **Head Pose** and **Spatial Audio Profile** from free
Personal Team provisioning. Generic automatic rendering does not require these
capabilities. Keep any saved personal profile; no deletion, extraction or app-side
profile selection is needed.

For a paid-team iOS build, use `python3 generate_project.py --spatial-capabilities`
and select the matching team in Xcode, or run
`bash run-device.sh DEVICE_ID TEAM_ID UNIQUE_BUNDLE_ID --spatial-capabilities`.
The latter provisions, builds, checks, installs and launches on that named device.
This opt-in pairs `Still.entitlements` with the tracking-request compile condition.
Running the generator without the flag returns to the free configuration.

For an authorized Mac build, set `STILL_SIGNING_IDENTITY` to an exact valid
identity name or SHA-1 and `STILL_PROVISIONING_PROFILE` to a matching Mac profile,
then run `bash build.sh`. Preflight checks validity, platform, app/team, both grants
and signing-certificate membership before rebuilding. The signed bundle is checked
again. With neither variable set, the build is ad-hoc without restricted
entitlements; a half-configured request fails rather than silently falling back.
`main.py` rechecks cached basic signatures; explicit signing inputs trigger a build
to revalidate changes. It does not silently reuse a prior signing configuration.

On supported OS versions (macOS 15+/iOS 18+), authorized device builds request
`isListenerHeadTrackingEnabled`; basic, simulator and offline builds do not.
On Mac the request is gated by the signed head-pose entitlement; iOS opt-in is a
build request, with signature/profile consistency checked before scripted install.
The platform still enforces provisioning. `spatial-audio.profile-access` lets Apple
apply an available profile automatically. Neither a request nor a passing checker
proves profile availability/use or actual head tracking; those need compatible
hardware testing. The checker is not notarization or a substitute for OS trust checks.

Only the iOS plist sets `AVGameBypassSystemSpatialAudio`, following Apple's game
spatialization guidance. This does not establish a corresponding macOS bypass.
See [Apple's spatial setup](https://developer.apple.com/documentation/phase/personalizing-spatial-audio-in-your-app)
and [automatic rendering guidance, 5:00 onward](https://developer.apple.com/videos/play/wwdc2019/510/).

## Developer verification

Fire uses a 17-event listening trial (11 cracks/snaps/clusters and six body pops),
with unchanged broadband body, geometry and arrival rates. See [sampled Fire](docs/SAMPLED-FIRE.md)
for extraction provenance, fixed presentation trims and verification. This is a private
listening trial with individually chosen boundaries, cleanup methods and fades. The
rejected 100-sample expansion is archived; new-event listening acceptance is pending.

SDT source versions, local patches and licenses live under `Sources/SDT/`.
Mac/iOS bundles include third-party notices. Redistribution must satisfy GPL
obligations, including Corresponding Source; no precompiled SDK installation is needed.

Silent build/launcher path fixtures: `python3 -m unittest discover -s Tests -p test_build_paths.py`.
They use an isolated home and stub native tools; they do not launch Still or play audio.

Run `bash test-spatial.sh` for scene, geometry, persistence and production-graph
checks at 44.1, 48 and 96 kHz, native layout snapshots, and live lifecycle tests.
**This script builds the app and plays audio.** Select the intended output and
lower device volume first. `Tests/ProductBaseline.swift` is the silent product
regression; `Tests/ProductUI.swift` captures native 390/640-point, timer and
large-text and Fan layouts without playing. `test-spatial-media.sh` also plays
live audio; do not run it for silent verification. To run only silent native tests:

```bash
bash build.sh
mkdir -p .test-build
root="$HOME/Library/Developer/Projects/Still"
for suite in ProductBaseline FireLoudness SpatialConfiguration SpatialRendering; do
  swiftc -D AUDIO_TESTING -parse-as-library -module-cache-path "$root/Cache/clang" \
    -I Sources/NoiseDSP/include Sources/Still/SceneConfiguration.swift \
    Sources/Still/LegacyDiagnostics.swift Sources/Still/SpatialAudioEngine.swift \
    Sources/Still/AudioModel.swift "Tests/$suite.swift" \
    "$root/Build/Intermediates.noindex/release/NoiseDSP.build/NoiseDSP.cpp.o" \
    "$root/Build/Intermediates.noindex/release/SDT.build/"*.o \
    -lc++ -o ".test-build/$suite"
  ".test-build/$suite"
done
```

Native visible-copy checks do not replace
VoiceOver or physical iOS testing.

The eight-direction scenes, circular-motion checks, old texture controls and
reference emitter remain available only to standalone diagnostics. They are not
the product scene arrangement. Keep historical listening data in its original
directory; create a new directory for every fresh preparation.
Offline tests explicitly select headphone output while retaining `.auto`; manual
rendering cannot infer the eventual playback route. Tests check near-field/in-head
behavior, distance attenuation, route-pause logic and timer retention. They reject
simple gain-only front/rear and height differences, verify reference
independence from saved tones, and check full-scene peaks and pause fades. They
cannot establish how convincingly the generic HRTF localizes for a particular
listener. Actual headphone perception remains a listening acceptance check.
See `docs/DESIGN.md` for current architecture. `docs/PIPELINE-AUDIT.md` and
`docs/SPATIAL-ROOT-CAUSE.md` retain historical investigations, not current requirements.

## Blinded spatial listening test

To compare continuous noise, ramped bursts and dry speech through the production
spatial renderer without changing the app UI or signing:

```bash
python3 Tests/spatial_perception.py prepare .test-build/perception-01
python3 Tests/spatial_perception.py listen .test-build/perception-01
```

Preparation is silent. Listening starts only after your headphone/setup check.
The terminal runner hides targets, saves progress, and separately records direction,
confidence and externalization. An optional known-effective binaural WAV plays
without another spatialization pass. See [the procedure and limitations](docs/SPATIAL-PERCEPTION.md).
Automated signal checks do not establish perceived 3D.

## Documentation & Website

- Website, Privacy Policy & Support: [https://still-soundscapes.github.io](https://still-soundscapes.github.io)
- `docs/APP-STORE.md`: App Store Connect metadata, copy, and TestFlight archiving guide.
- `docs/DESIGN.md`: product baseline, architecture, DSP choices and verification limits.
- `docs/REQUIREMENTS.md`: concise clean-room behavior contract for an alternative platform.
- `docs/MEASUREMENT.md`: Instruments and screen-off battery protocol, with clearly marked expectations.
- `docs/test-results.txt`: measured desktop tests, separate from device claims.

## License

Source code is licensed under the **GNU Affero General Public License v3.0 (AGPL-3.0)** — see [`LICENSE`](LICENSE). Official App Store releases are distributed by Still Soundscapes under Apple’s Standard EULA. By submitting a pull request to this repository, you agree that your contributions may be licensed under AGPL-3.0 and distributed in official App Store builds.

Original UI illustration and icons are drawn with SwiftUI Canvas. Xoshiro/SplitMix reference algorithms are public domain; see https://prng.di.unimi.it/. No copied brand assets or third-party audio recordings are shipped in the app.

