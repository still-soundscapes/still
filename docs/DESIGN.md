# Still — design and implementation status (Historical Prototype)

> [!NOTE] Historical Prototype Archive
> This document records the retired v1/v2 Fire/Beach/Fan prototype (including its 17-recording trial). It is superseded by [Architecture-and-3D-Audio.md](Architecture-and-3D-Audio.md), [LICENSE-EXCEPTIONS.md](../LICENSE-EXCEPTIONS.md), and the clean-room C++17 v3 engine in `Sources/NoiseDSP/` (`DSPPrimitives.h`, `SceneEngineHost.h`, and `Worlds/*.h`), which ships eight procedural soundscapes with **zero bundled recordings**.

## Product baseline

The listening prototype presents Fire, Beach, Fan room, Immersive for Fire/Beach, sleep timer and Play/Pause. Fan is always immersive. Fresh defaults are Fire ahead, no timer and paused. No tuning, geometry or volume controls. The original visual style remains, using native controls, selected-state traits and a scrollable large-text layout.

`SceneConfiguration.swift` compiles three logical layers into twelve stable emitters. Fire uses its unchanged low-heavy body, 17 mono event assets (11 snaps/cracks/clusters and six body pops), comprising the original five and twelve individual edits across a ±60° cylindrical arc or full ring. Beach uses background wash, breaking wash and delayed foam across a rectangular shoreline or surrounding ring. Fan uses airflow, a coherent tone and near-periodic knocks throughout a rectilinear room region. These are artistic recipes, not measured physical laws. Sample voices share the bounded event scheduler. No geometry-based reflections are added. See SAMPLED-FIRE.md for this listening candidate; the earlier physical/SDT descriptions below remain diagnostic history.

Region mappings implement +X right, +Y up, −Z forward. Cylindrical radius sampling is uniform in annular area; spherical sampling uses radius cubed and uniform sine elevation. Equal radii describe shells. Four stratified points approximate each region, not continuous source surfaces. Noise levels divide by sqrt(emitter count); coherent tones divide by emitter count. Master gain remains 0.7. Both product and diagnostic environment output use 0.5; the old EQ boost remains removed. Product output now passes through Apple's Peak Limiter at fixed +15 dB pre-gain, then a 0.85 main-mixer scale. Beach/Fan source levels compensate this fixed gain; Fire event energy is about 6 dB below the rejected louder candidate, without restoring its former peaks. This adds the native limiter's small latency, not automatic level chasing. Final post-spatializer peaks and minimum loudness are checked separately.

Geometry changes ease positions with a 0.35-second time constant; pause freezes positions. The existing main-actor timer caps elapsed updates at 100 ms after stalls, so spatial transitions can lag during UI/background stalls. Audio generation, breaker timing and sleep countdown do not depend on this timer. Scene changes fade down over 120 ms before replacing filter/event state, then fade up over 120 ms. This avoids a splice but briefly dips the scene rather than crossfading two complete ensembles.

`still.scenes.v1` stores scene, remembered Fire/Beach immersion and timer. First use copies only a supported timer from `still.product.v1`, falling back to `still.settings`; neither legacy blob is rewritten or deleted. Fan's effective immersion does not change the remembered preference. Invalid new data falls back to Fire/paused defaults; unsupported timers become off. Standalone `AUDIO_TESTING` helpers retain legacy settings and the reference emitter.

`ProductBaseline.swift` checks geometry transforms/bounds, preferences, all scenes/immersion combinations at three rates, final-mix headroom, position transitions, pause and timer retention. Its stopped-render regression checks a new timer selection followed by route rebuild. `ProductUI.swift` captures native narrow/wide, timer, large-text and Fan states and checks visible copy. VoiceOver, physical iOS lifecycle, subjective balance and scene localization remain unverified.

## Current implementation

Build a SwiftUI listening app, shared between macOS 14+ and iOS/iPadOS 17+. The desktop sibling fulfills Craft Anything's desktop requirement without replacing the requested native stack. No original app was supplied; the visual design and illustrations are original. The DSP is a C++17 library behind a C ABI, independently buildable for an Android audio callback later. There are no audio assets, accounts, network calls, analytics, or health-data access.

Swift's main actor owns UI, persistence, notifications and AVAudioEngine. AVAudioSourceNode captures only an opaque pointer. Its render block obtains PCM pointers and calls C; it never references the model, creates collections, logs, or invokes Objective-C. C++ owns preallocated filter/RNG state. A fixed 64-entry SPSC queue transfers complete settings snapshots with release/acquire atomics. The producer is always the main actor. A full queue returns failure; the main actor retries its latest settings. There is no render-thread waiting. Atomic status counters report countdown/completion and the last rendered timer revision. Rebuild stops rendering before pairing revision with remaining time; an unconsumed timer selection cannot inherit an old countdown. Engine teardown stops/detaches the source before freeing its state. Instruments allocation and callback-call-tree checks are still required on device; source inspection alone is not a runtime proof of all framework behavior.

