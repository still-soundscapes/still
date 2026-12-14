import SwiftUI
import AVFoundation
import MediaPlayer
import NoiseDSP
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

enum AudioError: Equatable {
    case startFailed
    case mediaReset
    case custom(String)

    var title: String {
        switch self {
        case .startFailed, .custom:
            return String(localized: "Audio couldn’t start")
        case .mediaReset:
            return String(localized: "Audio paused")
        }
    }

    var message: String {
        switch self {
        case .startFailed:
            return String(localized: "Check your headphones or output device, then press Play again.")
        case .mediaReset:
            return String(localized: "Audio restarted on your device. Press Play to continue.")
        case .custom(let message):
            return message
        }
    }
}

// Holds nonisolated cleanup handles so AudioModel deinit leaves no leaked timers,
// notification observers, or remote command targets.
private final class LifecycleHandles {
    var movementTimer: Timer?
    var countdownTimer: Timer?
    var observers: [NSObjectProtocol] = []
    var remoteTargets: [(MPRemoteCommand, Any)] = []
    #if os(iOS)
    var volumeObserver: NSKeyValueObservation?
    #endif

    deinit {
        movementTimer?.invalidate()
        countdownTimer?.invalidate()
        #if os(iOS)
        volumeObserver?.invalidate()
        #endif
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        for (command, target) in remoteTargets {
            command.removeTarget(target)
        }
    }
}

@MainActor final class AudioModel: ObservableObject {
    static let shared = AudioModel()

    #if AUDIO_TESTING
    let spatialDisplay = SpatialDisplayState()
    var testOfflineSampleRate: Double?
    var enableLifecycleInOfflineMode = false
    var backgroundStateProvider: (() -> Bool)?
    var hasCountdownTimer: Bool { lifecycle.countdownTimer != nil }
    var countdownTimerMode: Int { scheduledCountdownMode }
    var countdownOneShotDelay: TimeInterval? { lastScheduledOneShotDelay }
    var movementTimerInterval: TimeInterval { scheduledMovementInterval }
    var hasClaimedNowPlaying: Bool { nowPlayingClaimed }
    var pendingPreferencesPersist: Bool { preferencesDirty }
    func triggerResetMediaForTesting() { resetMedia() }
    #endif

    @Published var preferences: ScenePreferences {
        didSet {
            let discreteChange = oldValue.scene != preferences.scene ||
                oldValue.timer != preferences.timer ||
                oldValue.headTracking != preferences.headTracking
            if discreteChange {
                persistPreferencesNow()
            } else if oldValue != preferences {
                schedulePreferencesPersist()
            }
            applyPreferences()
        }
    }

    var settings: ListeningSettings {
        didSet { send() }
    }

    @Published var directionCheck: Int?
    @Published var spatialRenderingActive = false
    @Published private(set) var outputDeviceName = "No output device"
    @Published private(set) var isBuiltInSpeaker = false
    @Published private(set) var highVolumeCushionActive = false
    @Published var playing = false
    @Published private(set) var activeError: AudioError?
    @Published var sampleRate = 0.0
    @Published var bufferDuration = 0.0
    @Published var remaining = -1.0

    var error: String? {
        get { activeError?.message }
        set { activeError = newValue.map { .custom($0) } }
    }

    var errorTitle: String {
        activeError?.title ?? String(localized: "Audio couldn’t start")
    }

    var nowPlayingArtworkProvider: ((SoundScene) -> MPMediaItemArtwork?)? {
        didSet { nowPlayingArtworkCache.removeAll() }
    }

    let audioEngine = SpatialAudioEngine()
    var productPlayback = true
    var usingCustomEmitters = false
    var sceneEmitters: [SceneEmitter] = []
    var scenePositions: [AVAudio3DPoint] = []
    var sceneMotionTime = 0.0
    var offlineRendering = false
    private var currentSceneLayout = StillSceneLayout()

    private var useSceneEngine: Bool {
        productPlayback && !usingCustomEmitters && audioEngine.sceneEngine != nil
    }

    func visualTelemetry() -> NoiseVisualTelemetry {
        guard useSceneEngine, playing, let sEngine = audioEngine.sceneEngine else {
            return NoiseVisualTelemetry()
        }
        return noise_scene_telemetry(sEngine)
    }

    private func dspTimerRevision() -> UInt32 {
        if useSceneEngine, let sEngine = audioEngine.sceneEngine {
            return noise_scene_timer_revision(sEngine)
        }
        return audioEngine.primaryDSP.map { noise_timer_revision($0) } ?? 0
    }

    private func dspRemaining() -> Double {
        if useSceneEngine, let sEngine = audioEngine.sceneEngine {
            return noise_scene_remaining(sEngine)
        }
        return audioEngine.primaryDSP.map { noise_remaining($0) } ?? -1
    }

