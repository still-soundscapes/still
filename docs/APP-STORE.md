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

### Keywords (≤ 100 chars)
> `white noise,brown noise,spatial audio,3d audio,ambient,sleep sounds,rain,focus,relax,head tracking`

### App Review Notes
> Still generates all eight soundscapes live offline using AVAudioEngine and AVAudioEnvironmentNode. No login, network access, or microphone permission is used. Background audio (`audio`) supports sleep-timer playback while locked; `com.apple.developer.spatial-audio.profile-access` and `com.apple.developer.coremotion.head-pose` support Personalized Spatial Audio and optional listener head tracking on compatible headphones.

---

## 3. Archiving & Uploading to App Store Connect (Xcode)
1. Regenerate the spatial-enabled Xcode project:
   ```bash
   python3 generate_project.py --spatial-capabilities
   open Still.xcodeproj
   ```
2. Select the **Still** target → **Signing & Capabilities**: confirm your Team and Bundle Identifier (`com.stevenhay.still`).
3. Select **Any iOS Device (arm64)** as the destination, then choose **Product → Archive**.
4. In **Xcode → Window → Organizer**, select the archive and click **Distribute App → App Store Connect → Upload**.
5. Upload the ready-sized App Store screenshots (`hasAlpha: no`):
   - **iPhone 6.9" (`1320×2868`)**: `../appstore-screenshots/iphone-6.9/`
   - **iPhone 6.3" (`1206×2622`)**: `../appstore-screenshots/iphone-6.3/`
   - **iPad 13" (`2064×2752`)**: `../appstore-screenshots/ipad-13/`
