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

// Explicit lifecycle state prevents invalid combinations (such as dropping the volume
// cushion mid-fade or auto-resuming after an explicit Pause or timer expiry).
enum PlaybackState: Equatable {
    case idle
    case playing(cushioned: Bool)
    case fadingOut(cushioned: Bool)
    case interrupted(resumeOnEnd: Bool)
    case expired
}

// Holds nonisolated notification and KVO observer handles so AudioModel deinit cleans up safely on main.
private final class ObserverHandles: @unchecked Sendable {
    var observers: [NSObjectProtocol] = []
    #if os(iOS)
    var volumeObserver: NSKeyValueObservation?
    #endif

    func removeAll() {
        #if os(iOS)
        volumeObserver?.invalidate()
        volumeObserver = nil
        #endif
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
    }
}

@MainActor protocol AudioSessionControlling: AnyObject {
    var isActive: Bool { get }
    var outputVolume: Float { get }
    func activate(preferredBufferDuration: TimeInterval) throws
    func setPreferredBufferDuration(_ duration: TimeInterval)
    func deactivate()
    func markExternallyDeactivated()
}

#if os(iOS)
@MainActor final class SystemAudioSessionController: AudioSessionControlling {
    private(set) var isActive = false
    var outputVolume: Float { AVAudioSession.sharedInstance().outputVolume }

    func activate(preferredBufferDuration: TimeInterval) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
        try session.setPreferredIOBufferDuration(preferredBufferDuration)
        try session.setActive(true)
        isActive = true
    }

    func setPreferredBufferDuration(_ duration: TimeInterval) {
        try? AVAudioSession.sharedInstance().setPreferredIOBufferDuration(duration)
    }

    func deactivate() {
        guard isActive else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            isActive = false
        } catch {
            // Leave isActive true so subsequent cleanup retries deactivation.
        }
    }

    func markExternallyDeactivated() {
        isActive = false
    }
}
#else
@MainActor final class SystemAudioSessionController: AudioSessionControlling {
    private(set) var isActive = false
    let outputVolume: Float = 0.5
    func activate(preferredBufferDuration: TimeInterval) throws {}
    func setPreferredBufferDuration(_ duration: TimeInterval) {}
    func deactivate() { isActive = false }
    func markExternallyDeactivated() { isActive = false }
}
#endif

@MainActor final class AudioModel: ObservableObject {
    static let shared = AudioModel()
    static let defaultVolume: Float = 0.7

