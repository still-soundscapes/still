# Overnight Power Engineering

Ambient sleep apps run for 6–8 hours with the screen locked. Preventing CPU cluster wakeups matters far more than shaving microseconds off peak compute.

## Wakeup & CPU Budget

1. **Zero UI wakeups while locked:**
   - `SceneHeroArtwork`'s `TimelineView` gates on `playing && !reduceMotion && scenePhase == .active`, producing **0 Hz** Canvas redraws behind the Lock Screen or occluded macOS windows.
   - `countdownTimer` is **never scheduled (0 Hz)** when *Keep playing* (`timer == 0`) is selected.
   - When a sleep timer *is* active and iOS enters the background (`UIApplication.didEnterBackgroundNotification`), Still cancels its 1 Hz foreground poll and schedules a **single one-shot timer** near expiry (`remaining + 1 s`, tolerance `2 s`) to pause the engine and deactivate `AVAudioSession` cleanly — **1 wakeup per night** instead of 57,600.

2. **Coalesced low-rate 3D position updates:**
   - Slow 15–40 s ambient orbits do not need 30 Hz position updates. `movementTimer` runs at **15 Hz in foreground** and **6 Hz while backgrounded/locked** with 25% timer tolerance (`Timer.tolerance`) and direct `MainActor.assumeIsolated` execution (zero per-tick `Task` allocation).
   - Scenes with zero motion (e.g. Veil at *Drift = Still*) stop `movementTimer` completely (**0 Hz**) once emitter positions converge.

3. **Adaptive CoreAudio IO buffer duration (iOS):**
   - **Foreground:** `preferredIOBufferDuration = 0.0464 s` (~2048–2227 frames) for immediate live slider response.
   - **Background / Screen Locked:** `preferredIOBufferDuration = 0.0853 s` (~4096 frames @ 48 kHz), cutting CoreAudio render callbacks nearly in half whenever the hardware route grants it while preserving 100% live, non-repeating procedural audio.

4. **Lean inner DSP loop (`NoiseDSP.cpp`):**
   - Bypasses the 16-stage pole-zero cascade when `exponent == 0`.
   - Guards `std::fmod` / `std::sin` tone evaluation behind `excitation == 2` / `toneHz > 0`.
   - Hoists `std::exp` to Poisson arrival ticks and `std::pow` to 64-sample filter coefficient updates.

5. **AirPods IMU Head-Tracking Switch:**
   - Streaming 6-axis head-pose telemetry over Bluetooth drains AirPods faster overnight. Still exposes a 1-tap **Head tracking** toggle (and a `headTracking: false` parameter in `PlaySoundscapeIntent` for iOS Sleep Focus automations).
