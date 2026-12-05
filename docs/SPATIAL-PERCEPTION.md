# Blinded spatial perception diagnostic

This standalone Mac test asks whether Still's renderer produces perceived locations rather than only different tones. It does not change the app UI, signing, installed app bundle, or saved app scene. No paid account, package installation, downloads, microphone access, or head tracking is needed.

**Renderer revision:** completed `perception-ready` and `renderer-compare-ready`
sessions used forced HRTFHQ. They remain unchanged. New preparations use `.auto`
with explicit offline headphone output. Use a new directory; do not combine old
answers/audio with newly rendered files. Existing diagnostic playback is deliberately
quiet; device-volume percentages are not SPL and must not be reused as safety limits.

## Prepare (silent)

From `app/`, with Python 3 and Xcode command-line tools available:

```bash
python3 Tests/spatial_perception.py prepare .test-build/perception-01
```

This compiles an offline renderer, synthesizes a short phrase with the locally installed default `say` voice, checks the production audio path, and creates 21 stereo PCM16 WAVs. It never plays audio. The destination must not already exist; use a new directory after a failed preparation or for a repeat session. Existing data is never overwritten by `prepare`.

Optional speech input:

```bash
python3 Tests/spatial_perception.py prepare .test-build/perception-02 --speech /absolute/path/dry-speech.wav
```

Supply dry, mono, PCM16, 48 kHz speech lasting 1–8 seconds. Do not use binaural recordings, stereo music, or speech already carrying room/spatial effects as the mono stimulus. Synthetic speech is a reproducible starting point, not an equivalent to a real barbershop recording.

## Listen or resume

```bash
python3 Tests/spatial_perception.py listen .test-build/perception-01
```

Before typing `ready`:

1. Pause Still and other audio. Select AirPods Max or your intended headphones as Mac output.
2. Turn system Spatialize Stereo off for this playback. Disable accessibility mono audio; center left/right balance. Keep other headphone processing unchanged and record it in setup notes.
3. Start with low, comfortable device volume. Adjust during controls if needed; then keep volume fixed through scored trials. Digital gain limits cannot establish hearing-safe acoustic levels.
4. Keep your head comfortably still. No pose tracking is active. Take breaks between trials/blocks; stop if uncomfortable.
5. Do not open audio filenames, `measurements.json`, or `session.json` during testing: these contain target identities. This is participant blinding, not encryption.

Three unscored centered-mono controls come first. You can also supply a **known-effective binaural stereo reference** you have permission to use:

```bash
python3 Tests/spatial_perception.py listen .test-build/perception-01 --reference /absolute/path/binaural-reference.wav
```

Reference must be stereo PCM16 WAV, 44.1/48/96 kHz, at most 120 seconds. It is sent directly to `afplay`, with the same fixed playback gain as other clips: no HRTF, channel conversion, normalization, or EQ. References are not bundled or downloaded. Without one, the positive playback-chain control remains unverified. Set it on the first `listen`; it cannot change during a session. Rate your perceived location for each unscored control.

Then six randomized front-left/front-right sanity trials and 72 scored trials: three stimuli × two direction pairs × twelve trials. Each twelve-trial block contains six examples of each direction. Block order and within-block order are randomized once and retained on resume. There is no correctness feedback until completion.

- **Stimuli:** continuous white noise, noise bursts (300 ms on/300 ms off, 10 ms ramps), dry mono speech.
- **Pairs:** front/back and up/down. Existing front corners at ±30° provide the lateral sanity check, not directly-sideways ±90° positions.
- **Answers:** forced direction choice, confidence (guessing/somewhat clear/clear), perceived location (inside head/at headphones/outside head).
- Enter plays the next trial; numbered choices record answers. `r` replays the identical clip at the direction prompt. `q`, Ctrl-C, or end-of-input stops; an unfinished trial repeats next time.
- Completed responses are checkpointed atomically after every trial. Run the same command to resume. Audio hashes prevent silently changing stimuli or the reference between sessions. Do not run two listeners against the same directory simultaneously.

## Results and interpretation

After all 78 trials, scores are shown. Display them again with:

```bash
python3 Tests/spatial_perception.py report .test-build/perception-01
```

Each block reports direction accuracy, outside-head ratings, and guessing count. Raw answers, confidence ratings, control ratings, and setup notes remain in the local `session.json` (owner-readable/writable). No results are uploaded; `.test-build/` is ignored by Git. Preserve the directory if results matter.

Chance accuracy is 50%. Twelve trials per pair/stimulus is an exploratory screen, not a validated clinical or statistical acceptance threshold. Repeat promising conditions in a new session. No per-trial teaching feedback is given, but repeated stimuli can still be learned by tone; high direction accuracy alone does not establish externalization.

| Pattern | Next question |
|---|---|
| Speech/bursts outperform continuous noise | Does temporal structure help the app's actual noise/ambience use case? |
| All Still stimuli fail while external reference works | Compare another ear model/renderer; current rendering/listener match remains suspect. |
| Correct directions but mostly inside-head ratings | Direction discrimination is present; externalization is not established. |
| Lateral sanity checks poor | Check routing, channel handling, headphone placement, and playback settings first. |

## Short independent-renderer comparison

