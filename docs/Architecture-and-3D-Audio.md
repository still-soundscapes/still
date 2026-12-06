# Architecture & 3D Audio Engine

## Signal Graph
One real-time graph serves iPhone, iPad, and Mac:

```
12 × independent mono NoiseDSP C++17 generators
  → 12 × AVAudioSourceNode (.pointSource, .auto)
  → AVAudioEnvironmentNode (outputType: .auto, outputVolume: 0.5)
  → Apple PeakLimiter (neutral 0 dB pre-gain safety net)
  → mainMixerNode (outputCeiling: 0.85)
  → system output
```

- **Zero recordings, zero loops:** Every emitter runs its own deterministically seeded Xoshiro256++ PRNG (`noise_seed` / `noise_rng_next`) and real-time filter bank.
- **Lock-free real-time bridge:** Parameter updates cross from the Swift main actor to the C++ audio render callbacks via a 64-slot lock-free SPSC ring buffer (`std::atomic<uint32_t>`). The audio thread performs zero heap allocations, locks, Swift calls, or file I/O.

## Procedural C++17 DSP (`Sources/NoiseDSP/NoiseDSP.cpp`)
- **Fractional-slope 1/f^α coloring:** 16-stage cascaded pole-zero filter bank covering continuous spectral slopes from white (`α = 0`) through pink (`α = 1`) and brown (`α = 2`) to deep rumble (`α = 3.4`). When `α == 0`, the 16-stage loop is bypassed as an exact identity no-op.
- **Poisson-timed non-repeating spectral drift:** Optional `spectralDriftRate` and `spectralDriftOctaves` shift each emitter's highpass/lowpass bounds along independent exponentially distributed arrival times, filtered through a 2-pole exponential smoother (`driftAlpha` computed only on Poisson arrivals; filter coefficients & gain compensation updated every 64 samples).
- **A-weighted loudness balancing (`loudnessMode = 1`):** Each layer's spectral transfer function is integrated numerically across 768 log-spaced frequency bins with IEC 61672 A-weighting so all five soundscapes stay balanced within ~3 dB across 44.1, 48, and 96 kHz. Narrow sub-bass beds (`< 360 Hz`) use unweighted mode (`loudnessMode = 0`) to prevent excessive sub-bass boost.
- **Click-free live knob morphing:** Adjusting a slider that only changes per-layer `presentationDB`, spatial region geometry, or motion speed smooths over 80 ms without fading to silence. Structural filter/recipe changes crossfade cleanly over 120 ms without resetting playback or the sleep timer.

## 3D Spatial Regions & Motion (`Sources/Still/SceneConfiguration.swift`)
Each soundscape compiles 3 layers × 4 emitters = 12 bounded 3D point sources across rectilinear, cylindrical (area-uniform annulus), or spherical (volume-uniform shell) regions in Apple's coordinate system (`+X` right, `+Y` up, `-Z` forward):

- **Emitter motion descriptors:** `.still`, `.orbit`, `.overheadArc`, `.wander`, and `.breathe`.
- **Smooth transitions:** Geometry changes ease exponentially (`τ = 0.35 s`) and continuous motion integrates `sceneMotionTime += dt * sceneMotionSpeed` so speed changes never teleport emitters.

## Procedural Canvas Artwork (`Sources/Still/SceneArtwork.swift`)
Each scene draws bespoke SwiftUI `Canvas` artwork driven by a monotonic `PhaseIntegrator` (`phase += min(0.1, dt) * rate`), ensuring 100% bumpless speed transfers when dragging sliders and seamless pause/resume without phase jumps.
