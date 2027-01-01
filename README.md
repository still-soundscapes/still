<p align="center">
  <a href="https://still-soundscapes.github.io/">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/art/repo-banner-dark.svg" />
      <source media="(prefers-color-scheme: light)" srcset="docs/art/repo-banner-light.svg" />
      <img alt="Still — Some space for yourself. Eight gentle 3D soundscapes for iPhone and iPad." src="docs/art/repo-banner-light.svg" width="100%" />
    </picture>
  </a>
</p>

<p align="center">
  <a href="https://still-soundscapes.github.io/">Website</a> &nbsp;·&nbsp;
  <a href="https://still-soundscapes.github.io/support.html">Support</a> &nbsp;·&nbsp;
  <a href="https://still-soundscapes.github.io/privacy.html">Privacy</a> &nbsp;·&nbsp;
  <a href="docs/README.md">Technical Docs</a>
</p>

<p align="center">
  <img src="docs/screenshots/iphone-veil-light.png" alt="Still on iPhone in Light Mode showing the Veil soundscape" width="244" />
  &nbsp;&nbsp;&nbsp;
  <img src="docs/screenshots/iphone-cabin-dark.png" alt="Still on iPhone in Dark Mode showing the Cabin soundscape with a 30-minute sleep timer" width="244" />
</p>
<p align="center">
  <img src="docs/screenshots/ipad-canopy-light.png" alt="Still on iPad in landscape showing the Canopy soundscape in a two-column layout" width="504" />
</p>

---

## Eight Soundscapes

Every soundscape runs live on your device across twelve spatial audio sources, with three simple sliders remembered automatically per scene:

| Soundscape | Feel | Controls |
| :--- | :--- | :--- |
| **Veil** | Soft drifting noise sweeping smoothly across brown, pink, and white | *Shade* · *Drift* · *Space* |
| **Drift** | Quiet nocturnal highway cabin hum with soft overhead airflow | *Cruise* · *Cabin* · *Road* |
| **Canopy** | Woodland breezes sweeping past beneath soft rustling leaves | *Breeze* · *Leaves* · *Depth* |
| **Undertow** | Deep ocean swells with soft receding mist trailing each wave | *Swell* · *Spray* · *Shore* |
| **Rain** | Gentle outdoor rainfall morphing between sheltered walls and open trees | *Intensity* · *Drops* · *Expanse* |
| **Cabin** | Quiet wooden room with rain pattering on the shingled roof overhead | *Downpour* · *Shelter* · *Roof Drops* |
| **Steam** | Warm cast-iron radiator boiler, hollow pipes, and wide airy vapor | *Pressure* · *Hiss* · *Pipes* |
| **Train** | Steady rail carriage roll, staggered track clacks, and soft coach rhythm | *Speed* · *Track* · *Coach* |

## Highlights

- **Apple Spatial Audio & Head Tracking (iOS 18+):** Supports Personalized Spatial Audio and an optional **Head tracking** switch you can turn off in one tap when lying down.
- **Built for bedtime:** Gentle-fade sleep timer (15 minutes to 8 hours), background playback, automatic high-volume soft start on headphones, and overnight wakeup optimization.
- **Apple ecosystem ready:** iOS Sleep Focus & Siri Shortcuts (`AppIntents`), iOS 18 Control Center toggle (`ControlWidget`), AirPlay 2 to HomePod, and adaptive Light/Dark artwork for iPhone, iPad, and Mac.
- **Private & offline:** Zero accounts, analytics, or network requests.

---

## Quick Start

Requires macOS 14+ and Xcode 15+ (Swift 5.9 / C++17).

### Run on Mac
```bash
bash build.sh
open "$HOME/Library/Developer/Projects/Still/Build/Products/Release/Still.app"
```

### Run on iPhone Simulator
```bash
bash run-simulator.sh --build-only   # compile check
bash run-simulator.sh                # list available simulators
bash run-simulator.sh SIMULATOR_UUID # install & launch
```

### Install on a Physical iPhone or iPad
```bash
bash run-device.sh                                                 # list connected devices
bash run-device.sh DEVICE_ID TEAM_ID com.yourname.still            # basic personal build
bash run-device.sh DEVICE_ID TEAM_ID com.yourname.still --spatial-capabilities  # paid team (Personalized Spatial Audio + Head Tracking)
```

### Run Offline Tests (Silent)
```bash
bash test.sh
python3 -m unittest discover -s Tests -p "test_*.py"
```

---

## Technical Deep Dives

We keep engineering details out of the user-facing website and organized under [**`docs/`**](docs/README.md):

- [**Architecture & 3D Audio Engine**](docs/Architecture-and-3D-Audio.md) — C++17 procedural DSP, 12-emitter `AVAudioEnvironmentNode` graph, Poisson spectral drift, A-weighted loudness balancing, and bumpless Canvas phase integration.
- [**Overnight Power Engineering**](docs/Overnight-Power-Engineering.md) — How Still minimizes locked-screen wakeups and CPU overhead over an 8-hour night.
- [**Spatial Signing & Verification**](docs/Spatial-Signing-and-Verification.md) — Provisioning Personalized Spatial Audio & Head Pose capabilities on macOS/iOS, silent regression suites, and blinded spatial listening tests.

---

## License

Source code is licensed under the **GNU Affero General Public License v3.0 (AGPL-3.0)** — see [`LICENSE`](LICENSE) — together with an explicit **AGPL-3.0 Section 7 Apple App Store Exception** and contributor agreement in [`LICENSE-EXCEPTIONS.md`](LICENSE-EXCEPTIONS.md). Official App Store releases are distributed by Still Soundscapes under Apple’s Standard EULA. By submitting a pull request to this repository, you agree to the contributor terms in [`LICENSE-EXCEPTIONS.md`](LICENSE-EXCEPTIONS.md) (licensing under AGPL-3.0 with the Section 7 App Store Exception and distribution in official App Store builds).

Repository marketing banners (`docs/art/`) and README screenshots (`docs/screenshots/`) are **excluded from AGPL-3.0**, are never bundled into `Still.app`, and are licensed under **CC BY-NC-ND 4.0** (matching the Still Soundscapes brand and website repositories) — see [`LICENSE-EXCEPTIONS.md`](LICENSE-EXCEPTIONS.md).

Original in-app UI illustration (`SceneArtwork.swift`) and app icons (`Assets.xcassets`, `Resources/AppIcon.icns`) are part of the application codebase. Xoshiro/SplitMix PRNG algorithms are public domain (https://prng.di.unimi.it/). No third-party proprietary audio recordings or AGPL-incompatible dependencies are shipped in the app.