Use the output node's negotiated sample rate, not a forced 48 kHz format. On iOS, request 46.4 ms I/O duration before activation. The playback category without mixing options takes over other audio. Include UIBackgroundModes=audio. Publish live now-playing metadata and remote play/pause commands. Calls pause immediately; resume only after shouldResume and prior playing intent. iOS headphone removal pauses; Mac pauses on any output-device-ID change, including renamed or non-Apple headphones. Configuration changes rebuild and fade in, preserving the timer's remaining duration to 0.1 second. These are software policies, not a guarantee of zero audible leakage during OS route transition. Media-service reset requires a new play action. Rebuilds restart the seeded noise sequence at the new rate. macOS has no equivalent exclusive AVAudioSession music policy: this app does not stop other desktop players.

Xoshiro256++ has a 256-bit state and cheap integer operations, with SplitMix64 expanding an explicit 64-bit seed. For each draw, `double(next >> 40) / 8388608 - 1` maps the high 24 bits uniformly to [-1,1). White noise uses this bounded uniform source, not Gaussian noise: matching second-order statistics gives the desired spectrum while avoiding extra transform work and larger tails. Determinism means the same version, seed, sample rate, initial state and sample-indexed control history. Different routes or timing of UI gestures are not bit-identical replay. The second stream uses seed XOR 0xd2b74407b1ce6e93; this is deterministic decorrelation, not a formal non-overlap guarantee.

The legacy diagnostic generators retain their original behavior. White is flat power density. Pink uses 16 geometrically spaced first-order pole/zero sections from 2 Hz to 100 kHz, half a section apart, approximating amplitude f^-0.5 (power −3 dB/octave). Poles are recomputed from sample rate. Red noise uses a 2 Hz leaky integrator (power approximately −6 dB/octave above that corner). This keeps the corner below 20 Hz and prevents unlimited DC accumulation. State values below 1e-24 are explicitly zeroed to suppress denormals without global floating-point mode changes. A sample-rate-aware spectral model integrates generator, texture and tone-filter responses with A weighting, targeting 0.025 weighted RMS at full app volume. Gain is calculated on the control thread, cached until tone settings change, and smoothed over 80 ms in playback. Long-term texture envelope power preserves natural swells. Spatial sources use summed-power compensation while retaining intentional level attenuation. Each DSP source passes through a soft knee: linear below 0.7, asymptotic ceiling 0.95. Spatial mixing follows this source limiter. Product output has a second, native peak limiter after spatialization, with fixed presentation gain and a 0.85 mixer scale; diagnostics retain their prior graph. Final stereo peaks are checked separately. Product source master gain is fixed at 70% of the normalized level. Neither digital headroom nor these gain settings establish hearing-safe sound pressure.

All continuous controls use 80 ms smoothing. Legacy color and texture branches retain state while their mix weights fade; new procedural layer replacement uses the fade-down/up described above. Playback has a 300 ms time-constant fade; pause stops the engine after 2.5 seconds. The sample-counted sleep timer uses a smoothstep fade in its last minute (half-duration for timers shorter than two minutes). Timer completion remains exactly silent even while the UI is suspended; the UI stops the engine when it can next run. This can keep an otherwise silent audio graph active while background execution is restricted: measure post-timer energy on iOS.

## Procedural layer contract

`noise_submit_layer` validates finite/ranged configurations before enqueueing prepared coefficients. Excitation is continuous noise, enveloped noise/tonal events, a coherent tone, live SDT fracture clusters, or larger fractures with a pressure transient. Physical Fire events (retired) documents the pinned SDT source, state isolation, fixed-rate filtering/resampling and separate presentation gains; they bypass noise-carrier normalization. A 16-section pole/zero cascade supplies power exponent 0…3.4 with bounded high/low rolloffs. Tests fit per-Hz PSD at 100–1600 Hz within ±0.6 dB/oct of −3.0103×exponent, at 44.1/48/96 kHz. This is not the legacy color crossfade. Control-thread integration normalizes the shaped carrier to unit RMS, followed by 0.03 gain and recipe levels; unlike legacy diagnostics this is not A-weighted loudness matching. Tonal and event content changes total scene spectrum.