    private func dspFinished() -> Bool {
        if useSceneEngine, let sEngine = audioEngine.sceneEngine {
            return noise_scene_finished(sEngine) != 0
        }
        return audioEngine.primaryDSP.map { noise_finished($0) != 0 } ?? false
    }

    private let lifecycle = LifecycleHandles()
    private var lastMovementTick: TimeInterval?
    private var sceneMotionSpeed = 1.0
    private var lastNowPlaying: (title: String, playing: Bool, hasArtwork: Bool)?
    private var nowPlayingClaimed = false
    private var nowPlayingArtworkCache: [SoundScene: MPMediaItemArtwork] = [:]
    private var artworkTask: Task<Void, Never>?
    private var persistPreferencesTask: Task<Void, Never>?
    private var preferencesDirty = false
    private var movementPhase = 0.0
    private var directionMotionTime = 0.0
    private var directionMotionAmount = 1.0
    private var stopTask: Task<Void, Never>?
    private var sendRetryTask: Task<Void, Never>?
    private var hasPendingSend = false
    private var timerRevision: UInt32 = 1
    private var timerStartRemaining = -1.0
    private var timerExpired = false
    private var lastScheduledOneShotDelay: TimeInterval?
    private var resumeAfterInterruption = false
    private var rebuilding = false
    private var isBackgrounded = false
    private var scheduledMovementInterval: TimeInterval = 0
    private var scheduledCountdownMode: Int = 0 // 0 = off, 1 = foreground 1Hz, 2 = background one-shot
    #if os(iOS)
    private var audioSessionActive = false
    private let highVolumeThreshold: Float = 0.65
    private var cushionTriggerVolume: Float = 0
    #endif

    init() {
        preferences = ScenePreferences.load()
        settings = ListeningSettings()
        syncBackgroundState()
        #if !AUDIO_TESTING
        nowPlayingArtworkProvider = { scene in
            SceneArtworkRenderer.nowPlayingArtwork(for: scene)
        }
        #endif
        applyPreferences()
        if ![0, 15, 30, 60, 120, 240, 480].contains(settings.timer) {
            settings.timer = 0
        }
        refreshOutputRoute()
        audioEngine.startDeviceMonitoring { [weak self] in
            self?.refreshOutputRoute()
        }
        configureRemote()
        installNotifications()
    }

    // MARK: - Presentation

    var title: String { preferences.scene.name }
    var subtitle: String { preferences.scene.detail }

    static func formatCountdown(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }

    var countdown: String {
        if remaining < 0 {
            return String(localized: "Playing until you pause")
        }
        let time = Self.formatCountdown(remaining)
        if playing {
            return String(localized: "\(time) left · fades out")
        }
        return String(localized: "\(time) timer · fades out")
    }

