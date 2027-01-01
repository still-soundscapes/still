# Architecture & 3D Audio Engine

## Signal Graph
One real-time graph serves iPhone and iPad (plus macOS development builds):

```
1 × unified NoiseSceneEngine (Still v3 C++17, 12-channel ring buffer)
  → 12 × AVAudioSourceNode (.pointSource, .auto)
  → AVAudioEnvironmentNode (outputType: .auto, outputVolume: 0.5)
  → Apple PeakLimiter (neutral 0 dB pre-gain safety net)
  → mainMixerNode (outputCeiling: 0.85)
  → system output
```

- **Zero recordings, zero loops:** Every world runs its own deterministically seeded Xoshiro256++ PRNG (`noise_seed` / `noise_rng_next`) and real-time filter bank.
- **Shared 12-channel ring buffer:** A 32,768-frame pre-allocated ring buffer synthesizes each audio interval once across all 12 channels with zero real-time heap allocations and no spinlocks. A non-blocking atomic ownership guard prevents re-entry and reconciles missed frames if contended.
- **Lock-free control bridge:** Parameter updates cross from the Swift main actor to the C++ audio render callbacks via a 64-slot lock-free SPSC ring buffer (`std::atomic<uint32_t>`).

## Procedural C++17 DSP (`Sources/NoiseDSP/`)
- **8 Still v3 worlds (`Sources/NoiseDSP/Worlds/*.h`):** Veil, Cabin, Canopy, Undertow, Rain, Steam, Drift, and Train — built on shared primitives (`DSPPrimitives.h`) and orchestrated by the lock-free ring-buffer host (`SceneEngineHost.h`). Each synthesizes 12 independent spatial emitter streams across 44.1, 48, and 96 kHz (up to 192 kHz callbacks).
- **Smooth scene transitions:** Switching scenes runs a 180 ms equal-power crossfade, reversing smoothly on A→B→A and deferring third-scene requests until the active crossfade completes. Immediate pause marks a reset epoch so lagging emitters discard pre-pause ring-buffer samples and snap cleanly on resume.
- **Visual telemetry:** Relaxed atomics expose smoothed low/mid/high energy, transient pulse, and envelope depth for foreground SwiftUI `Canvas` artwork only (0 Hz when locked or Reduce Motion is active).

## 3D Spatial Regions & Motion (`Sources/Still/SceneConfiguration.swift`)
Each scene queries `noise_scene_layout` from C++ to configure 12 bounded 3D point sources in Apple's coordinate system (`+X` right, `+Y` up, `-Z` forward), plus room reverb preset, level, per-emitter reverb blend, and motion speed:

- **Emitter motion descriptors:** `.still`, `.orbit`, `.overheadArc`, `.wander`, and `.breathe`.
- **Smooth transitions:** Geometry changes ease exponentially (`τ = 0.35 s`) and continuous motion integrates `sceneMotionTime += dt * sceneMotionSpeed` so speed changes never teleport emitters.

## Procedural Canvas Artwork (`Sources/Still/SceneArtwork.swift`)
Each scene draws bespoke SwiftUI `Canvas` artwork driven by a monotonic `PhaseIntegrator` (`phase += min(0.1, dt) * rate`), ensuring bumpless speed transfers when dragging sliders and seamless pause/resume without phase jumps.
