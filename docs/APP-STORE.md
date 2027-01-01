# App Store Connect & TestFlight Kit — Still

Ready-to-paste metadata and checklist for shipping **Still** as a **$0.99 Universal Purchase (iPhone + iPad)**.

---

## 1. App Identity & Pricing
- **Bundle ID:** `com.stevenhay.still` (`Team <YOUR_TEAM_ID>`)
- **Home Screen Name (`CFBundleDisplayName`):** `Still`
- **App Store Name (≤ 30 chars):** `Still — 3D Ambient Noise` *(24 chars)*
- **Subtitle (≤ 30 chars):** `Some space for yourself` *(23 chars)*
- **Primary Category:** Health & Fitness *(or Lifestyle)*
- **Price:** **$0.99** (one-time purchase; enroll in Apple’s Small Business Program for the 15% rate)
- **Age Rating:** `4+`
- **App Privacy:** **Data Not Collected** (matches `PrivacyInfo.xcprivacy`)
- **Marketing URL:** `https://still-soundscapes.github.io/`
- **Privacy Policy URL:** `https://still-soundscapes.github.io/privacy.html`
- **Support URL:** `https://still-soundscapes.github.io/support.html`

---

## 2. Store Copy (Copy-Paste Ready)

### Promotional Text (≤ 170 chars)
> Eight gentle 3D soundscapes that move softly around your ears and never repeat. Personalized Spatial Audio, sleep timer, and Siri shortcuts. $0.99 once.

### Description
> Some space for yourself.
>
> Still gives you eight gentle 3D soundscapes for focus, rest, and sleep. Every sound is generated live on your device across twelve spatial audio sources, shifting softly around your ears so you never catch a repeating loop during an eight-hour night or a long afternoon of work.
>
> Put on headphones (especially AirPods with Personalized Spatial Audio) and settle in:
>
> • **Veil** — Soft layered noise sweeping smoothly across brown, pink, and white. Adjust Shade, Drift, and Space.
> • **Drift** — Quiet nocturnal cabin hum with soft overhead airflow. Adjust Cruise, Cabin, and Road.
> • **Canopy** — Woodland breezes sweeping past beneath soft rustling leaves overhead. Adjust Breeze, Leaves, and Depth.
> • **Undertow** — Deep, unhurried ocean swells with soft mist trailing behind each wave. Adjust Swell, Spray, and Shore.
> • **Rain** — Gentle outdoor rainfall shifting from sheltered walls to open wind-rustled trees. Adjust Intensity, Drops, and Expanse.
> • **Cabin** — A quiet wooden room with rain falling on the shingled roof overhead. Adjust Downpour, Shelter, and Roof Drops.
> • **Steam** — Warm radiator boiler, hollow pipes, and wide airy vapor. Adjust Pressure, Hiss, and Pipes.
> • **Train** — Steady rail carriage roll, rhythmic track clacks, and soft coach sway. Adjust Speed, Track, and Coach.
>
> **Designed to stay out of your way**
> • Three simple sliders per soundscape, remembered automatically for each scene.
> • Gentle-fade sleep timer (15 minutes to 8 hours) that runs cleanly while your screen is locked.
> • Optional Head Tracking switch — keep it on while working, switch it off in one tap when lying down.
> • Automates with iOS Sleep Focus and Siri, toggles from Control Center, and streams to HomePod via AirPlay.
> • Pay $0.99 once for iPhone and iPad. Everything works offline with no account and no subscription.
> • Requires iOS 18 or later for Head Tracking and Control Center.

### Keywords (≤ 100 chars)
> `white noise,brown noise,spatial audio,3d audio,ambient,sleep sounds,rain,focus,relax,head tracking`

### App Review Notes
> Still generates all eight soundscapes live offline using AVAudioEngine and AVAudioEnvironmentNode. No login, network access, or microphone permission is used.
> - **Background audio (`audio`):** Supports continuous sleep-timer playback while the screen is locked. To test, select a soundscape, choose a 15-minute timer, tap Play, and lock the device — audio continues and fades to silence when the timer finishes.
> - **`AVGameBypassSystemSpatialAudio`:** Set in `iOS-Info.plist` so Apple's `AVAudioEnvironmentNode` renders the twelve procedural 3D point sources directly without system-wide game spatial-audio overrides or unintended stereo collapse on headphones.
> - **Spatial Audio & Head Tracking (iOS 18+):** `com.apple.developer.spatial-audio.profile-access` and `com.apple.developer.coremotion.head-pose` support Personalized Spatial Audio and the optional Head Tracking toggle when compatible AirPods are connected.
> - **Control Center toggle (iOS 18+):** Swipe down Control Center → **+** → **Add a Control** → search **Still**, then tap to start or pause playback.

---

## 3. Archiving & Uploading to App Store Connect (Xcode)
1. Bump `CFBundleVersion` in `macOS-Info.plist` (shared by both iOS and macOS targets; App Store Connect rejects duplicate build numbers).
2. Regenerate the spatial-enabled Xcode project with your Team ID and bundle identifier:
   ```bash
   python3 generate_project.py --spatial-capabilities --bundle-id com.stevenhay.still --team-id <YOUR_TEAM_ID>
   open Still.xcodeproj
   ```
3. Confirm both **Still** and **StillWidgets** show your Team and `com.stevenhay.still` / `com.stevenhay.still.widgets` under **Signing & Capabilities**.
4. Select **Any iOS Device (arm64)** as the destination, then choose **Product → Archive**.
5. Verify signing and entitlements on the archived `.app` before upload:
   ```bash
   python3 Tests/check_spatial_signing.py /path/to/Still.xcarchive/Products/Applications/Still.app
   ```
6. In **Xcode → Window → Organizer**, select the archive and click **Distribute App → App Store Connect → Upload**.
7. Upload the ready-sized App Store screenshots (`hasAlpha: no`):
   - **iPhone 6.9" (`1320×2868`)**: `../appstore-screenshots/iphone-6.9/`
   - **iPhone 6.3" (`1206×2622`)**: `../appstore-screenshots/iphone-6.3/`
   - **iPad 13" (`2064×2752`)**: `../appstore-screenshots/ipad-13/`