    var supportsHeadTracking: Bool {
        #if !targetEnvironment(simulator)
        if #available(macOS 15.0, iOS 18.0, *) {
            return SpatialAudioEngine.headTrackingRequested
        }
        #endif
        return false
    }

    func setTimer(_ minutes: Int) {
        preferences.timer = ScenePreferences.timers.contains(minutes) ? minutes : 0
    }

    func releaseVolumeCushion() {
        guard highVolumeCushionActive else { return }
        highVolumeCushionActive = false
        send()
    }

    // MARK: - Static Spatial Forwarding (Preserves Existing API & Test Hooks)

    static var headTrackingRequested: Bool { SpatialAudioEngine.headTrackingRequested }

    static func configureSpatialEnvironment(_ space: AVAudioEnvironmentNode, offline: Bool = false) {
        SpatialAudioEngine.configureSpatialEnvironment(space, offline: offline)
    }

    static func configureSpatialEmitter(_ emitter: AVAudioSourceNode) {
        SpatialAudioEngine.configureSpatialEmitter(emitter)
    }

    static func monoSource(pointer: OpaquePointer, format: AVAudioFormat) -> AVAudioSourceNode {
        SpatialAudioEngine.monoSource(pointer: pointer, format: format)
    }

    // +X right, +Y up, -Z forward. These eight positions serve standalone direction checks.
    static let spatialPositions: [AVAudio3DPoint] = [
        .init(x: -0.5, y: 0, z: -0.8660254), .init(x: 0.5, y: 0, z: -0.8660254),
        .init(x: 0, y: 0, z: -1), .init(x: 0, y: 0, z: 1),
        .init(x: 0, y: 1, z: 0), .init(x: 0, y: -1, z: 0),
        .init(x: -0.5, y: 0, z: 0.8660254), .init(x: 0.5, y: 0, z: 0.8660254)
    ]

    // Circles lie in the plane perpendicular to each named direction, keeping
    // that direction's coordinate fixed. Corners are untouched.
    static func directionPosition(_ index: Int, time: Double, amount: Double) -> AVAudio3DPoint {
        let base = spatialPositions[index]
        guard (2...5).contains(index) else { return base }
        let phase = 2 * .pi * time / 8
        let radius = amount * tan(.pi / 10)
        let sine = Float(radius * sin(phase))
        let cosine = Float(radius * cos(phase))
        switch index {
        case 2: return .init(x: cosine, y: -sine, z: base.z)
        case 3: return .init(x: -cosine, y: -sine, z: base.z)
        case 4: return .init(x: sine, y: base.y, z: cosine)
        default: return .init(x: sine, y: base.y, z: -cosine)
        }
    }

    // MARK: - Scene Compilation & Parameter Submission

    private func schedulePreferencesPersist() {
        preferencesDirty = true
        persistPreferencesTask?.cancel()
        persistPreferencesTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, let self else { return }
            self.flushPreferences()
        }
    }

    private func persistPreferencesNow() {
        persistPreferencesTask?.cancel()
        persistPreferencesTask = nil
        preferencesDirty = false
        if let data = try? JSONEncoder().encode(preferences) {
            UserDefaults.standard.set(data, forKey: ScenePreferences.key)
        }
    }

    func flushPreferences() {
        guard preferencesDirty else { return }
        persistPreferencesNow()
    }

    private func applyPreferences() {
        if settings.timer != preferences.timer {
            timerExpired = false
            timerStartRemaining = -1
            timerRevision &+= 1
            remaining = preferences.timer == 0 ? -1 : Double(preferences.timer * 60)
            lifecycle.countdownTimer?.invalidate()
            lifecycle.countdownTimer = nil
            lastScheduledOneShotDelay = nil
            scheduledCountdownMode = 0
        }
        var scene = ListeningSettings()
        scene.spatialEnabled = true
        scene.directionMotion = false
        scene.volume = 0.7
        scene.timer = preferences.timer
        usingCustomEmitters = false
        currentSceneLayout = preferences.scene.sceneLayout(controls: preferences.activeControls)
        sceneEmitters = preferences.scene.emitters(controls: preferences.activeControls)
        sceneMotionSpeed = Double(currentSceneLayout.motionSpeed)
        scene.spatialSources = sceneEmitters.map { SpatialSource(level: $0.level) }

        // Pad scenePositions if the new scene has more emitters than currently tracked.
        if scenePositions.count < sceneEmitters.count {
            scenePositions.append(contentsOf: sceneEmitters[scenePositions.count...].map {
                $0.motion.position(base: $0.position, time: sceneMotionTime)
            })
        }

        settings = scene
        audioEngine.updateHeadTracking(enabled: preferences.headTracking)
        if audioEngine.engine != nil && productPlayback && sceneEmitters.count > audioEngine.spatialDSPs.count && !offlineRendering {
            rebuildIfNeeded()
        }
        syncTimers()
    }

    func spatialConfiguration(_ index: Int) -> SpatialSource {
        let list = settings.spatialSources ?? SpatialSource.defaults
        return index < list.count ? list[index] : SpatialSource(enabled: false, level: 0)
    }

    func send(updateNowPlaying shouldUpdateNowPlaying: Bool = true) {
        sendRetryTask?.cancel()
        sendRetryTask = nil
        guard let dsp = audioEngine.primaryDSP else {
            hasPendingSend = false
            return
        }
        var p = NoiseParameters()
        let effectiveVolume = highVolumeCushionActive ? settings.volume * 0.40 : settings.volume
        p.volume = Float(effectiveVolume)
        p.color = Float(settings.color)
        p.highpass = Float(settings.highpass)
        p.lowpass = Float(settings.lowpass)
        p.warmth = Float(settings.warmth)
        p.presence = Float(settings.presence)
        p.width = Float(settings.width)
        p.motion = settings.motion ? 1 : 0
        p.texture = Int32(settings.texture)
        p.playing = playing ? 1 : 0
        p.timerSeconds = Double(settings.timer * 60)
        p.timerRevision = timerRevision
        p.timerStartRemaining = timerStartRemaining

        var submitted = true
        let spatialDSPs = audioEngine.spatialDSPs
        if !spatialDSPs.isEmpty {
            if useSceneEngine, let sEngine = audioEngine.sceneEngine {
                audioEngine.setUseCustomLayerMode(false)
                audioEngine.applySceneReverb(
                    layout: currentSceneLayout,
                    emitterBlends: sceneEmitters.map(\.reverbBlend)
                )
                let c = preferences.activeControls.clamped
                var sc = StillSceneControls()
                sc.sceneId = preferences.scene.dspSceneID
                sc.volume = directionCheck == nil ? p.volume : 0
                sc.primary = c.primary
                sc.secondary = c.secondary
                sc.tertiary = c.tertiary
                sc.playing = p.playing
                sc.timerSeconds = p.timerSeconds
                sc.timerStartRemaining = p.timerStartRemaining
                sc.timerRevision = p.timerRevision
                submitted = (noise_scene_submit(sEngine, sc) != 0)
            } else {
                audioEngine.setUseCustomLayerMode(true)
                audioEngine.updateRoomAmbience(enabled: settings.roomAmbience == true)
                let scenePower = spatialDSPs.indices.reduce(0.0) { sum, i in
                    let source = spatialConfiguration(i)
                    return sum + (source.enabled ? source.level * source.level : 0)
                }
                // Preserve scene power as independent emitters are enabled or disabled.
                let sceneScale = 1 / sqrt(max(1, scenePower))

                for (i, pointer) in spatialDSPs.enumerated() {
                    var spatial = p
                    spatial.width = 0
                    spatial.motion = 0
                    if productPlayback {
                        if i < sceneEmitters.count {
                            let configuration = spatialConfiguration(i)
                            spatial.volume = directionCheck == nil && configuration.enabled ? p.volume : 0
                            let accepted = noise_submit_layer(pointer, spatial, sceneEmitters[i].generator)
                            submitted = (accepted != 0) && submitted
                        } else {
                            // Unused slot when switching to a scene with fewer emitters: fade smoothly to silence.
                            spatial.volume = 0
                            var silent = NoiseLayer()
                            silent.lowHz = 20
                            silent.highHz = 18000
                            let accepted = noise_submit_layer(pointer, spatial, silent)
                            submitted = (accepted != 0) && submitted
                        }
                    } else {
                        let configuration = spatialConfiguration(i)
                        spatial.texture = Int32(configuration.texture)
                        spatial.volume = directionCheck == nil && configuration.enabled
                            ? p.volume * Float(configuration.level * sceneScale)
                            : 0
                        let accepted = noise_submit(pointer, spatial)
                        submitted = (accepted != 0) && submitted
                    }
                }
            }

            if let checkDSP = audioEngine.checkDSP {
                // One continuous mono reference moved between positions without per-direction shaping.
                var reference = p
                reference.texture = 0
                reference.color = 0
                reference.highpass = 80
                reference.lowpass = 18000
                reference.warmth = 0
                reference.presence = 0
                reference.width = 0
                reference.motion = 0
                reference.volume = directionCheck == nil ? 0 : p.volume * 0.5
                submitted = (noise_submit(checkDSP, reference) != 0) && submitted
            }
            updatePositions()
        } else {
            submitted = noise_submit(dsp, p) != 0
        }

        hasPendingSend = !submitted
        if !submitted && audioEngine.isRunning {
            sendRetryTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 50_000_000)
                guard !Task.isCancelled, let self, self.audioEngine.isRunning else { return }
                self.send()
            }
        }
        if shouldUpdateNowPlaying {
            updateNowPlaying()
        }
    }

    // MARK: - Playback Lifecycle

    func toggle() {
        playing ? pause() : play()
    }

    private func syncBackgroundState() {
        #if AUDIO_TESTING
        if let provider = backgroundStateProvider {
            isBackgrounded = provider()
            return
        }
        #endif
        #if os(iOS)
        isBackgrounded = UIApplication.shared.applicationState == .background
        #endif
    }

    private func deactivateAudioSessionIfNeeded() {
        #if os(iOS)
        guard audioSessionActive, !offlineRendering else { return }
        audioSessionActive = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    func play() {
        stopTask?.cancel()
        stopTask = nil
        syncBackgroundState()
        flushPreferences()
        refreshOutputRoute()
        do {
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
            try session.setPreferredIOBufferDuration(isBackgrounded ? 0.0853 : 0.0464)
            try session.setActive(true)
            audioSessionActive = true
            bufferDuration = session.ioBufferDuration
            refreshOutputRoute()
            let currentVolume = session.outputVolume
            if !isBuiltInSpeaker && currentVolume > highVolumeThreshold {
                cushionTriggerVolume = currentVolume
                highVolumeCushionActive = true
            } else {
                highVolumeCushionActive = false
            }
            #endif
            if timerExpired || dspFinished() {
                timerExpired = false
                timerStartRemaining = -1
                timerRevision &+= 1
                remaining = preferences.timer == 0 ? -1 : Double(preferences.timer * 60)
            }
            if audioEngine.engine == nil {
                #if AUDIO_TESTING
                try buildEngine(offlineRate: testOfflineSampleRate)
                #else
                try buildEngine()
                #endif
            }
            playing = true
            send(updateNowPlaying: false)
            try audioEngine.engine?.start()
            if hasPendingSend {
                send(updateNowPlaying: false)
            }
            spatialRenderingActive = audioEngine.isRunning && !audioEngine.spatialDSPs.isEmpty
            activeError = nil
            nowPlayingClaimed = true
            updateNowPlaying()
            syncTimers()
        } catch {
            sendRetryTask?.cancel()
            sendRetryTask = nil
            spatialRenderingActive = false
            playing = false
            send(updateNowPlaying: false)
            deactivateAudioSessionIfNeeded()
            updateNowPlaying()
            syncTimers()
            activeError = .startFailed
        }
    }

    func pause(immediate: Bool = false) {
        refreshRemainingFromDSP()
        flushPreferences()
        spatialRenderingActive = false
        directionCheck = nil
        highVolumeCushionActive = false
        playing = false
        send(updateNowPlaying: false)
        stopTask?.cancel()
        stopTask = nil
        updateNowPlaying()
        syncTimers()
        if immediate {
            sendRetryTask?.cancel()
            sendRetryTask = nil
            audioEngine.engine?.pause()
            return
        }
        stopTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled, let self, !self.playing else { return }
            self.sendRetryTask?.cancel()
            self.sendRetryTask = nil
            self.audioEngine.engine?.pause()
            self.deactivateAudioSessionIfNeeded()
        }
    }

    func buildEngine(offlineRate: Double? = nil) throws {
        offlineRendering = offlineRate != nil
        sceneMotionTime = 0
        directionMotionTime = 0
        directionMotionAmount = settings.directionMotion == false ? 0 : 1
        let spatial = settings.spatialEnabled == true
        let count = productPlayback ? max(1, sceneEmitters.count) : SpatialSource.count
        if productPlayback {
            scenePositions = sceneEmitters.map { $0.motion.position(base: $0.position, time: sceneMotionTime) }
        }
        #if AUDIO_TESTING
        let includeRef = !productPlayback
        #else
        let includeRef = false
        #endif
        try audioEngine.build(
            spatial: spatial,
            product: productPlayback,
            emitterCount: count,
            seed: settings.seed,
            includeDiagnosticReference: includeRef,
            headTracking: preferences.headTracking,
            offlineRate: offlineRate
        )
        sampleRate = audioEngine.sampleRate
        updatePositions()
        send(updateNowPlaying: false)
    }

    func tearDown() {
        flushPreferences()
        sendRetryTask?.cancel()
        sendRetryTask = nil
        artworkTask?.cancel()
        artworkTask = nil
        hasPendingSend = false
        spatialRenderingActive = false
        audioEngine.tearDown()
        syncTimers()
    }

    func outputRouteChanged() {
        resumeAfterInterruption = false
        pause(immediate: true)
        rebuildIfNeeded()
        deactivateAudioSessionIfNeeded()
    }

    func rebuildIfNeeded() {
        guard !rebuilding, audioEngine.engine != nil else { return }
        rebuilding = true
        defer { rebuilding = false }
        let wasPlaying = playing
        var expired = false
        // Stop first: revision and remaining must describe the same completed render block.
        audioEngine.engine?.stop()
        if (audioEngine.primaryDSP != nil || audioEngine.sceneEngine != nil), dspTimerRevision() == timerRevision {
            let dspRem = dspRemaining()
            if dspFinished() || (settings.timer > 0 && dspRem <= 0) {
                expired = true
                timerExpired = true
                timerStartRemaining = -1
                remaining = 0
            } else {
                timerStartRemaining = dspRem
                if settings.timer > 0 {
                    remaining = dspRem
                }
            }
        }
        if expired && wasPlaying {
            stopTask?.cancel()
            stopTask = nil
            resumeAfterInterruption = false
            directionCheck = nil
            highVolumeCushionActive = false
            playing = false
        }
        tearDown()
        timerRevision &+= 1
        if expired && wasPlaying {
            updateNowPlaying()
            deactivateAudioSessionIfNeeded()
            syncTimers()
        } else if wasPlaying && !expired {
            play()
        }
    }

    // MARK: - Spatial Motion & Battery-Aware Timers

    private var hasContinuousSceneMotion: Bool {
        sceneMotionSpeed > 1e-6 && sceneEmitters.contains { $0.motion != .still }
    }

    private var needsScenePositionEasing: Bool {
        let count = min(scenePositions.count, sceneEmitters.count)
        for i in 0..<count {
            let current = scenePositions[i]
            let target = sceneEmitters[i].motion.position(base: sceneEmitters[i].position, time: sceneMotionTime)
            let dx = current.x - target.x
            let dy = current.y - target.y
            let dz = current.z - target.z
            if dx * dx + dy * dy + dz * dz >= 1e-8 { return true }
        }
        return false
    }

    private var timersDisabledForOffline: Bool {
        #if AUDIO_TESTING
        return offlineRendering && !enableLifecycleInOfflineMode
        #else
        return offlineRendering
        #endif
    }

    func setBackgrounded(_ backgrounded: Bool) {
        let changed = isBackgrounded != backgrounded
        isBackgrounded = backgrounded
        if backgrounded {
            flushPreferences()
        }
        #if os(iOS)
        if changed && playing && !offlineRendering {
            // Larger IO buffer when locked cuts audio-thread wakeups nearly in half;
            // smaller buffer in foreground keeps live slider morphing immediate.
            let session = AVAudioSession.sharedInstance()
            try? session.setPreferredIOBufferDuration(backgrounded ? 0.0853 : 0.0464)
            bufferDuration = session.ioBufferDuration
        }
        #endif
        if !backgrounded && playing {
            pollPlaybackStatus()
        }
        syncTimers()
    }

    func syncTimers() {
        let hasTimer = preferences.timer > 0 && remaining >= 0
        let desiredCountdownMode: Int
        if !playing || timersDisabledForOffline || !hasTimer {
            desiredCountdownMode = 0
        } else {
            desiredCountdownMode = isBackgrounded ? 2 : 1
        }

        if desiredCountdownMode != scheduledCountdownMode {
            lifecycle.countdownTimer?.invalidate()
            lifecycle.countdownTimer = nil
            lastScheduledOneShotDelay = nil
            scheduledCountdownMode = desiredCountdownMode
            if desiredCountdownMode == 1 {
                let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.pollPlaybackStatus() }
                }
                timer.tolerance = 0.25
                lifecycle.countdownTimer = timer
            } else if desiredCountdownMode == 2 {
                refreshRemainingFromDSP()
                if (audioEngine.primaryDSP != nil || audioEngine.sceneEngine != nil),
                   dspTimerRevision() == timerRevision,
                   dspFinished() {
                    scheduledCountdownMode = 0
                    pause()
                    return
                }
                // Single one-shot wakeup near sleep-timer expiry instead of polling all night.
                let fireIn = max(2.0, remaining + 1.0)
                lastScheduledOneShotDelay = fireIn
                let timer = Timer.scheduledTimer(withTimeInterval: fireIn, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.scheduledCountdownMode = 0
                        self?.lastScheduledOneShotDelay = nil
                        self?.pollPlaybackStatus()
                        self?.syncTimers()
                    }
                }
                timer.tolerance = 2.0
                lifecycle.countdownTimer = timer
            }
        }

        let shouldAnimate = playing && !timersDisabledForOffline && settings.spatialEnabled == true &&
            (!productPlayback || hasContinuousSceneMotion || needsScenePositionEasing)
        let desiredMovementInterval: TimeInterval = shouldAnimate ? (isBackgrounded ? (1.0 / 6.0) : (1.0 / 15.0)) : 0
        if desiredMovementInterval != scheduledMovementInterval {
            lifecycle.movementTimer?.invalidate()
            lifecycle.movementTimer = nil
            scheduledMovementInterval = desiredMovementInterval
            if desiredMovementInterval > 0 {
                lastMovementTick = nil
                let timer = Timer.scheduledTimer(withTimeInterval: desiredMovementInterval, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.tickMotion() }
                }
                timer.tolerance = desiredMovementInterval * 0.25
                lifecycle.movementTimer = timer
            } else {
                lastMovementTick = nil
            }
        }
    }

    private func refreshRemainingFromDSP() {
        guard (audioEngine.primaryDSP != nil || audioEngine.sceneEngine != nil),
              dspTimerRevision() == timerRevision else { return }
        let dspRem = dspRemaining()
        if dspFinished() {
            timerExpired = true
            remaining = 0
        } else {
            remaining = dspRem
        }
    }

    func pollPlaybackStatus() {
        refreshRemainingFromDSP()
        if playing, (audioEngine.primaryDSP != nil || audioEngine.sceneEngine != nil),
           dspTimerRevision() == timerRevision,
           dspFinished() {
            timerExpired = true
            remaining = 0
            pause()
        }
    }

    private func tickMotion() {
        guard playing, settings.spatialEnabled == true, !timersDisabledForOffline else {
            syncTimers()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        // Cap motion catch-up after UI stalls while supporting low-power 6 Hz background steps.
        let elapsed = lastMovementTick.map { min(0.25, max(0, now - $0)) } ?? scheduledMovementInterval
        lastMovementTick = now
        advanceMotion(seconds: elapsed)
    }

    func advanceMotion(seconds: Double) {
        if productPlayback {
            guard playing else { return }
            sceneMotionTime += seconds * sceneMotionSpeed
            let blend = Float(1 - exp(-seconds / 0.35))
            let count = min(scenePositions.count, sceneEmitters.count)
            var converged = true
            for i in 0..<count {
                let emitter = sceneEmitters[i]
                let target = emitter.motion.position(base: emitter.position, time: sceneMotionTime)
                let point = scenePositions[i]
                let next = AVAudio3DPoint(
                    x: point.x + (target.x - point.x) * blend,
                    y: point.y + (target.y - point.y) * blend,
                    z: point.z + (target.z - point.z) * blend
                )
                let dx = next.x - target.x
                let dy = next.y - target.y
                let dz = next.z - target.z
                let distSq = dx * dx + dy * dy + dz * dz
                let isStatic = emitter.motion == .still || sceneMotionSpeed <= 1e-6
                if isStatic && distSq < 1e-8 {
                    scenePositions[i] = target
                } else {
                    scenePositions[i] = next
                    if distSq >= 1e-8 || !isStatic { converged = false }
                }
            }
            updatePositions()
            if !timersDisabledForOffline && converged && !hasContinuousSceneMotion {
                syncTimers()
            }
            return
        }

        movementPhase += 2 * .pi * seconds / 60
        directionMotionTime += seconds
        let target = settings.directionMotion == false ? 0.0 : 1.0
        directionMotionAmount += (target - directionMotionAmount) * (1 - exp(-seconds / 0.3))
        if abs(target - directionMotionAmount) < 0.0001 {
            directionMotionAmount = target
        }
        updatePositions()
    }

    private func updatePositions() {
        if productPlayback {
            let count = min(audioEngine.spatialNodes.count, scenePositions.count)
            for i in 0..<count {
                audioEngine.spatialNodes[i].position = scenePositions[i]
            }
            #if AUDIO_TESTING
            spatialDisplay.positions = Array(scenePositions.prefix(sceneEmitters.count))
            #endif
            return
        }

        var positions = Self.spatialPositions
        for i in 0..<SpatialSource.count {
            let base = Self.directionPosition(i, time: directionMotionTime, amount: directionMotionAmount)
            if (2...5).contains(i) && directionMotionAmount > 0 {
                positions[i] = base
                continue
            }
            let phase = movementPhase + Double(i) * .pi / 3
            let offset = directionCheck == nil && spatialConfiguration(i).moving ? 0.3 : 0.0
            let x = Double(base.x) + offset * sin(phase)
            let y = Double(base.y) + offset * sin(phase * 0.7)
            let z = Double(base.z) + offset * cos(phase)
            let radius = sqrt(x * x + y * y + z * z)
            positions[i] = offset == 0 ? base : AVAudio3DPoint(x: Float(x / radius), y: Float(y / radius), z: Float(z / radius))
        }
        for (i, node) in audioEngine.spatialNodes.enumerated() where i < positions.count {
            node.position = positions[i]
        }
        #if AUDIO_TESTING
        spatialDisplay.positions = positions
        spatialDisplay.referencePosition = directionCheck.map {
            Self.directionPosition($0, time: directionMotionTime, amount: directionMotionAmount)
        }
        #endif
        if let directionCheck {
            audioEngine.checkNode?.position = Self.directionPosition(
                directionCheck,
                time: directionMotionTime,
                amount: directionMotionAmount
            )
        }
    }

    // MARK: - Platform Route, Interruption & Remote Controls

    private func refreshOutputRoute() {
        let route = audioEngine.queryOutputRoute()
        if outputDeviceName != route.name {
            outputDeviceName = route.name
        }
        if isBuiltInSpeaker != route.isBuiltInSpeaker {
            isBuiltInSpeaker = route.isBuiltInSpeaker
        }
        if route.deviceChanged {
            outputRouteChanged()
        }
    }

    private func installNotifications() {
        #if os(iOS)
        lifecycle.observers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.setBackgrounded(true) }
        })
        lifecycle.observers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.setBackgrounded(false) }
        })
        lifecycle.observers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.flushPreferences() }
        })
        lifecycle.observers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.flushPreferences() }
        })
        lifecycle.volumeObserver = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let newVolume = change.newValue else { return }
            Task { @MainActor in
                guard let self, self.highVolumeCushionActive else { return }
                // Release the soft start as soon as the listener adjusts their physical volume buttons.
                if newVolume <= self.highVolumeThreshold || abs(newVolume - self.cushionTriggerVolume) >= 0.015 {
                    self.releaseVolumeCushion()
                }
            }
        }
        lifecycle.observers.append(NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] n in
            let type = (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            let options = n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            MainActor.assumeIsolated { self?.interruption(type, options: options) }
        })
        lifecycle.observers.append(NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] n in
            let reason = (n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
                .flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            MainActor.assumeIsolated {
                guard let self else { return }
                if reason == .oldDeviceUnavailable {
                    self.outputRouteChanged()
                } else if reason != .categoryChange {
                    self.refreshOutputRoute()
                    let stoppedWhilePlaying = self.playing && !self.audioEngine.isRunning
                    if self.audioEngine.iosHardwareFormatChanged() || stoppedWhilePlaying {
                        self.rebuildIfNeeded()
                    }
                }
            }
        })
        lifecycle.observers.append(NotificationCenter.default.addObserver(
            forName: AVAudioSession.spatialPlaybackCapabilitiesChangedNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // AVAudioEnvironmentNode (.auto) adapts to spatial/head-tracking updates in place;
                // avoid tearing down a healthy running engine unless the hardware format changed.
                self.objectWillChange.send()
                let stoppedWhilePlaying = self.playing && !self.audioEngine.isRunning
                if self.audioEngine.iosHardwareFormatChanged() || stoppedWhilePlaying {
                    self.rebuildIfNeeded()
                }
            }
        })
        if #available(iOS 17.2, *) {
            lifecycle.observers.append(NotificationCenter.default.addObserver(
                forName: AVAudioSession.renderingModeChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.objectWillChange.send() }
            })
        }
        lifecycle.observers.append(NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.resetMedia() }
        })
        #elseif os(macOS)
        lifecycle.observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.flushPreferences() }
        })
        lifecycle.observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.flushPreferences() }
        })
        #endif

        lifecycle.observers.append(NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let changedEngine = notification.object as? AVAudioEngine
            MainActor.assumeIsolated {
                guard let self, changedEngine === self.audioEngine.engine, !self.offlineRendering else { return }
                // Detect device changes before a configuration rebuild can resume on speakers.
                self.refreshOutputRoute()
                guard changedEngine === self.audioEngine.engine else { return }
                self.rebuildIfNeeded()
            }
        })
    }

    private func resetMedia() {
        stopTask?.cancel()
        stopTask = nil
        artworkTask?.cancel()
        artworkTask = nil
        resumeAfterInterruption = false
        highVolumeCushionActive = false
        directionCheck = nil
        playing = false
        #if os(iOS)
        audioSessionActive = false
        #endif
        tearDown()
        updateNowPlaying()
        activeError = .mediaReset
    }

    #if os(iOS)
    private func interruption(_ type: AVAudioSession.InterruptionType?, options: UInt) {
        if type == .began {
            resumeAfterInterruption = playing
            audioSessionActive = false
            pause(immediate: true)
        } else if type == .ended {
            let shouldResume = resumeAfterInterruption &&
                AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume)
            resumeAfterInterruption = false
            if shouldResume { play() }
        }
    }
    #endif

    private func configureRemote() {
        let commands = MPRemoteCommandCenter.shared()
        let playTarget = commands.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.play() }
            return .success
        }
        let pauseTarget = commands.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.resumeAfterInterruption = false
                self?.pause()
            }
            return .success
        }
        let toggleTarget = commands.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.toggle() }
            return .success
        }
        lifecycle.remoteTargets = [
            (commands.playCommand, playTarget),
            (commands.pauseCommand, pauseTarget),
            (commands.togglePlayPauseCommand, toggleTarget)
        ]
        commands.nextTrackCommand.isEnabled = false
        commands.previousTrackCommand.isEnabled = false
    }

    private func updateNowPlaying() {
        guard nowPlayingClaimed else { return }
        let scene = preferences.scene
        let allowArtwork = playing && !timersDisabledForOffline
        let cachedArtwork = allowArtwork ? nowPlayingArtworkCache[scene] : nil
        let hasArtwork = cachedArtwork != nil
        if let last = lastNowPlaying,
           last.title == title && last.playing == playing && last.hasArtwork == hasArtwork {
            return
        }
        publishNowPlayingInfo(artwork: cachedArtwork)

        if allowArtwork && cachedArtwork == nil && nowPlayingArtworkProvider != nil {
            artworkTask?.cancel()
            artworkTask = Task { @MainActor [weak self] in
                await Task.yield()
                guard !Task.isCancelled, let self, self.playing, !self.timersDisabledForOffline,
                      self.preferences.scene == scene else { return }
                guard let artwork = self.nowPlayingArtworkProvider?(scene) else { return }
                self.nowPlayingArtworkCache[scene] = artwork
                guard !Task.isCancelled, self.playing, !self.timersDisabledForOffline,
                      self.preferences.scene == scene else { return }
                self.publishNowPlayingInfo(artwork: artwork)
            }
        } else {
            artworkTask?.cancel()
            artworkTask = nil
        }
    }

    private func publishNowPlayingInfo(artwork: MPMediaItemArtwork?) {
        lastNowPlaying = (title, playing, artwork != nil)
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: "Still · \(subtitle)",
            MPNowPlayingInfoPropertyIsLiveStream: true,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0
        ]
        if let artwork {
            info[MPMediaItemPropertyArtwork] = artwork
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        #if os(macOS)
        MPNowPlayingInfoCenter.default().playbackState = playing ? .playing : .paused
        #endif
    }
}
