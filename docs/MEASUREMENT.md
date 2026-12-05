# Device verification and efficiency pass

The Mac C++ benchmark and FFT tests are complete; the following device tests are not. Do not interpret an unsigned iOS build as a physical-device pass.

## Correctness matrix

Use a Release build on an iPhone and iPad. For each of built-in speaker, wired headphones and Bluetooth stereo: record hardware sample rate and granted buffer duration with Xcode/debug instrumentation, not the removed information screen. Verify play/pause, fades, all presets, Warmth endpoints, all movement modes and device-volume mute. Compare subjective balance and loudness among presets/modes; listen for side bias and abrupt changes. DSP compensation matches predicted long-term A-weighted power, preserving intentional swells and source levels. Offline FFT tests check matching within 1 dB; perceived loudness still depends on the listener and playback device, and HRTF output requires device listening checks. Try 44.1/48/96 kHz where the actual route supports them. Do not force resampling solely to make the matrix green.

Lock for30 minutes, switch apps, use Control Center and lock-screen play/pause, then verify UI state. Receive/end a call with shouldResume; reject a call; invoke Siri; trigger an alarm. Explicit pause during an interruption must not be overridden. Unplug headphones while playing and confirm speaker does not start. Reconnect and explicitly play. Switch Bluetooth and sample rates; confirm countdown is retained and the sound fades in again. Exercise media-server reset using development tools and confirm readable recovery.

Choose15 minutes, lock the screen, and check that the last minute fades and remains silent after completion. Check engine/energy behavior after expiry while UI is suspended. Pause for two minutes and confirm the countdown pauses. Disable timer; confirm it stays disabled. Kill/relaunch; settings return but audio does not automatically play. Change preset/movement/warmth during a countdown; verify they do not restart it. Use standalone DSP tests for fixed-seed reproducibility; there is no product seed control, and runtime gesture timing is not deterministic replay.

## Instruments and Xcode

1. Profile a Release build on device without the debugger. In Time Profiler, inspect the audio render thread and the complete callback call tree for five minutes per product preset and worst-case warmth/movement combination. Separate CPU percentage of a single core from whole-device CPU and callback deadline utilization.
2. With Allocations and System Trace as available, verify zero allocations, locks, file/network activity or retained Swift objects inside the render block. Inspect Swift thunk and framework boundary costs as well as C++. Trace while dragging controls and rebuilding routes.
3. Record callback duration distribution at the actual granted buffer size. Target average duty below3% of one core; inspect sustained>5% and any missed deadline. These are expectations, not measured iPhone results. Smaller granted buffers are legal; correctness must not depend on getting46.4ms.
4. Use Xcode's Energy Impact gauge as a relative smoke check; use Instruments Energy Log or Power Profiler (depending on installed Xcode/device support) for the sustained run. Check wakeups, thermal state, CPU, display and networking. Screen-off UI must not animate continuously. The UI status poll is2Hz while scheduled; consider throttling if profiling shows meaningful cost.
5. Compare Still/Flow/Swirl and all four-layer presets. Product sources are mono; legacy width endpoints belong to standalone DSP measurements, not the user matrix. Profile before specializing. Keep perceptual quality and smooth state transitions when optimizing.

## Four-hour battery trials

Charge to approximately80%, unplug, cool to room temperature, record battery health and ambient conditions. Use the same start charge band, route, loudness, connectivity, background apps and Low Power Mode state. Disable auto-updates and scheduled unrelated work for the experiment, without weakening normal system protections. Record beginning/end percentages and elapsed time; repeat three times and report range/median. Run a matched screen-off no-playback baseline. Test speaker and Bluetooth separately; record codec/route if available. Do not use a connected debugger or USB charging during discharge measurements.

Hypothesis on a recent healthy iPhone at low output: about0.5–3 battery percentage points/hour total; investigate >5 points/hour, thermal rise or large unexplained variance. Percentage gauges are coarse and nonlinear, so four hours and repeated trials are essential. Report both total drain and excess over baseline, never silently subtract a baseline when describing real-world runtime. Mobile results: **not measured yet**.