    #if AUDIO_TESTING
    let spatialDisplay = SpatialDisplayState()
    var audioSession: any AudioSessionControlling = SystemAudioSessionController()
    var stopFadeDurationNanoseconds: UInt64 = 2_500_000_000
    var testOfflineSampleRate: Double?
    var enableLifecycleInOfflineMode = false
    var backgroundStateProvider: (() -> Bool)?
    var testRouteQueryOverride: (() -> (name: String, deviceChanged: Bool, isBuiltInSpeaker: Bool))?
    var hasCountdownTimer: Bool { scheduler.hasCountdownTimer }
    var countdownTimerMode: Int { scheduler.countdownMode }
    var countdownOneShotDelay: TimeInterval? { scheduler.oneShotDelay }
    var movementTimerInterval: TimeInterval { scheduler.movementInterval }
    var hasClaimedNowPlaying: Bool { nowPlaying.hasClaimed }
    var pendingPreferencesPersist: Bool { preferencesDirty }
    var hasPendingStopTask: Bool { stopTask != nil }
    func triggerResetMediaForTesting() { resetMedia() }
    func handleInterruptionForTesting(began: Bool, shouldResume: Bool = false) {
        handleInterruption(began: began, shouldResume: shouldResume)
    }
    func setHighVolumeCushionForTesting(_ active: Bool) {
        switch playbackState {
        case .playing: playbackState = .playing(cushioned: active)
        case .fadingOut: playbackState = .fadingOut(cushioned: active)
        default: break
        }
    }
    func setCushionTriggerVolumeForTesting(_ volume: Float) {
        cushionTriggerVolume = volume
    }
    func handleSystemVolumeChangeForTesting(_ volume: Float) {
        handleSystemVolumeChange(volume)
    }
    #else
    private let audioSession: any AudioSessionControlling = SystemAudioSessionController()
    private let stopFadeDurationNanoseconds: UInt64 = 2_500_000_000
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
            if oldValue.timer != preferences.timer {
                resetTimerCountdown()
            }
            applyPreferences()
        }
    }

    @Published private(set) var playbackState: PlaybackState = .idle
    @Published var spatialRenderingActive = false
    @Published private(set) var outputDeviceName = "No output device"
    @Published private(set) var isBuiltInSpeaker = false
    @Published private(set) var activeError: AudioError?
    @Published var sampleRate = 0.0
    @Published var remaining = -1.0

    var playing: Bool {
        if case .playing = playbackState { return true }
        return false
    }

    var highVolumeCushionActive: Bool {
        switch playbackState {
        case .playing(let cushioned), .fadingOut(let cushioned): return cushioned
        default: return false
        }
    }

    var error: String? {
        get { activeError?.message }
        set { activeError = newValue.map { .custom($0) } }
    }

    var errorTitle: String {
        activeError?.title ?? String(localized: "Audio couldn’t start")
    }

    var nowPlayingArtworkProvider: ((SoundScene) -> MPMediaItemArtwork?)? {
        get { nowPlaying.artworkProvider }
        set { nowPlaying.artworkProvider = newValue }
    }

    let audioEngine = SpatialAudioEngine()
    var sceneEmitters: [SceneEmitter] = []
    var scenePositions: [AVAudio3DPoint] = []
    var sceneMotionTime = 0.0
    var offlineRendering = false

    private let scheduler = PlaybackScheduler()
    private let nowPlaying = NowPlayingCoordinator()
    private let observers = ObserverHandles()
    private let seed: UInt64 = 2026
    private var currentSceneLayout = StillSceneLayout()
    private var sceneMotionSpeed = 1.0
    private var persistPreferencesTask: Task<Void, Never>?
    private var preferencesDirty = false
    private var stopTask: Task<Void, Never>?
    private var sendRetryTask: Task<Void, Never>?
    private var sendRetryCount = 0
    private let maxSendRetries = 10
    private var hasPendingSend = false
    private var timerRevision: UInt32 = 1
    private var timerStartRemaining = -1.0
    private var rebuilding = false
    private var isBackgrounded = false
    private let highVolumeThreshold: Float = 0.65
    private var cushionTriggerVolume: Float = 0

    deinit {
        let box = observers
        if Thread.isMainThread {
            box.removeAll()
        } else {
            DispatchQueue.main.async {
                box.removeAll()
            }
        }
    }

    init() {
        preferences = ScenePreferences.load()
        resetTimerCountdown()
        syncBackgroundState()
        #if !AUDIO_TESTING
        nowPlaying.artworkProvider = { scene in
            SceneArtworkRenderer.nowPlayingArtwork(for: scene)
        }
        #endif
        applyPreferences()
        refreshOutputRoute()
        audioEngine.startDeviceMonitoring { [weak self] in
            self?.refreshOutputRoute()
        }
        nowPlaying.configureRemoteCommands(
            onPlay: { [weak self] in self?.play() },
            onPause: { [weak self] in self?.pause() },
            onToggle: { [weak self] in self?.toggle() }
        )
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

    // MARK: - Static Spatial Forwarding

    static var headTrackingRequested: Bool { SpatialAudioEngine.headTrackingRequested }

    static func configureSpatialEnvironment(_ space: AVAudioEnvironmentNode, offline: Bool = false) {
        SpatialAudioEngine.configureSpatialEnvironment(space, offline: offline)
    }

    static func configureSpatialEmitter(_ emitter: AVAudioSourceNode) {
        SpatialAudioEngine.configureSpatialEmitter(emitter)
    }

    func visualTelemetry() -> NoiseVisualTelemetry {
        guard playing, let sEngine = audioEngine.sceneEngine else {
            return NoiseVisualTelemetry()
        }
        return noise_scene_telemetry(sEngine)
    }

    // MARK: - Timer & Preferences

    private func dspTimerRevision() -> UInt32 {
        audioEngine.sceneEngine.map { noise_scene_timer_revision($0) } ?? 0
    }

    private func dspRemaining() -> Double {
        audioEngine.sceneEngine.map { noise_scene_remaining($0) } ?? -1
    }

    private func dspFinished() -> Bool {
        audioEngine.sceneEngine.map { noise_scene_finished($0) != 0 } ?? false
    }

    private func isDSPExpired() -> Bool {
        audioEngine.hasActiveDSP && dspTimerRevision() == timerRevision && dspFinished()
    }

    private func resetTimerCountdown() {
        if playbackState == .expired {
            playbackState = .idle
        }
        timerStartRemaining = -1
        timerRevision &+= 1
        remaining = preferences.timer == 0 ? -1 : Double(preferences.timer * 60)
        scheduler.resetCountdown()
    }

    func setTimer(_ minutes: Int) {
        let clamped = ScenePreferences.nearestTimer(for: minutes)
        let unchanged = preferences.timer == clamped
        preferences.timer = clamped
        if unchanged {
            resetTimerCountdown()
            send(updateNowPlaying: false)
            syncTimers()
        }
    }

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
        currentSceneLayout = preferences.scene.sceneLayout(controls: preferences.activeControls)
        sceneEmitters = preferences.scene.emitters(controls: preferences.activeControls)
        sceneMotionSpeed = Double(currentSceneLayout.motionSpeed)
        if scenePositions.count < sceneEmitters.count {
            scenePositions.append(contentsOf: sceneEmitters[scenePositions.count...].map {
                $0.motion.position(base: $0.position, time: sceneMotionTime)
            })
        }
        audioEngine.updateHeadTracking(enabled: preferences.headTracking)
        send()
        syncTimers()
    }

    // MARK: - DSP Submission

    private func cancelStopTask() {
        stopTask?.cancel()
        stopTask = nil
    }

    private func cancelSendRetry() {
        sendRetryTask?.cancel()
        sendRetryTask = nil
    }

    func send(updateNowPlaying shouldUpdateNowPlaying: Bool = true) {
        sendRetryCount = 0
        sendInternal(updateNowPlaying: shouldUpdateNowPlaying)
    }

    private func sendInternal(updateNowPlaying shouldUpdateNowPlaying: Bool) {
        cancelSendRetry()
        guard let sEngine = audioEngine.sceneEngine else {
            hasPendingSend = false
            return
        }
        let rawVolume = highVolumeCushionActive ? Self.defaultVolume * 0.40 : Self.defaultVolume
        let rawTimerSeconds = Double(preferences.timer * 60)
        let c = preferences.activeControls.clamped

        var sc = StillSceneControls()
        sc.sceneId = preferences.scene.dspSceneID
        sc.volume = rawVolume.isFinite ? min(1, max(0, rawVolume)) : 0
        sc.primary = c.primary
        sc.secondary = c.secondary
        sc.tertiary = c.tertiary
        sc.playing = playing ? 1 : 0
        sc.timerSeconds = rawTimerSeconds.isFinite ? min(28800, max(0, rawTimerSeconds)) : 0
        sc.timerStartRemaining = timerStartRemaining.isFinite ? min(28800, max(-1, timerStartRemaining)) : -1
        sc.timerRevision = timerRevision

        audioEngine.applySceneReverb(
            layout: currentSceneLayout,
            emitterBlends: sceneEmitters.map(\.reverbBlend)
        )
        let submitted = noise_scene_submit(sEngine, sc) != 0
        updatePositions()

        hasPendingSend = !submitted
        if !submitted && audioEngine.isRunning && sendRetryCount < maxSendRetries {
            sendRetryCount += 1
            sendRetryTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 50_000_000)
                guard !Task.isCancelled, let self, self.audioEngine.isRunning else { return }
                self.sendInternal(updateNowPlaying: true)
            }
        }
        if shouldUpdateNowPlaying {
            updateNowPlaying()
        }
    }

    // MARK: - Playback Lifecycle

    func toggle() {
        if playing { pause() } else { play() }
    }

    func releaseVolumeCushion() {
        guard case .playing(cushioned: true) = playbackState else { return }
        playbackState = .playing(cushioned: false)
        send()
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

    private var sessionDisabledForOffline: Bool { timersDisabledForOffline }

    private func deactivateAudioSessionIfNeeded() {
        guard !sessionDisabledForOffline else { return }
        audioSession.deactivate()
    }

    // Single chokepoint for all non-playing transitions so stop tasks, retry tasks,
    // DSP state, audio session, Now Playing, and timers can never drift apart.
    private func haltPlayback(
        target: PlaybackState,
        externalSessionDeactivation: Bool = false,
        tearDownEngine: Bool = false,
        notifyDSP: Bool = true
    ) {
        flushPreferences()
        cancelStopTask()
        spatialRenderingActive = false
        // Only resetTimerCountdown() and play() (after resetting timer) may clear .expired.
        playbackState = (playbackState == .expired) ? .expired : target
        if tearDownEngine {
            tearDown()
        } else {
            if notifyDSP {
                send(updateNowPlaying: false)
            }
            audioEngine.engine?.pause()
            audioEngine.markScenePaused()
        }
        // Cancel after the final send() so a full DSP queue cannot recreate a live retry task.
        cancelSendRetry()
        if externalSessionDeactivation {
            audioSession.markExternallyDeactivated()
        } else {
            deactivateAudioSessionIfNeeded()
        }
        updateNowPlaying()
        syncTimers()
    }

    private func handleTimerExpiry() {
        let wasPlaying = playing
        remaining = 0
        playbackState = .expired
        if wasPlaying {
            pause()
        }
    }

    @discardableResult func play() -> Bool {
        play(automatic: false)
    }

    private func abortAutomaticPlaybackForRouteLoss() {
        if !rebuilding && audioEngine.engine != nil {
            outputRouteChanged()
        } else {
            haltPlayback(target: .idle, notifyDSP: false)
        }
    }

    @discardableResult private func play(automatic: Bool) -> Bool {
        cancelStopTask()
        syncBackgroundState()
        flushPreferences()
        let lostRouteBeforeActivate = refreshOutputRoute(pauseOnDeviceChange: false)
        if automatic && lostRouteBeforeActivate {
            abortAutomaticPlaybackForRouteLoss()
            return false
        }
        let wasExpiredBeforePlay = (playbackState == .expired)
        var didResetExpiredTimer = false
        do {
            var shouldCushion = false
            if !sessionDisabledForOffline {
                try audioSession.activate(preferredBufferDuration: isBackgrounded ? 0.0853 : 0.0464)
                let lostRouteAfterActivate = refreshOutputRoute(pauseOnDeviceChange: false)
                if automatic && lostRouteAfterActivate {
                    abortAutomaticPlaybackForRouteLoss()
                    return false
                }
                let currentVolume = audioSession.outputVolume
                if !isBuiltInSpeaker && currentVolume > highVolumeThreshold {
                    cushionTriggerVolume = currentVolume
                    shouldCushion = true
                }
            }
            if playbackState == .expired || dspFinished() {
                didResetExpiredTimer = true
                timerStartRemaining = -1
                timerRevision &+= 1
                remaining = preferences.timer == 0 ? -1 : Double(preferences.timer * 60)
                if playbackState == .expired {
                    playbackState = .idle
                }
            }
            if audioEngine.engine == nil {
                #if AUDIO_TESTING
                try buildEngine(offlineRate: testOfflineSampleRate)
                #else
                try buildEngine()
                #endif
            }
            playbackState = .playing(cushioned: shouldCushion)
            send(updateNowPlaying: false)
            try audioEngine.engine?.start()
            if hasPendingSend {
                send(updateNowPlaying: false)
            }
            spatialRenderingActive = audioEngine.isRunning && audioEngine.isSpatialGraph
            activeError = nil
            nowPlaying.claim()
            updateNowPlaying()
            syncTimers()
            return true
        } catch {
            haltPlayback(target: (wasExpiredBeforePlay && !didResetExpiredTimer) ? .expired : .idle)
            activeError = .startFailed
            return false
        }
    }

    func pause(immediate: Bool = false) {
        let previous = playbackState
        let expired = refreshRemainingFromDSP()
        flushPreferences()
        spatialRenderingActive = false

        // Preserve an active smooth fade-out task on repeated non-immediate Pause calls
        // so the stop task completes and deactivates the iOS audio session cleanly.
        if !immediate && stopTask != nil {
            switch previous {
            case .fadingOut:
                if expired { playbackState = .expired }
                updateNowPlaying()
                syncTimers()
                return
            case .expired:
                updateNowPlaying()
                syncTimers()
                return
            default:
                break
            }
        }

        let target: PlaybackState
        let shouldFade: Bool
        if expired || previous == .expired {
            target = .expired
            shouldFade = !immediate && audioEngine.isRunning
        } else if immediate {
            target = .idle
            shouldFade = false
        } else if case .playing(let cushioned) = previous {
            // Preserve cushion through fade-out so pausing never jumps louder.
            target = .fadingOut(cushioned: cushioned)
            shouldFade = true
        } else {
            target = .idle
            shouldFade = false
        }

        if !shouldFade {
            haltPlayback(target: target)
            return
        }
        playbackState = target
        send(updateNowPlaying: false)
        cancelStopTask()
        updateNowPlaying()
        syncTimers()
        let fadeDelay = stopFadeDurationNanoseconds
        stopTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: fadeDelay)
            guard !Task.isCancelled, let self, !self.playing else { return }
            self.stopTask = nil
            self.haltPlayback(
                target: self.playbackState == .expired ? .expired : .idle,
                notifyDSP: false
            )
        }
    }

    func buildEngine(offlineRate: Double? = nil) throws {
        offlineRendering = offlineRate != nil
        sceneMotionTime = 0
        scenePositions = sceneEmitters.map { $0.motion.position(base: $0.position, time: sceneMotionTime) }
        try audioEngine.build(
            seed: seed,
            headTracking: preferences.headTracking,
            offlineRate: offlineRate
        )
        sampleRate = audioEngine.sampleRate
        updatePositions()
        send(updateNowPlaying: false)
    }

    func tearDown() {
        flushPreferences()
        cancelSendRetry()
        nowPlaying.cancelArtwork()
        hasPendingSend = false
        spatialRenderingActive = false
        audioEngine.tearDown()
        syncTimers()
    }

    func outputRouteChanged() {
        pause(immediate: true)
        rebuildIfNeeded()
    }

    private func snapshotTimerStateBeforeStop() -> Bool {
        var expired = false
        // Stop first: revision and remaining must describe the same completed render block.
        audioEngine.engine?.stop()
        if audioEngine.hasActiveDSP, dspTimerRevision() == timerRevision {
            let dspRem = dspRemaining()
            if dspFinished() || (preferences.timer > 0 && dspRem <= 0) {
                expired = true
                timerStartRemaining = -1
                remaining = 0
            } else {
                timerStartRemaining = dspRem
                if preferences.timer > 0 {
                    remaining = dspRem
                }
            }
        }
        return expired
    }

    func rebuildIfNeeded() {
        guard !rebuilding, audioEngine.engine != nil else { return }
        rebuilding = true
        defer { rebuilding = false }
        let wasPlaying = playing
        let snapshotExpired = snapshotTimerStateBeforeStop()
        let expired = (playbackState == .expired) || snapshotExpired
        if wasPlaying && !expired {
            tearDown()
            timerRevision &+= 1
            _ = play(automatic: true)
            return
        }
        let target: PlaybackState
        if expired {
            target = .expired
        } else if case .fadingOut = playbackState {
            target = .idle
        } else {
            target = playbackState
        }
        haltPlayback(target: target, tearDownEngine: true)
        timerRevision &+= 1
    }

    // MARK: - Spatial Motion & Timer Scheduling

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
        if changed && playing && !sessionDisabledForOffline {
            // Larger IO buffer when locked cuts audio-thread wakeups nearly in half;
            // smaller buffer in foreground keeps live slider morphing immediate.
            audioSession.setPreferredBufferDuration(backgrounded ? 0.0853 : 0.0464)
        }
        if !backgrounded && playing {
            pollPlaybackStatus()
        }
        syncTimers()
    }

    func syncTimers() {
        let expiredNow = scheduler.sync(
            playing: playing,
            timersDisabled: timersDisabledForOffline,
            hasTimer: preferences.timer > 0 && remaining >= 0,
            isBackgrounded: isBackgrounded,
            shouldAnimate: hasContinuousSceneMotion || needsScenePositionEasing,
            refreshRemaining: { [weak self] in
                guard let self else { return -1 }
                self.refreshRemainingFromDSP()
                return self.remaining
            },
            isExpired: { [weak self] in self?.isDSPExpired() ?? false },
            onPoll: { [weak self] in self?.pollPlaybackStatus() },
            onOneShotFired: { [weak self] in
                self?.pollPlaybackStatus()
                self?.syncTimers()
            },
            onMotionTick: { [weak self] elapsed in
                guard let self, self.playing, !self.timersDisabledForOffline else {
                    self?.syncTimers()
                    return
                }
                self.advanceMotion(seconds: elapsed)
            }
        )
        if expiredNow {
            handleTimerExpiry()
        }
    }

    @discardableResult private func refreshRemainingFromDSP() -> Bool {
        guard audioEngine.hasActiveDSP,
              dspTimerRevision() == timerRevision else { return false }
        let dspRem = dspRemaining()
        if dspFinished() {
            remaining = 0
            return true
        }
        remaining = dspRem
        return false
    }

    func pollPlaybackStatus() {
        if refreshRemainingFromDSP() {
            handleTimerExpiry()
        }
    }

    func advanceMotion(seconds: Double) {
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
    }

    private func updatePositions() {
        let count = min(audioEngine.spatialNodes.count, scenePositions.count)
        for i in 0..<count {
            audioEngine.spatialNodes[i].position = scenePositions[i]
        }
        #if AUDIO_TESTING
        spatialDisplay.positions = Array(scenePositions.prefix(sceneEmitters.count))
        #endif
    }

    // MARK: - Platform Route, Interruption & Media Reset

    @discardableResult private func refreshOutputRoute(pauseOnDeviceChange: Bool = true) -> Bool {
        #if AUDIO_TESTING
        let route = testRouteQueryOverride?() ?? audioEngine.queryOutputRoute()
        #else
        let route = audioEngine.queryOutputRoute()
        #endif
        if outputDeviceName != route.name { outputDeviceName = route.name }
        if isBuiltInSpeaker != route.isBuiltInSpeaker { isBuiltInSpeaker = route.isBuiltInSpeaker }
        if pauseOnDeviceChange && route.deviceChanged { outputRouteChanged() }
        return route.deviceChanged
    }

    private func handleSystemVolumeChange(_ newVolume: Float) {
        guard case .playing(cushioned: true) = playbackState else { return }
        // Release the soft start once volume drops to a safe level or the user turns it up.
        // Turning volume down while still above threshold keeps the cushion active so loudness never jumps up.
        if newVolume <= highVolumeThreshold || newVolume >= cushionTriggerVolume + 0.015 {
            releaseVolumeCushion()
        } else if newVolume < cushionTriggerVolume - 0.005 {
            cushionTriggerVolume = newVolume
        }
    }

    private func observe(_ name: Notification.Name, _ action: @escaping @MainActor (AudioModel) -> Void) {
        observers.observers.append(NotificationCenter.default.addObserver(
            forName: name, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        })
    }

    #if os(iOS)
    private func rebuildIfOutputChanged() {
        let stoppedWhilePlaying = playing && !audioEngine.isRunning
        if audioEngine.iosHardwareFormatChanged() || stoppedWhilePlaying { rebuildIfNeeded() }
    }
    #endif

    private func installNotifications() {
        #if os(iOS)
        observe(UIApplication.didEnterBackgroundNotification) { $0.setBackgrounded(true) }
        observe(UIApplication.willEnterForegroundNotification) { $0.setBackgrounded(false) }
        observe(UIApplication.willResignActiveNotification) { $0.flushPreferences() }
        observe(UIApplication.willTerminateNotification) { $0.flushPreferences() }
        observers.volumeObserver = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let newVolume = change.newValue else { return }
            Task { @MainActor in self?.handleSystemVolumeChange(newVolume) }
        }
        observers.observers.append(NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] n in
            let type = (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            let options = n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            MainActor.assumeIsolated { self?.interruption(type, options: options) }
        })
        observers.observers.append(NotificationCenter.default.addObserver(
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
                    self.rebuildIfOutputChanged()
                }
            }
        })
        observe(AVAudioSession.spatialPlaybackCapabilitiesChangedNotification) { model in
            model.objectWillChange.send()
            model.refreshOutputRoute()
            model.rebuildIfOutputChanged()
        }
        observe(AVAudioSession.mediaServicesWereResetNotification) { $0.resetMedia() }
        #elseif os(macOS)
        observe(NSApplication.willResignActiveNotification) { $0.flushPreferences() }
        observe(NSApplication.willTerminateNotification) { $0.flushPreferences() }
        #endif

        observers.observers.append(NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let changedEngine = notification.object as? AVAudioEngine
            MainActor.assumeIsolated {
                guard let self, changedEngine === self.audioEngine.engine, !self.offlineRendering else { return }
                self.refreshOutputRoute()
                guard changedEngine === self.audioEngine.engine else { return }
                self.rebuildIfNeeded()
            }
        })
    }

    private func resetMedia() {
        nowPlaying.cancelArtwork()
        let snapshotExpired = snapshotTimerStateBeforeStop()
        let target: PlaybackState = (playbackState == .expired || snapshotExpired) ? .expired : .idle
        haltPlayback(target: target, externalSessionDeactivation: true, tearDownEngine: true)
        timerRevision &+= 1
        activeError = .mediaReset
    }

    private func handleInterruption(began: Bool, shouldResume: Bool) {
        if began {
            let resumeOnEnd = playing
            let expiredBefore = (playbackState == .expired) || refreshRemainingFromDSP() || isDSPExpired()
            if expiredBefore {
                remaining = 0
            }
            haltPlayback(target: expiredBefore ? .expired : .idle, externalSessionDeactivation: true)
            let expiredAfter = (playbackState == .expired) || refreshRemainingFromDSP() || isDSPExpired()
            if expiredAfter {
                remaining = 0
                playbackState = .expired
            } else {
                playbackState = .interrupted(resumeOnEnd: resumeOnEnd)
            }
        } else {
            guard case .interrupted(let resumeOnEnd) = playbackState else { return }
            playbackState = .idle
            if resumeOnEnd && shouldResume {
                _ = play(automatic: true)
            }
        }
    }

    #if os(iOS)
    private func interruption(_ type: AVAudioSession.InterruptionType?, options: UInt) {
        if type == .began {
            handleInterruption(began: true, shouldResume: false)
        } else if type == .ended {
            handleInterruption(
                began: false,
                shouldResume: AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume)
            )
        }
    }
    #endif

    private func updateNowPlaying() {
        let scene = preferences.scene
        let allowArtwork = playing && !timersDisabledForOffline
        nowPlaying.update(
            scene: scene,
            title: title,
            subtitle: subtitle,
            playing: playing,
            allowArtwork: allowArtwork,
            isCurrent: { [weak self] in
                guard let self else { return false }
                return self.playing && !self.timersDisabledForOffline && self.preferences.scene == scene
            }
        )
    }
}