Each emitter preallocates eight event voices; saturation drops new events without stealing active voices. Event intervals blend exponential and periodic timing; marks vary amplitude/duration for envelope events and variant/presentation amplitude for SDT events. Envelopes share a shaped carrier; SDT voices use independent breaking/impact/resonator state on a fixed 192 kHz clock, followed by DC/anti-alias filtering and linear resampling. Voices are preallocated outside the trivially copied parameter queue; no registry, JSON, resizing or shared RNG enters rendering. Historical `PhysicalFire.h` energy tests remain separate from this uncalibrated model. Separate detail/event RNG streams prevent noise sampling from changing timing. Beach uses four bounded overlapping wave slots with seeded jittered arrivals; crest, brightness and delayed foam refer to the same slot identity. Corresponding emitters share driver seeds; shoreline sectors differ. Driver time is absolute rendered time, so changing a layer does not restart the shared wave schedule. Distributions and recipe constants are synthesis approximations, not empirical fire/surf models.

## Legacy shaping choice

Use plain C++ RBJ biquads: high-pass, low-pass, and two peaking bands at 180 Hz and 2.8 kHz, Q≈0.707. These controls remain DSP/diagnostic parameters, not product controls. Parameters are smoothed per sample; coefficients update every 64 samples. AVAudioUnitEQ offers convenient optimized units but less direct control over coefficient transitions and creates Apple-only DSP dependencies. vDSP is excellent for blocks and large vector operations; a small stateful cascade does not justify it without profiling. These are design judgments, not a measured comparison against AVAudioUnitEQ. Moderate Q and ±9 dB gain bounds reduce resonant instability risks; denormal clearing applies to biquad state too.

The legacy DSP color parameter crossfades white/pink/red and is explicitly not a calibrated continuous tilt. Blue (+3 dB/octave) and violet (+6 dB/octave) were considered; they emphasize treble and are less useful for the intended quiet-listening defaults. They are not implemented. The procedural layer exponent is separate from this legacy color parameter.

## Object spatial rendering

