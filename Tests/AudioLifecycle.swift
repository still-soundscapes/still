import AppKit
import AVFoundation
import MediaPlayer
import NoiseDSP

// Deterministic unit & lifecycle tests for AudioModel, SpatialAudioEngine, and ScenePreferences.
// Exercises play(), pause(), syncTimers(), pollPlaybackStatus(), outputRouteChanged(),
// rebuildIfNeeded(), setBackgrounded(), Now Playing, debounced persistence, and error handling.
@main struct AudioLifecycle {
    static func require(_ condition: Bool, _ message: String) throws {
        if !condition {
            throw NSError(domain: "Still.AudioLifecycle", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
        }
    }

    @MainActor static func makeOfflineModel(timer: Int = 0, scene: SoundScene = .veil) -> AudioModel {
        let model = AudioModel()
        model.testOfflineSampleRate = 48000
        model.enableLifecycleInOfflineMode = true
        model.preferences = ScenePreferences(scene: scene, timer: timer)
        return model
    }

    static func rms(of buffer: AVAudioPCMBuffer) -> Double {
        let frames = Int(buffer.frameLength)
        guard frames > 0, let channels = buffer.floatChannelData else { return 0 }
        var energy = 0.0
        for ch in 0..<Int(buffer.format.channelCount) {
            for f in 0..<frames {
                let v = Double(channels[ch][f])
                energy += v * v
            }
        }
        return sqrt(energy / Double(frames * Int(buffer.format.channelCount)))
    }

    // H1: Expired sleep timer + route/device rebuild must NOT cause silent first Play or auto-pause.
    @MainActor static func testH1ExpiredTimerRebuild() throws {
        // Case A: pollPlaybackStatus pauses after expiry, then route change rebuilds.
        do {
            let model = makeOfflineModel(timer: 1)
            defer { model.tearDown() }
            model.play()
            try require(model.playing, "H1-A: initial play must succeed")

            // Render past the 60 s timer (2880 * 1024 / 48000 = 61.44 s).
            for _ in 0..<2880 { _ = try model.renderOffline() }
            model.pollPlaybackStatus()
            try require(!model.playing && model.playbackState == .expired && model.remaining == 0,
                        "H1-A: poll must pause and mark .expired at timer expiry")
            try require(!model.spatialRenderingActive, "H1-A: poll expiry must stop spatialRenderingActive")
            try require(!model.hasCountdownTimer && model.countdownTimerMode == 0 && model.movementTimerInterval == 0,
                        "H1-A: poll expiry must cancel countdown and motion timers")
            let expiredRate = MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] as? Double
            try require(expiredRate == 0.0, "H1-A: poll expiry must set Now Playing rate to 0.0 (got \(String(describing: expiredRate)))")

            model.outputRouteChanged()
            try require(!model.playing, "H1-A: route change stays paused")

            model.play()
            try require(model.playing, "H1-A: first Play after expired timer + route rebuild must start")
            try require(model.remaining >= 59.0, "H1-A: remaining must reset to full timer (got \(model.remaining))")

            var maxRMS = 0.0
            for _ in 0..<48 {
                let buf = try model.renderOffline()
                maxRMS = max(maxRMS, rms(of: buf))
            }
            try require(maxRMS > 0.001, "H1-A: first Play after expired timer + rebuild was silent (rms=\(maxRMS))")

            model.pollPlaybackStatus()
            try require(model.playing, "H1-A: poll after restart must NOT auto-pause")
            try require(model.remaining > 55.0, "H1-A: restarted timer must count down from full duration (got \(model.remaining))")
        }

        // Case B: route change fires directly after timer finishes before pollPlaybackStatus runs.
        do {
            let model = makeOfflineModel(timer: 1)
            defer { model.tearDown() }
            model.play()
            for _ in 0..<2880 { _ = try model.renderOffline() }

            model.outputRouteChanged()
            try require(!model.playing && model.playbackState == .expired, "H1-B: route change preserves .expired state")

            model.play()
            try require(model.playing && model.remaining >= 59.0, "H1-B: Play after expiry + direct route change must reset timer")

            var maxRMS = 0.0
            for _ in 0..<48 {
                let buf = try model.renderOffline()
                maxRMS = max(maxRMS, rms(of: buf))
            }
            try require(maxRMS > 0.001, "H1-B: Play must be audible (rms=\(maxRMS))")
            model.pollPlaybackStatus()
            try require(model.playing, "H1-B: poll must not auto-pause")
        }

        print("PASS H1 expired timer + route rebuild Play produces audio without auto-pause")
    }

    // M-R1: A configuration/route rebuild in the window between timer expiry and the next poll
    // must transition to paused instead of silently restarting a new full sleep timer.
    @MainActor static func testMR1ExpiredRebuildWhilePlayingDoesNotRestart() throws {
        let model = makeOfflineModel(timer: 1)
        defer { model.tearDown() }

        model.play()
        try require(model.playing, "M-R1: initial play must succeed")

        // Render past the 60 s timer WITHOUT polling, so model.playing is still true.
        for _ in 0..<2880 { _ = try model.renderOffline() }
        try require(model.playing, "M-R1: model.playing still true before poll")

        // Simulate AVAudioEngineConfigurationChange / iosHardwareFormatChanged rebuild.
        model.rebuildIfNeeded()
        try require(!model.playing, "M-R1: rebuild after expiry must pause instead of restarting")
        try require(!model.spatialRenderingActive && model.audioEngine.engine == nil,
                    "M-R1: rebuild after expiry must leave engine torn down and silent")
        try require(model.remaining == 0, "M-R1: remaining must be 0 after expiry rebuild")
        try require(!model.hasCountdownTimer && model.countdownTimerMode == 0 && model.movementTimerInterval == 0,
                    "M-R1: timers must be stopped after expiry rebuild")
        let rate = MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] as? Double
        try require(rate == 0.0, "M-R1: Now Playing must reflect paused state (rate=\(String(describing: rate)))")

