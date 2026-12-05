# App Store Connect & TestFlight Kit — Still

Ready-to-paste metadata and checklist for shipping **Still** as a **$0.99 Universal Purchase (iPhone + iPad)**.

---

## 1. App Identity & Pricing
- **Bundle ID:** `com.stevenhay.still` (`Team <YOUR_TEAM_ID>`)
- **Home Screen Name (`CFBundleDisplayName`):** `Still`
- **App Store Name (≤ 30 chars):** `Still — 3D Ambient Noise` *(24 chars)*
  - *Alternative (29 chars):* `Still: 3D Ambient Soundscapes`
- **Subtitle (≤ 30 chars):** `Procedural spatial soundscapes` *(30 chars)*
  - *Alternative (25 chars):* `Calm 3D noise for focus`
- **Primary Category:** Health & Fitness *(or Lifestyle / Utilities)*
- **Secondary Category:** Music *(optional)*
- **Price:** **$0.99** (one-time purchase; no subscriptions, no in-app purchases, no ads)
  - *Tip:* Apply for the **Apple Small Business Program** (`https://developer.apple.com/app-store/small-business-program/`) so Apple takes **15%** instead of 30%.
- **Age Rating:** `4+` (all content descriptors: None)
- **App Privacy:** **Data Not Collected** (matches `PrivacyInfo.xcprivacy`)

---

## 2. Store Copy (Copy-Paste Ready)

### Promotional Text (≤ 170 chars)
> Five 100% procedural 3D noisescapes crafted for focus, rest, and sleep — with Personalized Spatial Audio, optional head tracking, and zero subscriptions or tracking.

### Description
> Still is a quiet, tactile 3D ambient soundscape app — built for deep focus, unwinding, and sleep without subscriptions, ads, accounts, or audio loops.
>
> Instead of playing repeating recordings, Still generates every sound live in real time across twelve spatial audio sources positioned around and above you. Put on headphones (especially AirPods with Personalized Spatial Audio) and step into a shifting, non-repeating field of calm:
>
> • **Veil** — Dissolving 3D noise with an orbiting mid-band, deep velvet floor, and overhead canopy that drifts organically without repeating. Tune with *Shade* and *Drift*.
> • **Cabin** — A sheltered wooden room surrounded by soft muffled rain on the roof overhead and distant weather outside. Tune with *Weather* and *Room*.
> • **Ember** — Pure, moving 3D hearth glow with gentle thermal convection and capped warmth (no harsh crackles). Tune with *Flicker* and *Warmth*.
> • **Canopy** — Counter-drifting woodland breeze, irregular gusts, and an overhead rustling leaf canopy. Tune with *Breeze* and *Leaves*.
> • **Undertow** — Slow 3D ocean swells with soft receding sea mist washing past your ears. Tune with *Swell* and *Spray*.
>
> **Designed to stay out of your way**
> • Two intuitive sliders per noisescape — remembered automatically for each scene.
> • Gentle-fade sleep timer (15 minutes up to 8 hours) that runs cleanly with your screen locked.
> • Personalized Spatial Audio and an optional **Head Tracking** toggle (keep it on while working, switch it off when lying down).
> • Full Light Mode and Dark Mode artwork, native iPad two-column layout, and Lock Screen controls.
> • 100% offline, zero accounts, zero analytics, zero subscriptions — pay once, yours to keep.
>
> *Tip: Use your device volume and start low, especially with headphones.*

### Keywords (≤ 100 chars, comma-separated)
> `white noise,brown noise,spatial audio,3d audio,ambient,sleep sounds,rain,focus,relax,head tracking` *(98 chars)*

### App Review Notes
> Still generates all soundscapes 100% procedurally offline using AVAudioEngine + AVAudioEnvironmentNode across 12 mono point sources. No login, network access, or microphone permission is required. Background audio (`audio`) enables sleep-timer playback while locked; `com.apple.developer.spatial-audio.profile-access` and `com.apple.developer.coremotion.head-pose` support Personalized Spatial Audio and optional listener head tracking on compatible headphones.

---

## 3. Privacy Policy & Support URLs
Static site pages are ready in [`app/site/`](../site/) for publishing at **`https://still-soundscapes.github.io`** (via the `still-soundscapes/still-soundscapes.github.io` repo):
- **Marketing / Home URL:** `https://still-soundscapes.github.io`
- **Privacy Policy URL:** `https://still-soundscapes.github.io/privacy.html`
- **Support URL:** `https://still-soundscapes.github.io/support.html` *(links to `https://github.com/still-soundscapes/still/issues`)*

---

## 4. Archiving & Uploading to TestFlight (Xcode)
1. Regenerate the spatial-enabled Xcode project:
   ```bash
   cd app
   python3 generate_project.py --spatial-capabilities
   open Still.xcodeproj
   ```
2. In Xcode:
   - Select the **Still** target → **Signing & Capabilities**: confirm Team `<YOUR_TEAM_ID>` and Bundle Identifier `com.stevenhay.still`.
   - Select **Any iOS Device (arm64)** as the run destination.
   - Choose **Product → Archive**.
3. When the Organizer window opens, click **Distribute App → App Store Connect → Upload**.
4. In **App Store Connect → TestFlight**, verify the build on your iPhone/iPad (and optional friends), then select that build under **App Store → iOS App → Submit for Review**.

---

## 5. Required App Store Screenshot Sizes
App Store Connect accepts:
- **iPhone 6.9" Display:** `1320 × 2868` px (or `1290 × 2796` px) — required
- **iPad 13" Display:** `2064 × 2752` px portrait or `2752 × 2064` px landscape — required because `TARGETED_DEVICE_FAMILY = 1,2` (Universal iPhone + iPad)

You can capture clean screenshots directly from the iPhone 16 Pro Max and iPad Pro 13" simulators (`⌘S` in Simulator) showing:
1. **Veil** (Light Mode)
2. **Cabin** (Dark Mode, sleep timer active)
3. **Ember** (Dark Mode)
4. **Canopy** or **Undertow** (Light Mode)
5. **iPad Landscape** (two-column Dark Mode)