The spatial scene uses independent mono `AVAudioSourceNode` point sources, an
`AVAudioEnvironmentNode`, main mixer and output. Live environment output and all
emitter rendering algorithms use `.auto`, following [Apple's route-adaptive and
near-field guidance](https://developer.apple.com/videos/play/wwdc2019/510/) at 5:00.
The environment-to-mixer connection is stereo; arbitrary multichannel speaker
layouts are not implemented. Main mixing does not discard already-rendered
binaural cues. Do not add a second system Spatialize Stereo pass.

Offline tests enter manual rendering before main-mixer access and explicitly
select intended headphone output; manual rendering cannot detect a future route.
Live setup checks hardware output sample rate and channel availability before
constructing the graph. Graph status is not proof of perceived localization.

Basic Mac and Personal Team iOS builds omit restricted spatial capabilities.
Authorized builds opt into Apple's automatic profile access and listener tracking;
no custom profile files or DIY tracking are used. The Mac checks its signed
head-pose entitlement; iOS requests tracking only in its explicitly opted-in
entitlement-bearing build. Simulator/offline modes never request tracking.
See [README signing instructions](../README.md#optional-authorized-spatial-capabilities)
for capability restrictions, provisioning checks and unverified hardware behavior.

The three-layer/twelve-emitter product replaces the former four-point noise composition;
its renderer/signing/route policies are unchanged. Standalone tests retain the
eight-direction geometry and optional ambience for regression checks.
Earlier HRTFHQ listening results describe that renderer configuration, not `.auto`.
No externalization improvement is claimed without new listening evidence.

## Legacy DSP stereo path (diagnostics only)

The portable DSP retains partial correlation (default width 0.55) for diagnostics; product mono sources set width and balance motion to zero. Given two independent streams A/B, L=cos(θ)A+sin(θ)B and R=cos(θ)A−sin(θ)B, θ=width·π/4. Theoretical normalized correlation is cos(2θ): 1 at mono, 0 at full width. Equal power is maintained before filtering/panning. Independent streams sound enveloping on headphones, but can feel diffuse. Mono sounds centered; phone-speaker downmix loses much of the width, and wide stereo summed to mono has lower power. Bluetooth stereo generally preserves balance/correlation, though codec behavior and high-frequency detail vary. Test the actual route.

In nonspatial mode, gentle movement is a ±0.45 equal-power balance excursion with a 24-second period. This is balance modulation, not the separate object renderer's spatial movement or authorized listener tracking. Mono can save one complete generator/filter channel, not merely one write. This implementation deliberately keeps both channels warm for instant smooth width changes, so width=0 does not currently save DSP work. Benchmark before adding special-case suspension or more channels.

## Legacy diagnostic texture sketches

1. **Fan**: low-passed pink bed plus narrow noise resonance at 110 Hz, gently modulated. Convincing as an abstract steady fan; not a specific appliance.
2. **Wind**: low-passed pink modulated by overlapping slow cycles (13 and 7.3 seconds). Useful soft breeze; lacks stochastic gust structure and environment interaction.
3. **Ocean**: pink noise with smooth 11-second swell envelopes. Convincing relaxing swell, not realistic shoreline foam, surf collisions or spatial depth.
4. **Rain**: bright uniform noise with subtle 3.7-second level change. Convincing rain-like wash; no discrete roof drops or splashes. Label it a synthesized interpretation.
5. **Engine**: resonant filtered noise with faster amplitude modulation and slow phase drift. Useful low rumble, weakest realism; not a model of combustion or a vehicle. Retained for DSP regression tests, not exposed as a product choice.

All remain in the portable DSP, with continuous noise so the waveform never loops, although modulation cycles are periodic. They are no longer used by the product recipes. Subjective realism has not been validated by listening tests; do not confuse these sketches with the new configurable scenes.

## Efficiency and measurement findings

No generally useful public iOS API offloads this arbitrary real-time sample generator to an audio DSP or Neural Engine. GPU work submission/synchronization would add complexity and latency for a tiny workload. A CPU render callback is the sensible design; iOS controls scheduling, so do not promise a particular efficiency core. Audio workgroups coordinate related real-time worker threads; there are no auxiliary audio workers here, so do not add workgroup management.

The local optimized C++ benchmark initially took roughly 0.4–0.45% of one core's wall time at 48 kHz and 0.8–0.9% at 96 kHz. These figures and test-results.txt describe the legacy generator, not the twelve-emitter scene graph. These are offline Mac render-duty measurements, excluding the framework, device I/O, codec and UI; they are neither iPhone CPU readings nor battery results. No battery efficiency claim has been verified.

Engineering expectations for a recent iPhone: roughly 0.5–3% of a single core for the callback, and perhaps 0.5–3 battery percentage points/hour with screen off at low speaker level. These are broad hypotheses, not specifications; Bluetooth, old batteries and system activity can exceed them. Investigate sustained >5% callback duty or >5 percentage points/hour under controlled conditions. Do not reject a device solely for crossing an estimate. Follow MEASUREMENT.md.

## Hearing and Apple Watch

No app-only gain limit can prevent hearing damage across arbitrary headphones and system volume. Do not market this as guaranteed safe. Use conservative default gain, explicit headphone guidance, a sleep timer and the OS headphone-safety settings. Automatic amplitude reduction after hours would still not establish safety and may surprise users; it is not implemented.

A Watch companion could offer remote controls, optional heart-rate/HRV trend review and user-defined wind-down suggestions through explicit HealthKit permissions. Heart rate alone cannot reliably establish sleep or stress. Background delivery is not a continuous real-time stream; do not start a workout just to obtain uninterrupted overnight readings. Avoid diagnostic claims or automatic volume increases. This deliverable explores the architecture only; it has no Watch target or biometric collection.

## Phase status

1. Native playback and platform handlers implemented; Mac launch/render verified, iOS unsigned build verified. Physical interruption/background matrix pending.
2. Three colors, filters, smoothing and standalone deterministic/FFT tests implemented and passing.
3. Fire/Beach/Fan configurations, bounded region sampling, eased transitions and sample-driven sleep timer implemented. Spatial rendering is always underlying, with automatic Apple rendering; profile/tracking requests require authorized builds. Actual hardware tracking and profile use remain unverified.
4. Five synthesized texture sketches implemented; listening realism is explicitly unmeasured.
5. Offline desktop measurement complete. Instruments/device/battery pass remains open; no fabricated numbers.

## Primary references

- [AVAudioSourceNode](https://developer.apple.com/documentation/avfaudio/avaudiosourcenode) — Apple source-node rendering contract.
- [Audio session preference requests](https://developer.apple.com/library/archive/qa/qa1631/_index.html) — preferences versus granted hardware configuration.
- [Apple audio resources](https://developer.apple.com/audio/) — Audio Workgroups and platform audio resources.
- [Xoshiro authors' reference material](https://prng.di.unimi.it/) — generator algorithm and statistical rationale; reference algorithm is public domain.
- [Apple headphone safety](https://support.apple.com/guide/iphone/adjust-the-volume-iphb71f9b54d/ios) — OS-level volume controls.
- [Personal Team limits](https://developer.apple.com/help/account/basics/about-your-developer-account) — free provisioning restrictions.
