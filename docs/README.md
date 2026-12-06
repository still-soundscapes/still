# Still Technical Documentation

Engineering documentation for **Still** — a native SwiftUI + C++17 procedural 3D ambient audio app for iPhone, iPad, and Mac.

## Deep Dives

- [**Architecture & 3D Audio Engine**](Architecture-and-3D-Audio.md) — Signal graph, C++17 procedural DSP, Poisson spectral drift, A-weighted loudness matching, and Canvas animation math.
- [**Overnight Power Engineering**](Overnight-Power-Engineering.md) — Lock-screen wakeup budgeting, IO buffer scaling, and audio-thread efficiency.
- [**Spatial Signing & Verification**](Spatial-Signing-and-Verification.md) — Paid-team spatial entitlements (`spatial-audio.profile-access`, `coremotion.head-pose`), silent test suites, and blinded listening trials.

## Specifications & Release Guides

- [**Design Notes**](DESIGN.md) — Detailed technical design decisions.
- [**Clean-Room Requirements**](REQUIREMENTS.md) — Platform-independent specification.
- [**Measurement & Profiling**](MEASUREMENT.md) — Energy, CPU duty cycle, and battery testing methodology.
- [**Spatial Perception Diagnostic**](SPATIAL-PERCEPTION.md) — Blinded headphone listening evaluation protocol.
- [**App Store Connect & TestFlight Kit**](APP-STORE.md) — Release metadata, review notes, and archiving steps.
