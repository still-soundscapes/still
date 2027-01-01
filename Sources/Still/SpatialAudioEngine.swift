import AVFoundation
import NoiseDSP
#if os(macOS)
import CoreAudio
import Security
#endif

// Holds audio graph and DSP handles so deinit can tear down safely on the main queue
// even if the final reference to SpatialAudioEngine drops off-main.
#if os(macOS)
private let defaultOutputAddress = AudioObjectPropertyAddress(
    mSelector: kAudioHardwarePropertyDefaultOutputDevice,
    mScope: kAudioObjectPropertyScopeGlobal,
    mElement: kAudioObjectPropertyElementMain
)
#endif

private final class EngineResources: @unchecked Sendable {
    var engine: AVAudioEngine?
    var sceneEngine: OpaquePointer?
    var spatialNodes: [AVAudioSourceNode] = []
    var environment: AVAudioEnvironmentNode?
    var loadedReverbPreset: Int32 = -1
    var outputLimiter: AVAudioUnitEffect?
    #if os(macOS)
    var defaultDeviceListener: AudioObjectPropertyListenerBlock?
    #endif

    func tearDown() {
        engine?.stop()
        for node in spatialNodes { engine?.detach(node) }
        if let environment { engine?.detach(environment) }
        if let outputLimiter { engine?.detach(outputLimiter) }
        engine = nil
        environment = nil
        loadedReverbPreset = -1
        outputLimiter = nil
        spatialNodes = []
        if let sceneEngine { noise_scene_destroy(sceneEngine) }
        sceneEngine = nil
    }

    func stopDeviceMonitoring() {
        #if os(macOS)
        guard let listener = defaultDeviceListener else { return }
        var address = defaultOutputAddress
        _ = AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.main,
            listener
        )
        defaultDeviceListener = nil
        #endif
    }
}

// Owns the AVAudioEngine graph, AVAudioEnvironmentNode, 12 mono point emitters,
// PeakLimiter safety net, and opaque C++ NoiseSceneEngine handle.
// Real-time render blocks capture only raw pointers.
@MainActor final class SpatialAudioEngine {
    private let resources = EngineResources()

    var engine: AVAudioEngine? { resources.engine }
    var sceneEngine: OpaquePointer? { resources.sceneEngine }
    var spatialNodes: [AVAudioSourceNode] { resources.spatialNodes }
    var environment: AVAudioEnvironmentNode? { resources.environment }
    var outputLimiter: AVAudioUnitEffect? { resources.outputLimiter }
    var isRunning: Bool { resources.engine?.isRunning == true }
    var hasActiveDSP: Bool { resources.sceneEngine != nil }
    var isSpatialGraph: Bool { !resources.spatialNodes.isEmpty }
    private(set) var sampleRate = 0.0

    func markScenePaused() {
        if let sceneEngine = resources.sceneEngine {
            noise_scene_mark_paused(sceneEngine)
        }
    }

    struct OutputRouteDescriptor: Equatable {
        let portSignature: Set<String>
        let hasNonSpeakerOutput: Bool
    }

    static func didLosePrivateRoute(previous: OutputRouteDescriptor?, current: OutputRouteDescriptor) -> Bool {
        guard let previous, previous.hasNonSpeakerOutput else { return false }
        if !current.hasNonSpeakerOutput { return true }
        return previous.portSignature.isDisjoint(with: current.portSignature)
    }

    #if os(macOS)
    private(set) var outputDeviceID = AudioDeviceID(0)
    private var outputDeviceSeeded = false
    #else
    private var builtIOSRouteSignature: String?
    private var lastIOSRoute: OutputRouteDescriptor?
    #endif

    deinit {
        let box = resources
        if Thread.isMainThread {
            box.stopDeviceMonitoring()
            box.tearDown()
        } else {
            DispatchQueue.main.async {
                box.stopDeviceMonitoring()
                box.tearDown()
            }
        }
    }

    static var headTrackingRequested: Bool {
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return (SecTaskCopyValueForEntitlement(task, "com.apple.developer.coremotion.head-pose" as CFString, nil) as? Bool) == true
        #elseif os(iOS) && STILL_SPATIAL_CAPABILITIES && !targetEnvironment(simulator)
        // Only the entitlement-bearing device build opts in; signing is checked before installation.
        return true
        #else
        return false
        #endif
    }