        // Explicit user Play afterwards must start a fresh full timer and produce sound.
        model.play()
        try require(model.playing && model.remaining >= 59.0,
                    "M-R1: explicit Play after expiry rebuild must reset to full timer (remaining=\(model.remaining))")
        var maxRMS = 0.0
        for _ in 0..<48 {
            maxRMS = max(maxRMS, rms(of: try model.renderOffline()))
        }
        try require(maxRMS > 0.001, "M-R1: explicit Play must be audible (rms=\(maxRMS))")
        model.pollPlaybackStatus()
        try require(model.playing && model.remaining > 55.0, "M-R1: fresh timer must continue playing")

        print("PASS M-R1 rebuild in pre-poll expiry window pauses cleanly; subsequent Play starts fresh full timer")
    }

    // M1: Switching timer to "Keep playing" while playing must invalidate the 1 Hz poll.
    @MainActor static func testM1KeepPlayingStopsCountdownTimer() throws {
        let model = makeOfflineModel(timer: 15)
        defer { model.tearDown() }

        model.play()
        try require(model.hasCountdownTimer && model.countdownTimerMode == 1,
                    "M1: foreground timed playback must schedule 1 Hz poll")

        model.setTimer(0)
        try require(model.playing, "M1: switching to Keep playing must keep playing")
        try require(!model.hasCountdownTimer && model.countdownTimerMode == 0,
                    "M1: switching to Keep playing must invalidate 1 Hz countdown timer")

        // Also verify background one-shot -> Keep playing -> timed transition.
        model.setBackgrounded(true)
        model.setTimer(15)
        try require(model.hasCountdownTimer && model.countdownTimerMode == 2,
                    "M1: background timed playback must schedule one-shot")
        try require(abs((model.countdownOneShotDelay ?? 0) - 901.0) < 2.0,
                    "M1: background 15m one-shot delay expected ~901s, got \(String(describing: model.countdownOneShotDelay))")

        model.setTimer(30)
        try require(model.hasCountdownTimer && model.countdownTimerMode == 2,
                    "M1: changing background timer 15m->30m must keep one-shot mode")
        try require(abs((model.countdownOneShotDelay ?? 0) - 1801.0) < 2.0,
                    "M1: background 30m one-shot delay expected ~1801s, got \(String(describing: model.countdownOneShotDelay))")

        model.setTimer(0)
        try require(!model.hasCountdownTimer && model.countdownTimerMode == 0,
                    "M1: background Keep playing must invalidate one-shot timer")

        print("PASS M1 switching to Keep playing invalidates countdown timer in foreground & background")
    }

    // M2: Background one-shot must use fresh DSP remaining, and pause() must refresh remaining.
    @MainActor static func testM2BackgroundOneShotRefreshesRemaining() throws {
        let model = makeOfflineModel(timer: 1)
        defer { model.tearDown() }

        model.play()
        model.setBackgrounded(true)
        try require(model.countdownTimerMode == 2, "M2: entered background one-shot mode")
        try require(abs((model.countdownOneShotDelay ?? 0) - 61.0) < 1.5,
                    "M2: initial one-shot should be ~61s")

        // Render 20 seconds of audio while backgrounded (938 * 1024 / 48000 ≈ 20.01 s).
        for _ in 0..<938 { _ = try model.renderOffline() }

        // Pause from lock screen: remaining must refresh from DSP (~40 s), not stay stale at 60 s.
        model.pause(immediate: true)
        try require(model.remaining > 38.0 && model.remaining < 42.0,
                    "M2: pause() must refresh remaining from DSP (~40s), got \(model.remaining)")
        try require(!model.hasCountdownTimer && model.countdownTimerMode == 0,
                    "M2: pause must clear countdown timer")

        // Resume while still backgrounded: one-shot must schedule ~41 s, NOT stale 61 s.
        model.play()
        try require(model.countdownTimerMode == 2, "M2: resumed in background one-shot mode")
        let resumedDelay = model.countdownOneShotDelay ?? 0
        try require(resumedDelay > 39.0 && resumedDelay < 43.0,
                    "M2: resumed one-shot fireIn must use fresh remaining (~41s), got \(resumedDelay)")

        // Transition to foreground, render 10 s without polling so Swift `remaining` stays stale,
        // then enter background: syncTimers() must refresh directly from DSP before computing fireIn.
        model.setBackgrounded(false)
        let staleBeforeBackground = model.remaining
        for _ in 0..<469 { _ = try model.renderOffline() }
        try require(abs(model.remaining - staleBeforeBackground) < 1e-6,
                    "M2: remaining should still be stale before entering background")
        model.setBackgrounded(true)
        let secondDelay = model.countdownOneShotDelay ?? 0
        try require(secondDelay > 29.0 && secondDelay < 33.0,
                    "M2: entering background must compute fireIn from fresh DSP (~31s), got \(secondDelay)")

        // Render past the remaining ~30 s without polling, then re-enter background:
        // syncTimers() must immediately catch expiry, cancel countdown timer, and update Now Playing.
        model.setBackgrounded(false)
        for _ in 0..<1500 { _ = try model.renderOffline() }
        model.setBackgrounded(true)
        try require(!model.playing && model.playbackState == .expired && !model.spatialRenderingActive,
                    "M2: background sync after expiry must pause cleanly into .expired")
        try require(!model.hasCountdownTimer && model.countdownTimerMode == 0 && model.movementTimerInterval == 0,
                    "M2: background sync after expiry must clear countdown and motion timers")
        let bgRate = MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] as? Double
        try require(bgRate == 0.0, "M2: background expiry must update Now Playing rate to 0.0")

        print("PASS M2 pause() and background one-shot refresh remaining from DSP (\(resumedDelay)s, \(secondDelay)s)")
    }

    // M3: Starting in background (Siri/Shortcuts/Control Center) must sync isBackgrounded in play().
    @MainActor static func testM3BackgroundLaunchOptimization() throws {
        let model = makeOfflineModel(timer: 15)
        defer { model.tearDown() }

        // Simulate app launched straight into background without didEnterBackgroundNotification.
        model.backgroundStateProvider = { true }
        model.play()

        try require(model.countdownTimerMode == 2,
                    "M3: background play() must use one-shot countdown (mode 2), got \(model.countdownTimerMode)")
        try require(abs(model.movementTimerInterval - (1.0 / 6.0)) < 1e-6,
                    "M3: background play() must use 6 Hz motion timer, got \(model.movementTimerInterval)")

        // Render 10 seconds offline, then transition to foreground.
        for _ in 0..<469 { _ = try model.renderOffline() }
        model.backgroundStateProvider = { false }
        model.setBackgrounded(false)
        try require(model.countdownTimerMode == 1, "M3: foreground must switch to 1 Hz countdown")
        try require(abs(model.movementTimerInterval - (1.0 / 15.0)) < 1e-6, "M3: foreground must switch to 15 Hz motion")
        try require(model.remaining < 892.0 && model.remaining > 888.0,
                    "M3: returning to foreground must refresh remaining (~890s), got \(model.remaining)")

        // Calling setBackgrounded(false) again while already foreground must still refresh remaining (no early-return skip).
        for _ in 0..<469 { _ = try model.renderOffline() }
        model.setBackgrounded(false)
        try require(model.remaining < 882.0 && model.remaining > 878.0,
                    "M3: setBackgrounded(false) must still poll remaining even if already false (got \(model.remaining))")

        print("PASS M3 background launch syncs one-shot/6Hz timers and foreground refresh")
    }

    // M4: Init seeds outputDeviceID without route-change pause and does NOT claim Now Playing before play().
    @MainActor static func testM4NoNowPlayingBeforePlay() throws {
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = nil
        #if os(macOS)
        center.playbackState = .stopped
        #endif

        let model = makeOfflineModel(timer: 15)
        defer { model.tearDown() }

        try require(!model.hasClaimedNowPlaying, "M4: init must not claim Now Playing")
        try require(center.nowPlayingInfo == nil, "M4: init must not set nowPlayingInfo")
        try require(!model.audioEngine.queryOutputRoute().deviceChanged,
                    "M4: outputDeviceID must be seeded during init so first query reports no change")

        // Changing scene/timer or receiving route change before ever playing must still not claim Now Playing.
        model.preferences.scene = .cabin
        model.setTimer(30)
        model.outputRouteChanged()
        try require(!model.hasClaimedNowPlaying && center.nowPlayingInfo == nil,
                    "M4: pre-play preference/route changes must not claim Now Playing")

        // First real Play claims Now Playing.
        model.play()
        try require(model.hasClaimedNowPlaying, "M4: play() must claim Now Playing")
        try require(center.nowPlayingInfo != nil, "M4: play() must publish nowPlayingInfo")

        print("PASS M4 outputDeviceID seeded on init and Now Playing unclaimed until first Play")
    }

    // L5: Slider drags debounce UserDefaults persistence (~300 ms) and flush on pause/background.
    @MainActor static func testL5DebouncedPreferencesPersistence() async throws {
        let model = makeOfflineModel(timer: 0, scene: .veil)
        defer { model.tearDown() }
        model.preferences = ScenePreferences(scene: .veil, controls: [.veil: SceneControls(primary: 0.5, secondary: 0.5)])
        model.flushPreferences()

        // Ensure baseline is stored in UserDefaults.
        model.preferences.scene = .cabin
        model.preferences.scene = .veil
        let baseline = ScenePreferences.load()
        try require(abs(baseline.activeControls.primary - 0.5) < 1e-9, "L5: baseline persisted")

        // Rapid slider drag updates must NOT synchronously write UserDefaults, while updating live v3 audio.
        try model.startOffline(sampleRate: 48000)
        defer { model.finishOffline() }
        func highFreqTilt(blocks: Int) throws -> Double {
            var total = 0.0, high = 0.0, prev = 0.0
            for block in 0..<blocks {
                let buf = try model.renderOffline()
                if block < 12 { continue }
                for f in 0..<Int(buf.frameLength) {
                    let s = 0.5 * (Double(buf.floatChannelData![0][f]) + Double(buf.floatChannelData![1][f]))
                    let diff = s - prev
                    prev = s
                    total += s * s
                    high += diff * diff
                }
            }
            return 10 * log10(high / max(total, 1e-20))
        }
        model.preferences.activeControls.primary = 0.05
        let darkTilt = try highFreqTilt(blocks: 36)
        model.preferences.activeControls.primary = 0.5
        model.flushPreferences()
        for step in 1...10 {
            model.preferences.activeControls.primary = Double(step) * 0.095
        }
        try require(model.pendingPreferencesPersist, "L5: slider drag must defer persistence")
        let stillBaseline = ScenePreferences.load()
        try require(abs(stillBaseline.activeControls.primary - 0.5) < 1e-9,
                    "L5: slider drag must debounce UserDefaults writes instead of writing synchronously")
        let brightTilt = try highFreqTilt(blocks: 36)
        try require(brightTilt > darkTilt + 3.0,
                    "L5: live v3 audio must brighten immediately before 300 ms persistence debounce (dark=\(darkTilt) dB, bright=\(brightTilt) dB)")

        // Pausing flushes pending preference edits immediately.
        try require(model.pendingPreferencesPersist, "L5: preferences must still be pending immediately before pause()")
        model.pause(immediate: true)
        try require(!model.pendingPreferencesPersist, "L5: pause() must flush pending preferences")
        let afterPause = ScenePreferences.load()
        try require(abs(afterPause.activeControls.primary - 0.95) < 1e-9,
                    "L5: flushed primary value must be 0.95, got \(afterPause.activeControls.primary)")

        // Backgrounding also flushes pending preference edits immediately.
        model.preferences.activeControls.secondary = 0.22
        try require(model.pendingPreferencesPersist, "L5: secondary drag must defer persistence")
        model.setBackgrounded(true)
        try require(!model.pendingPreferencesPersist, "L5: setBackgrounded(true) must flush pending preferences")
        try require(abs(ScenePreferences.load().activeControls.secondary - 0.22) < 1e-9,
                    "L5: background flush must persist 0.22")

        // Natural ~300 ms debounce timer persists without explicit flush.
        model.preferences.activeControls.secondary = 0.84
        try require(model.pendingPreferencesPersist, "L5: drag schedules debounce timer")
        try await Task.sleep(nanoseconds: 450_000_000)
        try require(!model.pendingPreferencesPersist, "L5: debounce timer must flush after ~300 ms")
        try require(abs(ScenePreferences.load().activeControls.secondary - 0.84) < 1e-9,
                    "L5: debounced write must persist 0.84")

        print("PASS L5 slider drags debounce UserDefaults writes with immediate live audio and lifecycle flush")
    }

    // L8: Localized error strings and distinct alert titles for start failure vs media reset.
    @MainActor static func testL8LocalizedErrorsAndTitles() throws {
        let model = makeOfflineModel()
        defer { model.tearDown() }

        // Force start failure via invalid offline sample rate.
        model.testOfflineSampleRate = -1
        model.play()
        try require(!model.playing, "L8: invalid sample rate must fail play")
        try require(model.activeError == .startFailed, "L8: expected .startFailed")
        try require(model.errorTitle == String(localized: "Audio couldn’t start"),
                    "L8: unexpected start-failure title: \(model.errorTitle)")
        try require(model.error == String(localized: "Check your headphones or output device, then press Play again."),
                    "L8: unexpected start-failure message: \(String(describing: model.error))")

        // Media services reset produces distinct alert title & message.
        model.triggerResetMediaForTesting()
        try require(model.activeError == .mediaReset, "L8: expected .mediaReset")
        try require(model.errorTitle == String(localized: "Audio paused"),
                    "L8: unexpected media-reset title: \(model.errorTitle)")
        try require(model.error == String(localized: "Audio restarted on your device. Press Play to continue."),
                    "L8: unexpected media-reset message: \(String(describing: model.error))")

        model.error = nil
        try require(model.error == nil && model.activeError == nil, "L8: clearing error must clear activeError")

        print("PASS L8 localized errors and distinct start-failure vs media-reset titles")
    }

    // L9: Now Playing artwork renders asynchronously AFTER engine.start() and caches per scene.
    @MainActor static func testL9AsyncArtworkAfterStart() async throws {
        let model = makeOfflineModel(scene: .veil)
        defer { model.tearDown() }

        var callCount = 0
        var engineRunningAtRender = false
        model.nowPlayingArtworkProvider = { _ in
            callCount += 1
            engineRunningAtRender = model.audioEngine.isRunning
            let size = NSSize(width: 16, height: 16)
            return MPMediaItemArtwork(boundsSize: size) { _ in NSImage(size: size) }
        }

        model.play()
        try require(model.playing && model.audioEngine.isRunning, "L9: engine must be running after play()")
        try require(callCount == 0, "L9: artwork provider must NOT run synchronously during play()/engine.start()")

        try await Task.sleep(nanoseconds: 50_000_000)
        try require(callCount == 1, "L9: artwork provider must run asynchronously after start (calls=\(callCount))")
        try require(engineRunningAtRender, "L9: engine must already be running when artwork renders")

        // Pause and play same scene again: served from cache without invoking provider again.
        model.pause(immediate: true)
        model.play()
        try await Task.sleep(nanoseconds: 50_000_000)
        try require(callCount == 1, "L9: cached artwork must be reused without re-rendering (calls=\(callCount))")

        print("PASS L9 artwork renders asynchronously after engine.start() and caches per scene")
    }

    // Nits: h:mm:ss countdown formatting >= 60 min & lenient ScenePreferences decode.
    @MainActor static func testNitsCountdownAndLenientPrefs() throws {
        try require(AudioModel.formatCountdown(0) == "0:00", "Countdown 0s")
        try require(AudioModel.formatCountdown(59) == "0:59", "Countdown 59s")
        try require(AudioModel.formatCountdown(900) == "15:00", "Countdown 15m")
        try require(AudioModel.formatCountdown(3599) == "59:59", "Countdown 59m59s")
        try require(AudioModel.formatCountdown(3600) == "1:00:00", "Countdown 60m")
        try require(AudioModel.formatCountdown(3661) == "1:01:01", "Countdown 1h1m1s")
        try require(AudioModel.formatCountdown(28800) == "8:00:00", "Countdown 8h")

        let model = makeOfflineModel(timer: 480)
        defer { model.tearDown() }
        try require(model.countdown.contains("8:00:00") && !model.countdown.contains("480:00"),
                    "480m countdown must use h:mm:ss, got: \(model.countdown)")

        // Lenient ScenePreferences decode: unknown scene falls back to .veil while preserving all other fields.
        let json = """
        {"scene":"future_thunder","timer":60,"headTracking":false,"controlsByScene":{"cabin":{"primary":0.8,"secondary":0.2}}}
        """
        UserDefaults.standard.set(Data(json.utf8), forKey: ScenePreferences.key)
        let decoded = ScenePreferences.load()
        try require(decoded.scene == .veil, "Lenient decode: unknown scene must fall back to .veil")
        try require(decoded.timer == 60, "Lenient decode: timer must be preserved (got \(decoded.timer))")
        try require(decoded.headTracking == false, "Lenient decode: headTracking must be preserved")
        try require(abs(decoded.controls(for: .cabin).primary - 0.8) < 1e-9 &&
                    abs(decoded.controls(for: .cabin).secondary - 0.2) < 1e-9,
                    "Lenient decode: per-scene controls must be preserved")

        print("PASS countdown h:mm:ss formatting and lenient ScenePreferences decode")
    }

    // Regression: explicit setTimer(30) when already at 30 resets partial countdown to full 1800s.
    @MainActor static func testExplicitSameDurationTimerResets() throws {
        let model = makeOfflineModel(timer: 30)
        defer { model.tearDown() }
        model.play()
        for _ in 0..<938 { _ = try model.renderOffline() } // ~20s elapsed
        model.pause(immediate: true)
        try require(model.remaining < 1790.0 && model.remaining > 1770.0,
                    "Expected ~1780s remaining before reset, got \(model.remaining)")
        model.setTimer(30)
        try require(abs(model.remaining - 1800.0) < 0.5,
                    "Explicit setTimer(30) must reset countdown to 1800s, got \(model.remaining)")
        print("PASS explicit setTimer with unchanged duration resets leftover countdown")
    }

    // Regression: resetMedia() preserves active sleep timer countdown across media services reset.
    @MainActor static func testResetMediaPreservesTimer() throws {
        let model = makeOfflineModel(timer: 1)
        defer { model.tearDown() }
        model.play()
        for _ in 0..<1875 { _ = try model.renderOffline() } // ~40s elapsed -> ~20s left
        model.triggerResetMediaForTesting()
        try require(!model.playing && model.activeError == .mediaReset, "resetMedia pauses with .mediaReset")
        try require(model.remaining > 18.0 && model.remaining < 22.0,
                    "resetMedia must preserve ~20s remaining, got \(model.remaining)")
        try require(model.play(), "Replay after resetMedia must succeed")
        for _ in 0..<1100 { _ = try model.renderOffline() } // ~23.5s -> past remaining ~20s
        let end = try model.renderOffline()
        var energy = 0.0
        for ch in 0..<2 {
            for f in 0..<Int(end.frameLength) {
                let s = Double(end.floatChannelData![ch][f])
                energy += s * s
            }
        }
        try require(energy < 1e-8, "Timer must finish after preserved ~20s, not restart full 60s (energy=\(energy))")
        print("PASS resetMedia preserves remaining sleep timer countdown")
    }

    // Regression: interruption after expiry or followed by explicit Pause never auto-resumes.
    @MainActor static func testInterruptionRecoveryGuards() throws {
        // Case A: interruption began after DSP expiry (before poll) -> shouldResume must stay paused.
        do {
            let model = makeOfflineModel(timer: 1)
            defer { model.tearDown() }
            model.play()
            for _ in 0..<2880 { _ = try model.renderOffline() } // past 60s expiry
            model.handleInterruptionForTesting(began: true)
            model.handleInterruptionForTesting(began: false, shouldResume: true)
            try require(!model.playing && model.remaining == 0,
                        "Interruption after expiry must NOT auto-resume or restart timer")
        }
        // Case B: explicit pause during interruption clears resumeAfterInterruption.
        do {
            let model = makeOfflineModel(timer: 15)
            defer { model.tearDown() }
            model.play()
            model.handleInterruptionForTesting(began: true)
            try require(model.playbackState == .interrupted(resumeOnEnd: true), "Interruption began captures resume intent")
            model.pause(immediate: true)
            try require(model.playbackState == .idle, "Explicit pause during interruption transitions to .idle")
            model.handleInterruptionForTesting(began: false, shouldResume: true)
            try require(!model.playing && model.playbackState == .idle, "Explicit pause during interruption must cancel auto-resume")
        }
        // Case C: normal interruption during active playback auto-resumes when shouldResume=true.
        do {
            let model = makeOfflineModel(timer: 15)
            defer { model.tearDown() }
            model.play()
            model.handleInterruptionForTesting(began: true)
            model.handleInterruptionForTesting(began: false, shouldResume: true)
            try require(model.playing, "Active uninterrupted playback should resume when shouldResume=true")
        }
        // Case D: reversed notification order (interruption ended arrives BEFORE route-change notification)
        // must NOT auto-resume on built-in speaker; explicit Play afterward succeeds on speaker.
        do {
            let model = makeOfflineModel(timer: 15)
            defer { model.tearDown() }
            var reportedLoss = false
            model.testRouteQueryOverride = {
                ("Headphones", false, false)
            }
            try require(model.play(), "Initial headphone play succeeds")
            model.handleInterruptionForTesting(began: true)
            model.testRouteQueryOverride = {
                let first = !reportedLoss
                reportedLoss = true
                return ("Speaker", first, true)
            }
            model.handleInterruptionForTesting(began: false, shouldResume: true)
            try require(!model.playing, "Auto-resume must abort when private route was lost")
            try require(model.activeError == nil, "Route-loss abort must not surface start error")
            try require(model.isBuiltInSpeaker, "Route state must reflect built-in speaker")
            try require(model.play(), "Explicit Play on speaker must still succeed")
            try require(model.playing, "Explicit Play resumes on speaker")
        }
        print("PASS interruption recovery guards (expired timer, explicit pause, normal resume, route-loss order)")
    }

    // Regression: smooth pause preserves high-volume cushion so gain never surges before fading out,
    // even if system volume crosses the threshold during the fade.
    @MainActor static func testPausePreservesVolumeCushion() throws {
        let model = makeOfflineModel(timer: 0, scene: .veil)
        defer { model.tearDown() }
        model.play()
        model.setCushionTriggerVolumeForTesting(0.80)
        model.setHighVolumeCushionForTesting(true)
        model.send(updateNowPlaying: false)
        for _ in 0..<60 { _ = try model.renderOffline() }
        var settledRMS = 0.0
        for _ in 0..<10 { settledRMS += rms(of: try model.renderOffline()) }
        settledRMS /= 10.0

        model.pause(immediate: false)
        try require(model.playbackState == .fadingOut(cushioned: true), "Smooth pause must enter .fadingOut(cushioned: true)")
        model.pause(immediate: false)
        try require(model.playbackState == .fadingOut(cushioned: true), "Repeated smooth pause must keep .fadingOut(cushioned: true)")
        try require(model.highVolumeCushionActive, "Smooth pause must keep cushion active during fade-out")
        model.handleSystemVolumeChangeForTesting(0.40)
        model.handleSystemVolumeChangeForTesting(0.95)
        model.releaseVolumeCushion()
        try require(model.highVolumeCushionActive, "Volume changes and manual release must not drop cushion during pause fade")
        var maxFadeRMS = 0.0
        for _ in 0..<30 {
            maxFadeRMS = max(maxFadeRMS, rms(of: try model.renderOffline()))
        }
        try require(maxFadeRMS <= settledRMS * 1.25,
                    "Smooth pause surged above cushioned level (settled=\(settledRMS), maxFade=\(maxFadeRMS))")
        print("PASS smooth pause preserves high-volume cushion without gain surge")
    }

    // Regression: iOS private-route loss helper & nearestTimer bounds.
    @MainActor static func testRouteLossAndNearestTimer() throws {
        let headphones = SpatialAudioEngine.OutputRouteDescriptor(portSignature: ["Headphones:hp1"], hasNonSpeakerOutput: true)
        let airpods = SpatialAudioEngine.OutputRouteDescriptor(portSignature: ["BluetoothA2DP:ap1"], hasNonSpeakerOutput: true)
        let speaker = SpatialAudioEngine.OutputRouteDescriptor(portSignature: ["Speaker:sp1"], hasNonSpeakerOutput: false)
        let empty = SpatialAudioEngine.OutputRouteDescriptor(portSignature: [], hasNonSpeakerOutput: false)

        try require(SpatialAudioEngine.didLosePrivateRoute(previous: headphones, current: speaker), "hp->speaker")
        try require(SpatialAudioEngine.didLosePrivateRoute(previous: headphones, current: empty), "hp->empty")
        try require(SpatialAudioEngine.didLosePrivateRoute(previous: headphones, current: airpods), "hp->airpods")
        try require(!SpatialAudioEngine.didLosePrivateRoute(previous: speaker, current: headphones), "speaker->hp")
        try require(!SpatialAudioEngine.didLosePrivateRoute(previous: headphones, current: headphones), "hp->hp")
        try require(!SpatialAudioEngine.didLosePrivateRoute(previous: nil, current: speaker), "nil->speaker")

        try require(ScenePreferences.nearestTimer(for: Int.min) == 0, "Int.min safe")
        try require(ScenePreferences.nearestTimer(for: -5) == 0, "negative -> 0")
        try require(ScenePreferences.nearestTimer(for: 0) == 0, "0 -> 0")
        for m in [1, 5, 7, 15, 22] {
            try require(ScenePreferences.nearestTimer(for: m) == 15, "\(m) must snap to 15, never 0")
        }
        try require(ScenePreferences.nearestTimer(for: 45) == 30 || ScenePreferences.nearestTimer(for: 45) == 60, "45 snaps to positive preset")
        try require(ScenePreferences.nearestTimer(for: 9999) == 480, "9999 clamps to 480")
        let model = makeOfflineModel(timer: 0)
        defer { model.tearDown() }
        model.setTimer(5)
        try require(model.preferences.timer == 15, "setTimer(5) must use nearestTimer -> 15, never 0")
        print("PASS route-loss detection and nearestTimer safety")
    }

    // Regression: direct configuration rebuild during post-expiry or mid-fade stop delay,
    // and preserving .expired across media reset after route teardown.
    @MainActor static func testRebuildAndMediaResetStateTransitions() throws {
        // Case 1: poll expiry schedules delayed stop task; direct rebuildIfNeeded() cancels it and cleans up.
        do {
            let model = makeOfflineModel(timer: 1)
            defer { model.tearDown() }
            model.play()
            for _ in 0..<2880 { _ = try model.renderOffline() }
            model.pollPlaybackStatus()
            try require(model.playbackState == .expired && model.hasPendingStopTask,
                        "Expected .expired with pending stopTask after poll expiry")
            model.rebuildIfNeeded()
            try require(model.playbackState == .expired && !model.hasPendingStopTask && model.audioEngine.engine == nil,
                        "Direct expired rebuild must cancel stopTask, preserve .expired, and tear down engine")
            try require(!model.hasCountdownTimer && model.countdownTimerMode == 0 && model.movementTimerInterval == 0,
                        "Direct expired rebuild must leave timers stopped")
            let rate = MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] as? Double
            try require(rate == 0.0, "Direct expired rebuild must keep Now Playing rate at 0.0")
            try require(model.play() && model.remaining >= 59.0, "Explicit Play after direct expired rebuild starts fresh timer")
            var maxRMS = 0.0
            for _ in 0..<24 { maxRMS = max(maxRMS, rms(of: try model.renderOffline())) }
            try require(maxRMS > 0.001, "Explicit Play after direct expired rebuild must produce audio")
        }

        // Case 2: expiry -> route rebuild -> media reset preserves .expired so background Play resets full timer.
        do {
            let model = makeOfflineModel(timer: 1)
            defer { model.tearDown() }
            model.play()
            for _ in 0..<2880 { _ = try model.renderOffline() }
            model.outputRouteChanged()
            try require(model.playbackState == .expired && model.audioEngine.engine == nil,
                        "Expected .expired with torn-down engine after expiry + route change")
            model.triggerResetMediaForTesting()
            try require(model.playbackState == .expired && model.activeError == .mediaReset,
                        "Media reset must preserve existing .expired state when engine is already torn down")
            model.backgroundStateProvider = { true }
            try require(model.play() && model.playing && model.remaining >= 59.0,
                        "Background Play after expiry -> route rebuild -> media reset must reset timer")
            let delay = model.countdownOneShotDelay ?? 0
            try require(delay > 59.0 && delay < 63.0,
                        "Background one-shot delay must be ~61s, not 2s (got \(delay))")
        }

        // Case 3: mid-fade rebuild clears pending stopTask, cushion, and transitions .fadingOut -> .idle.
        do {
            let model = makeOfflineModel(timer: 0)
            defer { model.tearDown() }
            model.play()
            model.setCushionTriggerVolumeForTesting(0.80)
            model.setHighVolumeCushionForTesting(true)
            model.pause(immediate: false)
            try require(model.playbackState == .fadingOut(cushioned: true) && model.hasPendingStopTask,
                        "Expected .fadingOut(cushioned: true) with pending stopTask")
            model.rebuildIfNeeded()
            try require(model.playbackState == .idle && !model.hasPendingStopTask && !model.highVolumeCushionActive && model.audioEngine.engine == nil,
                        "Mid-fade rebuild must cancel stopTask, drop cushion, enter .idle, and tear down engine")
        }
        print("PASS rebuild during expiry/mid-fade and media reset preserving .expired")
    }

    @MainActor final class MockAudioSession: AudioSessionControlling {
        private(set) var isActive = false
        var outputVolume: Float = 0.5
        var failNextActivate = false
        var failNextDeactivate = false
        private(set) var activateCount = 0
        private(set) var deactivateCount = 0
        private(set) var failedDeactivateCount = 0
        private(set) var externalDeactivateCount = 0
        private(set) var requestedBufferDurations: [TimeInterval] = []

        func activate(preferredBufferDuration: TimeInterval) throws {
            requestedBufferDurations.append(preferredBufferDuration)
            if failNextActivate {
                failNextActivate = false
                throw NSError(domain: "Still.MockSession", code: 1)
            }
            activateCount += 1
            isActive = true
        }

        func setPreferredBufferDuration(_ duration: TimeInterval) {
            requestedBufferDurations.append(duration)
        }

        func deactivate() {
            guard isActive else { return }
            if failNextDeactivate {
                failNextDeactivate = false
                failedDeactivateCount += 1
                return
            }
            isActive = false
            deactivateCount += 1
        }

        func markExternallyDeactivated() {
            isActive = false
            externalDeactivateCount += 1
        }
    }

    @MainActor private static func waitUntil(timeoutMs: Int = 500, condition: () -> Bool) async -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + Double(timeoutMs) / 1000.0
        while !condition() {
            if ProcessInfo.processInfo.systemUptime >= deadline { return false }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        return true
    }

    // Root-cause invariant test: every non-playing path routes through haltPlayback and
    // keeps audio session activation, stopTask, cushion, and .expired state synchronized.
    @MainActor static func testAudioSessionAndStopTaskInvariants() async throws {
        // 1. High-volume headphone cushioning, buffer duration scaling, repeated smooth Pause,
        // and real delayed stopTask completion.
        do {
            let session = MockAudioSession()
            session.outputVolume = 0.85
            let model = makeOfflineModel(timer: 0)
            defer { model.tearDown() }
            model.audioSession = session
            model.stopFadeDurationNanoseconds = 30_000_000
            model.testRouteQueryOverride = { ("Headphones", false, false) }

            try require(model.play(), "Mock session play must succeed")
            try require(model.playbackState == .playing(cushioned: true) && session.isActive,
                        "High-volume headphones must activate cushioned session")
            model.setBackgrounded(true)
            model.setBackgrounded(false)
            try require(session.requestedBufferDurations.suffix(2) == [0.0853, 0.0464],
                        "Background transitions must scale preferred IO buffer duration")

            model.pause(immediate: false)
            try require(model.playbackState == .fadingOut(cushioned: true) && model.hasPendingStopTask && session.isActive,
                        "Smooth pause keeps session active while fading")
            model.pause(immediate: false)
            try require(model.playbackState == .fadingOut(cushioned: true) && model.hasPendingStopTask && session.isActive,
                        "Repeated smooth pause preserves fade task and session")

            try require(await waitUntil { !model.hasPendingStopTask },
                        "Completed stopTask must finish within timeout")
            try require(model.playbackState == .idle && !model.hasPendingStopTask && !model.highVolumeCushionActive,
                        "Completed stopTask must clear handle, cushion, and transition to .idle")
            try require(!session.isActive && session.deactivateCount == 1,
                        "Completed stopTask must deactivate audio session exactly once")
        }

        // 2. Poll expiry -> delayed stopTask completion leaves .expired with deactivated session.
        do {
            let session = MockAudioSession()
            let model = makeOfflineModel(timer: 1)
            defer { model.tearDown() }
            model.audioSession = session
            model.stopFadeDurationNanoseconds = 30_000_000

            try require(model.play() && session.isActive, "Play activates session")
            for _ in 0..<2880 { _ = try model.renderOffline() }
            model.pollPlaybackStatus()
            try require(model.playbackState == .expired && model.hasPendingStopTask && session.isActive,
                        "Poll expiry schedules delayed stop")
            try require(await waitUntil { !model.hasPendingStopTask },
                        "Post-expiry stopTask must finish within timeout")
            try require(model.playbackState == .expired && !model.hasPendingStopTask && !session.isActive,
                        "Post-expiry stopTask must preserve .expired, clear handle, and deactivate session")
            let rate = MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] as? Double
            try require(rate == 0.0, "Post-expiry Now Playing rate must remain 0.0")
        }

        // 3. Poll expiry -> immediate rebuildIfNeeded() cancels stopTask and deactivates session immediately.
        do {
            let session = MockAudioSession()
            let model = makeOfflineModel(timer: 1)
            defer { model.tearDown() }
            model.audioSession = session

            try require(model.play() && session.isActive, "Play activates session")
            for _ in 0..<2880 { _ = try model.renderOffline() }
            model.pollPlaybackStatus()
            try require(model.hasPendingStopTask && session.isActive, "Expected active stopTask and session")
            model.rebuildIfNeeded()
            try require(model.playbackState == .expired && !model.hasPendingStopTask && !session.isActive,
                        "Expired rebuildIfNeeded() must cancel stopTask and deactivate session immediately")
        }

        // 4. Mid-fade .fadingOut(cushioned: true) -> rebuildIfNeeded() cancels stopTask, drops cushion, deactivates session.
        do {
            let session = MockAudioSession()
            session.outputVolume = 0.85
            let model = makeOfflineModel(timer: 0)
            defer { model.tearDown() }
            model.audioSession = session
            model.testRouteQueryOverride = { ("Headphones", false, false) }

            try require(model.play() && session.isActive, "Play activates session")
            model.pause(immediate: false)
            try require(model.playbackState == .fadingOut(cushioned: true) && session.isActive, "Expected cushioned fade")
            model.rebuildIfNeeded()
            try require(model.playbackState == .idle && !model.hasPendingStopTask && !model.highVolumeCushionActive && !session.isActive,
                        "Mid-fade rebuild must cancel stopTask, drop cushion, and deactivate session")
        }

        // 5. Expiry -> route rebuild -> failed session activation preserves .expired -> retry resets full timer.
        do {
            let session = MockAudioSession()
            let model = makeOfflineModel(timer: 1)
            defer { model.tearDown() }
            model.audioSession = session

            try require(model.play() && session.isActive, "Play activates session")
            for _ in 0..<2880 { _ = try model.renderOffline() }
            model.outputRouteChanged()
            try require(model.playbackState == .expired && !session.isActive, "Expected .expired with inactive session")
            session.failNextActivate = true
            try require(!model.play(), "Failed session activation must return false")
            try require(model.playbackState == .expired && !session.isActive && model.activeError == .startFailed,
                        "Failed activation must preserve .expired and inactive session")
            model.backgroundStateProvider = { true }
            try require(model.play() && model.playing && session.isActive && model.remaining >= 59.0,
                        "Retry after failed activation must reset full timer and activate session")
            let delay = model.countdownOneShotDelay ?? 0
            try require(delay > 59.0 && delay < 63.0, "Retry one-shot must be ~61s (got \(delay))")
        }

        // 6. Route loss AFTER session.activate() during automatic interruption resume aborts and deactivates session.
        do {
            let session = MockAudioSession()
            let model = makeOfflineModel(timer: 15)
            defer { model.tearDown() }
            model.audioSession = session
            var callIndex = 0
            model.testRouteQueryOverride = { ("Headphones", false, false) }
            try require(model.play() && session.isActive, "Initial headphone play activates session")
            model.handleInterruptionForTesting(began: true)
            try require(!session.isActive && session.externalDeactivateCount == 1,
                        "Interruption began must mark session externally deactivated")
            model.testRouteQueryOverride = {
                callIndex += 1
                // First query (before session.activate): still false; second query (after activate): route lost!
                return ("Speaker", callIndex == 2, callIndex >= 2)
            }
            model.handleInterruptionForTesting(began: false, shouldResume: true)
            try require(callIndex == 2 && session.activateCount == 2 && session.deactivateCount == 1,
                        "Automatic resume must activate session once and deactivate once after post-activate route loss")
            try require(!model.playing && !session.isActive && model.activeError == nil,
                        "Post-activate route loss must abort cleanly and deactivate session")
        }

        // 7. Failed engine construction after expiry and teardown clears .expired consistently with reset remaining.
        do {
            let session = MockAudioSession()
            let model = makeOfflineModel(timer: 1)
            defer { model.tearDown() }
            model.audioSession = session

            try require(model.play() && session.isActive, "Play activates session")
            for _ in 0..<2880 { _ = try model.renderOffline() }
            model.outputRouteChanged()
            try require(model.playbackState == .expired && !session.isActive, "Expected .expired after route rebuild")
            model.testOfflineSampleRate = -1
            try require(!model.play(), "Invalid offline sample rate must fail engine construction")
            try require(model.playbackState == .idle && model.remaining == 60.0 && !session.isActive && model.activeError == .startFailed,
                        "Failed engine construction after timer reset must leave .idle with reset remaining and inactive session")
        }

        // 8. Failed session deactivation keeps isActive true so subsequent cleanup retries deactivation.
        do {
            let session = MockAudioSession()
            let model = makeOfflineModel(timer: 0)
            defer { model.tearDown() }
            model.audioSession = session

            try require(model.play() && session.isActive, "Play activates session")
            session.failNextDeactivate = true
            model.pause(immediate: true)
            try require(model.playbackState == .idle && session.isActive && session.failedDeactivateCount == 1 && session.deactivateCount == 0,
                        "Failed deactivation must keep isActive true")
            model.pause(immediate: true)
            try require(!session.isActive && session.deactivateCount == 1,
                        "Subsequent cleanup must retry and succeed in deactivating session")
        }

        // 9. Rapid pause -> play -> pause ensures the canceled first stopTask never stops or clears the replacement.
        do {
            let session = MockAudioSession()
            let model = makeOfflineModel(timer: 0)
            defer { model.tearDown() }
            model.audioSession = session
            model.stopFadeDurationNanoseconds = 30_000_000

            try require(model.play() && session.isActive, "Play activates session")
            model.pause(immediate: false)
            try require(model.hasPendingStopTask, "First smooth pause schedules stopTask")
            model.stopFadeDurationNanoseconds = 150_000_000
            try require(model.play() && model.playing && !model.hasPendingStopTask, "Play cancels first stopTask")
            model.pause(immediate: false)
            try require(model.playbackState == .fadingOut(cushioned: false) && model.hasPendingStopTask && session.isActive,
                        "Second smooth pause schedules replacement stopTask")
            try await Task.sleep(nanoseconds: 70_000_000)
            try require(model.playbackState == .fadingOut(cushioned: false) && model.hasPendingStopTask && session.isActive,
                        "Canceled first stopTask must not stop or clear replacement stopTask")
            try require(await waitUntil(timeoutMs: 500) { !model.hasPendingStopTask },
                        "Replacement stopTask must finish within timeout")
            try require(model.playbackState == .idle && !session.isActive && session.deactivateCount == 1,
                        "Replacement stopTask must complete fade and deactivate session once")
        }
        print("PASS MockAudioSession and stopTask invariants (all 9 paths)")
    }

    @MainActor static func main() async throws {
        let defaults = UserDefaults.standard
        let saved = defaults.data(forKey: ScenePreferences.key)
        let center = MPNowPlayingInfoCenter.default()
        defer {
            if let saved { defaults.set(saved, forKey: ScenePreferences.key) }
            else { defaults.removeObject(forKey: ScenePreferences.key) }
            center.nowPlayingInfo = nil
            #if os(macOS)
            center.playbackState = .stopped
            #endif
        }

        try testH1ExpiredTimerRebuild()
        try testMR1ExpiredRebuildWhilePlayingDoesNotRestart()
        try testM1KeepPlayingStopsCountdownTimer()
        try testM2BackgroundOneShotRefreshesRemaining()
        try testM3BackgroundLaunchOptimization()
        try testM4NoNowPlayingBeforePlay()
        try await testL5DebouncedPreferencesPersistence()
        try testL8LocalizedErrorsAndTitles()
        try await testL9AsyncArtworkAfterStart()
        try testNitsCountdownAndLenientPrefs()
        try testExplicitSameDurationTimerResets()
        try testResetMediaPreservesTimer()
        try testInterruptionRecoveryGuards()
        try testPausePreservesVolumeCushion()
        try testRouteLossAndNearestTimer()
        try testRebuildAndMediaResetStateTransitions()
        try await testAudioSessionAndStopTaskInvariants()
        print("PASS AudioLifecycle suite")
    }
}