#if AUDIO_TESTING
@MainActor final class SpatialDisplayState: ObservableObject {
    @Published var positions: [AVAudio3DPoint] = []
}

extension AudioModel {
    var headphoneRenderingConfigured: Bool { audioEngine.environment?.outputType == .headphones }
    var spatialOutputGain: Float? { audioEngine.environment?.outputVolume }
    var hasOutputLimiter: Bool {
        guard let limiter = audioEngine.outputLimiter else { return false }
        return limiter.audioComponentDescription.componentSubType == kAudioUnitSubType_PeakLimiter
    }
    var hasNoOutputEQ: Bool {
        guard let engine = audioEngine.engine else { return false }
        return engine.attachedNodes.compactMap { $0 as? AVAudioUnitEQ }.isEmpty
    }
    var automaticRenderingConfigured: Bool {
        guard let environment = audioEngine.environment,
              audioEngine.spatialNodes.count == Int(STILL_SCENE_EMITTERS) else { return false }
        return environment.outputType == (offlineRendering ? .headphones : .auto) &&
            audioEngine.spatialNodes.allSatisfy { $0.renderingAlgorithm == .auto && $0.sourceMode == .pointSource }
    }
    var outputChannelCount: AVAudioChannelCount {
        guard let engine = audioEngine.engine else { return 0 }
        return offlineRendering
            ? engine.manualRenderingFormat.channelCount
            : engine.outputNode.outputFormat(forBus: 0).channelCount
    }
    var outputFormatDescription: String {
        guard sampleRate > 0, let engine = audioEngine.engine else { return "Detected when playback starts" }
        if offlineRendering { return "\(Int(sampleRate)) Hz · \(outputChannelCount) channels · offline" }
        let hardware = engine.outputNode.outputFormat(forBus: 0)
        return "\(Int(sampleRate)) Hz render · \(Int(hardware.sampleRate)) Hz / \(hardware.channelCount) device channels"
    }

    func startOffline(sampleRate: Double) throws {
        tearDown()
        try buildEngine(offlineRate: sampleRate)
        playbackState = .playing(cushioned: false)
        send(updateNowPlaying: false)
        try audioEngine.engine?.start()
        spatialRenderingActive = audioEngine.isRunning && audioEngine.isSpatialGraph
    }

    func renderOffline(frames: AVAudioFrameCount = 1024) throws -> AVAudioPCMBuffer {
        let engine = audioEngine.engine!
        advanceMotion(seconds: Double(frames) / engine.manualRenderingFormat.sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: frames)!
        guard try engine.renderOffline(frames, to: buffer) == .success else {
            throw NSError(domain: "Still.Test", code: 1)
        }
        return buffer
    }

    func finishOffline() {
        playbackState = .idle
        tearDown()
    }
}
#endif