    // Let Apple choose live route rendering; offline tests identify intended headphones.
    static func configureSpatialEnvironment(_ space: AVAudioEnvironmentNode, offline: Bool = false, headTracking: Bool = true) {
        space.outputType = offline ? .headphones : .auto
        space.listenerPosition = AVAudio3DPoint(x: 0, y: 0, z: 0)
        space.listenerAngularOrientation = AVAudio3DAngularOrientation(yaw: 0, pitch: 0, roll: 0)
        #if !targetEnvironment(simulator)
        if #available(macOS 15.0, iOS 18.0, *), headTrackingRequested, !offline {
            space.isListenerHeadTrackingEnabled = headTracking
        }
        #endif
        // Optional synthetic ambience, not geometry-based reflections. Dry by default.
        space.reverbParameters.loadFactoryReverbPreset(.smallRoom)
        space.reverbParameters.level = -6
        space.reverbParameters.enable = false
        space.outputVolume = 0.5 // 6 dB headroom for HRTF peaks after summing.
    }

    func updateHeadTracking(enabled: Bool) {
        #if !targetEnvironment(simulator)
        guard let environment, Self.headTrackingRequested else { return }
        if #available(macOS 15.0, iOS 18.0, *) {
            if environment.isListenerHeadTrackingEnabled != enabled {
                environment.isListenerHeadTrackingEnabled = enabled
                if !enabled {
                    environment.listenerAngularOrientation = AVAudio3DAngularOrientation(yaw: 0, pitch: 0, roll: 0)
                }
            }
        }
        #endif
    }

    static func configureSpatialEmitter(_ emitter: AVAudioSourceNode) {
        emitter.sourceMode = .pointSource
        emitter.renderingAlgorithm = .auto
        emitter.reverbBlend = 0
    }

    private static func buildError(_ code: Int, _ message: String = "Could not create audio sources.") -> NSError {
        NSError(domain: "Still.Audio", code: code, userInfo: [NSLocalizedDescriptionKey: message])
    }

    nonisolated private static func zeroBuffers(_ list: UnsafeMutableAudioBufferListPointer) {
        for buffer in list {
            if let data = buffer.mData, buffer.mDataByteSize > 0 {
                memset(data, 0, Int(buffer.mDataByteSize))
            }
        }
    }

    nonisolated private static func monoTarget(
        _ buffers: UnsafeMutablePointer<AudioBufferList>, _ frameCount: UInt32
    ) -> (UnsafeMutablePointer<Float>?, UInt32, OSStatus) {
        let list = UnsafeMutableAudioBufferListPointer(buffers)
        guard list.count == 1, let data = list[0].mData else {
            zeroBuffers(list)
            return (nil, 0, kAudio_ParamError)
        }
        let frames = min(frameCount, list[0].mDataByteSize / UInt32(MemoryLayout<Float>.stride))
        if frames < frameCount { zeroBuffers(list) }
        return (frames > 0 ? data.assumingMemoryBound(to: Float.self) : nil, frames, noErr)
    }

    nonisolated private static func sceneMonoSource(
        sceneEngine: OpaquePointer,
        channelIndex: Int32,
        format: AVAudioFormat
    ) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { isSilence, _, frameCount, buffers in
            let (out, frames, status) = Self.monoTarget(buffers, frameCount)
            guard let out else {
                isSilence.pointee = true
                return status
            }
            noise_scene_render_channel(sceneEngine, channelIndex, 0, out, frames)
            return noErr
        }
    }

    func build(
        seed: UInt64 = 2026,
        headTracking: Bool = true,
        offlineRate: Double? = nil
    ) throws {
        tearDown()
        let newEngine = AVAudioEngine()
        let hardware = offlineRate == nil ? newEngine.outputNode.outputFormat(forBus: 0) : nil
        let sr = offlineRate ?? hardware!.sampleRate
        guard sr.isFinite, sr > 0, offlineRate != nil || hardware!.channelCount > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2) else {
            throw Self.buildError(1, "No output device is available.")
        }
        // Enter manual mode before touching the main mixer, so tests don't inherit device configuration.
        if offlineRate != nil {
            try newEngine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 1024)
        }

        #if os(iOS)
        if offlineRate == nil {
            builtIOSRouteSignature = currentIOSRouteSignature()
        }
        #endif

        resources.engine = newEngine
        sampleRate = sr

        guard let sEngine = noise_scene_create(sr, seed) else {
            tearDown()
            throw Self.buildError(2, "Could not create v3 spatial scene engine.")
        }
        resources.sceneEngine = sEngine

        let space = AVAudioEnvironmentNode()
        Self.configureSpatialEnvironment(space, offline: offlineRate != nil, headTracking: headTracking)
        resources.environment = space
        newEngine.attach(space)

        // Neutral 0 dB peak limiter purely as a safety net for rare summed/HRTF peaks.
        let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
            componentType: kAudioUnitType_Effect,
            componentSubType: kAudioUnitSubType_PeakLimiter,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        ))
        resources.outputLimiter = limiter
        newEngine.attach(limiter)
        let status = AudioUnitSetParameter(
            limiter.audioUnit,
            kLimiterParam_PreGain,
            kAudioUnitScope_Global,
            0,
            SoundScene.outputGainDB,
            0
        )
        guard status == noErr else {
            tearDown()
            throw Self.buildError(Int(status), "Could not configure output peak protection.")
        }
        newEngine.connect(space, to: limiter, format: format)
        newEngine.connect(limiter, to: newEngine.mainMixerNode, format: format)
        newEngine.mainMixerNode.outputVolume = SoundScene.outputCeiling

        let mono = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1)!
        for idx in 0..<Int(STILL_SCENE_EMITTERS) {
            let emitter = Self.sceneMonoSource(sceneEngine: sEngine, channelIndex: Int32(idx), format: mono)
            newEngine.attach(emitter)
            newEngine.connect(emitter, to: space, fromBus: 0, toBus: space.nextAvailableInputBus, format: mono)
            Self.configureSpatialEmitter(emitter)
            resources.spatialNodes.append(emitter)
        }
        newEngine.prepare()
    }

    func applySceneReverb(layout: StillSceneLayout, emitterBlends: [Float]) {
        guard let environment else { return }
        let enabled = layout.reverbEnable != 0
        if enabled && resources.loadedReverbPreset != layout.reverbPreset {
            let preset: AVAudioUnitReverbPreset
            switch layout.reverbPreset {
            case 1: preset = .mediumRoom
            case 2: preset = .largeRoom
            case 3: preset = .mediumHall
            default: preset = .smallRoom
            }
            environment.reverbParameters.loadFactoryReverbPreset(preset)
            resources.loadedReverbPreset = layout.reverbPreset
        }
        if environment.reverbParameters.level != layout.reverbLevelDB {
            environment.reverbParameters.level = layout.reverbLevelDB
        }
        if environment.reverbParameters.enable != enabled {
            environment.reverbParameters.enable = enabled
        }
        for (i, node) in spatialNodes.enumerated() {
            let blend = (enabled && i < emitterBlends.count) ? emitterBlends[i] : 0
            if node.reverbBlend != blend {
                node.reverbBlend = blend
            }
        }
    }

    func tearDown() {
        resources.tearDown()
    }

    // MARK: - Output Route Query & Monitoring

    func queryOutputRoute() -> (name: String, deviceChanged: Bool, isBuiltInSpeaker: Bool) {
        #if os(macOS)
        var address = defaultOutputAddress
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else {
            return ("No output device", false, false)
        }
        var rawName: Unmanaged<CFString>?
        address.mSelector = kAudioObjectPropertyName
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var newName = "No output device"
        if device != 0,
           AudioObjectGetPropertyData(device, &address, 0, nil, &size, &rawName) == noErr,
           let cfName = rawName?.takeRetainedValue() {
            newName = cfName as String
        }
        let changed = outputDeviceSeeded && device != outputDeviceID
        outputDeviceID = device
        outputDeviceSeeded = true
        return (newName, changed, false)
        #else
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        let names = outputs.map(\.portName).joined(separator: ", ")
        let builtInSpeaker = !outputs.isEmpty && outputs.allSatisfy { $0.portType == .builtInSpeaker }
        let current = OutputRouteDescriptor(
            portSignature: Set(outputs.map { "\($0.portType.rawValue):\($0.uid)" }),
            hasNonSpeakerOutput: outputs.contains { $0.portType != .builtInSpeaker }
        )
        let lostPrivateRoute = Self.didLosePrivateRoute(previous: lastIOSRoute, current: current)
        lastIOSRoute = current
        return (names, lostPrivateRoute, builtInSpeaker)
        #endif
    }

    #if os(iOS)
    private func currentIOSRouteSignature() -> String {
        let session = AVAudioSession.sharedInstance()
        let ports = session.currentRoute.outputs.map { "\($0.portType.rawValue):\($0.uid)" }.joined(separator: "|")
        return "\(ports)@\(Int(session.sampleRate.rounded()))"
    }

    func iosHardwareFormatChanged() -> Bool {
        guard let builtIOSRouteSignature else { return false }
        return currentIOSRouteSignature() != builtIOSRouteSignature
    }
    #endif

    func startDeviceMonitoring(onChange: @escaping @MainActor () -> Void) {
        #if os(macOS)
        guard resources.defaultDeviceListener == nil else { return }
        var address = defaultOutputAddress
        let listener: AudioObjectPropertyListenerBlock = { _, _ in
            MainActor.assumeIsolated { onChange() }
        }
        let status = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.main,
            listener
        )
        if status == noErr {
            resources.defaultDeviceListener = listener
        }
        #endif
    }
}