New preparations compare Apple Auto with **already-installed OpenAL Soft**, using its bundled Default HRTF. This is a diagnostic dependency only; the app does not link OpenAL, and no library or third-party HRTF is bundled in this repository. The comparison changes both renderer and generic ear model, so a difference cannot identify which alone caused it.

The prepared session in this workspace is ready:

```bash
python3 Tests/renderer_compare.py listen .test-build/renderer-compare-ready
```

There are **4 lateral checks and 12 front/back trials** (six per renderer). Renderer labels stay hidden until completion. Enter plays; `r` replays at a choice prompt; `q` stops. Same command resumes. Only one listener process per directory. Existing 78-trial results are not modified.

First hear centered mono and the original stereo whisper from [the user-selected video](https://www.youtube.com/watch?v=IUDTlvagjJA), **4:16–4:18**. The latter gets a separate question: does it reproduce the close whisper-at-ear effect? This tests **near-ear proximity**, not elevation, distant externalization, or correct front/back judgment. It receives no spatial processing, EQ, or level normalization; only the same `afplay -v 0.5` playback gain. Start low: the reference's peaks can exceed comparison clips. Set comfortable volume during controls, then keep it fixed.

Both renderers receive the exact exported float mono speech samples at 48 kHz, including identical fades and padding. Positions match the original front/back and ±30° front corners; no motion, room effects, or tracking. Each rendered clip is adjusted by **one scalar shared by both ears**, to a common RMS no greater than the quietest clip. This preserves ear ratios and spectral shape while reducing overall loudness cues. It does not guarantee equal perceived loudness. The unmodified reference is not level-matched.

To prepare another session without downloads or installation:

```bash
python3 Tests/renderer_compare.py prepare .test-build/renderer-compare-02 \
  --previous .test-build/perception-ready \
  --reference .test-build/renderer-reference/reference.wav \
  --openal-prefix /absolute/path/to/installed/openal-soft
```

Requires a little-endian Mac, `clang++`, and an OpenAL Soft prefix containing `include/AL`, `lib/libopenal.dylib`, and `share/openal/hrtf/Default HRTF.mhr`. A process-local config selects full per-source HRTF rendering; no home configuration changes. Preparation refuses an existing destination and refuses a disabled HRTF or unexpected renderer identity. `manifest.json` records identities, hashes, normalization gains, and randomized trials. Do not inspect it or filenames before finishing. `session.json` stores atomic checkpoints; changed audio or manifest blocks resumption. Preparation renders silently and does not play audio.

```bash
python3 Tests/renderer_compare.py report .test-build/renderer-compare-ready
STILL_OPENAL_PREFIX=/absolute/path/to/installed/openal-soft \
  python3 -m unittest discover -s Tests -p 'test_renderer_compare.py' -v
```

The native test verifies enabled HRTF, lateral ear energy/timing, front/back differences after scalar level matching, and invalid-input rejection. Without `STILL_OPENAL_PREFIX`, that native test is explicitly skipped. Six scored trials per renderer are a quick screen, not statistical proof. If neither externalizes, this does not establish that all binaural rendering fails; these are two static generic HRTFs with one dry phrase.

## Signal checks and limits

`SpatialPerception.swift` replaces only the reference emitter's mono samples through the existing `AUDIO_TESTING` offline entry point. Production environment, emitter Auto configuration, geometry, mixer and 0.5 output headroom remain in use. Offline output explicitly targets headphones because manual rendering cannot infer the future route; new `measurements.json` files record this renderer/output choice. All scene generators are muted. Motion, room ambience and head tracking are off. Injected sources bypass scene tone processing. White-noise synthesis uses the production DSP direction-check parameters (80 Hz high-pass, 18 kHz low-pass); it is not mathematically unfiltered white noise.

For each stimulus, exactly the same samples reach every position. Stimuli are matched to 0.02 input RMS before identical half-second leading/trailing silence. Burst silence is included in RMS, so on-burst levels exceed continuous-noise levels. RMS matching does not guarantee equal perceived loudness. No per-direction output gain or spectral normalization is applied. Centered controls bypass spatialization. All playback uses `afplay -v 0.5`; generated output peaks must remain below 0.5 full scale before that gain.

Preparation verifies:

- Sample-for-sample equivalence (relative error < 1e-5) between normal production white-noise reference and injected reference at 48 kHz.
- Exact stationary coordinates for every rendered block.
- Impulse-response interaural levels, cross-correlation lag and seven frequency-response samples at 44.1/48/96 kHz. Lateral sources must favor the expected ear in both energy and lag; front/back and up/down must differ in spectral shape after removing constant gain.
- Identical channels for centered mono, non-silent finite output and bounded peaks.

Measurements live in `audio/measurements.json`. Lag is an estimate from peak cross-correlation (positive means left arrives later); it is not Bluetooth latency. Frequency-response checks establish encoded cues, not biologically correct ear matching or a guarantee of perceived direction. Offline files do not test live app scheduling, Bluetooth latency, motion, authorized personalization, or tracking.

Run runner regression tests without playing sound:

```bash
python3 -m unittest discover -s Tests -p 'test_spatial_perception.py' -v
```

The existing `SpatialRendering` regression now also compares fixed positions explicitly; its separate motion checks remain intact. `bash test-spatial.sh` additionally builds/re-signs the preview and runs live audio smoke tests, so do not use it as a silent diagnostic-preparation command.
