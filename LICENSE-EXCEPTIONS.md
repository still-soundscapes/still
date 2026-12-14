# License Exceptions, Asset Carve-Outs & Contributor Agreement

The Still source code is licensed under the **GNU Affero General Public License v3.0 (AGPL-3.0)** — see [`LICENSE`](LICENSE). The following additional permissions, scope carve-outs, and contributor terms apply to this repository.

---

## 1. AGPL-3.0 Section 7 Additional Permission — Apple App Store Exception

As an additional permission under Section 7 of the GNU Affero General Public License, version 3, the copyright holders of **Still** grant you additional permission to convey binaries of this Program compiled for Apple platforms (iOS, iPadOS, macOS) through the Apple App Store under Apple’s Standard Licensed Application End User License Agreement (EULA) and App Store Terms of Service, notwithstanding any additional terms or technical restrictions imposed by the Apple App Store that would otherwise conflict with Section 10 of AGPL-3.0, provided that:

1. The Corresponding Source of the conveyed version remains publicly available under AGPL-3.0; and
2. All other terms of AGPL-3.0 continue to apply to the source code and to any distribution outside the Apple App Store.

If you modify this Program, you may extend this exception to your version of the Program, but you are not obligated to do so. If you do not wish to do so, delete this exception statement from your version.

---

## 2. Asset & Documentation Carve-Out (`docs/art/` and `docs/screenshots/`)

The following non-code brand and marketing assets in this repository are **excluded from AGPL-3.0** and are **not compiled into or bundled with `Still.app`**:

- `docs/art/repo-banner-light.svg`
- `docs/art/repo-banner-dark.svg`
- `docs/screenshots/*.png`

These files are shared with the Still Soundscapes organization profile and website and are licensed under **Creative Commons Attribution-NonCommercial-NoDerivatives 4.0 International (CC BY-NC-ND 4.0)** (`https://creativecommons.org/licenses/by-nc-nd/4.0/`).

By contrast, all in-app UI artwork (`Sources/Still/SceneArtwork.swift`) and app icon assets (`Assets.xcassets/AppIcon*`, `Resources/AppIcon.icns`) are original to the Still application and are covered by `LICENSE` and Section 1 above.

---

## 3. Contributor License Agreement (Inbound = Outbound + App Store Distribution)

By submitting a pull request, patch, or other contribution to this repository, you represent that you have the legal right to submit the contribution and agree that your contribution is licensed under:

1. **AGPL-3.0** (`LICENSE`) together with the **Section 7 Apple App Store Exception** above; and
2. Permission for Still Soundscapes to distribute your contribution in official paid or free App Store releases under Apple’s Standard EULA.

---

## 4. Clean-Room & Third-Party Provenance

- **DSP & PRNG:** All sound synthesis algorithms in `Sources/NoiseDSP/` are clean-room C++17 implementations. The `xoshiro256++` and `SplitMix64` PRNG algorithms are public domain (`https://prng.di.unimi.it/`).
- **Platform Frameworks:** Apple system frameworks (`AVFoundation`, `AudioToolbox`, `CoreMotion`, `SwiftUI`, `WidgetKit`, `AppIntents`, etc.) are System Libraries under AGPL-3.0 Section 1.
- **No Proprietary Recordings:** No proprietary third-party audio recordings or GPL/AGPL-incompatible libraries are bundled into `Still.app`.
