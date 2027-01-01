import AVFoundation
import NoiseDSP
#if os(macOS)
import CoreAudio
import Security
#endif

// Holds audio graph and DSP handles so deinit can tear down safely on the main queue
// even if the final reference to SpatialAudioEngine drops off-main.
private final class EngineResources: @unchecked Sendable {
    var engine: AVAudioEngine?
    var stereoSource: AVAudioSourceNode?
    var primaryDSP: OpaquePointer?
    var sceneEngine: OpaquePointer?
    var spatialDSPs: [OpaquePointer] = []
    var spatialNodes: [AVAudioSourceNode] = []
    var environment: AVAudioEnvironmentNode?
    var loadedReverbPreset: Int32 = -1
    var outputLimiter: AVAudioUnitEffect?
    var checkDSP: OpaquePointer?
    var checkNode: AVAudioSourceNode?
    #if os(macOS)
    var defaultDeviceListener: AudioObjectPropertyListenerBlock?
    #endif

    func tearDown() {
        engine?.stop()
        if let stereoSource { engine?.detach(stereoSource) }
        for node in spatialNodes { engine?.detach(node) }
        if let checkNode { engine?.detach(checkNode) }
        if let environment { engine?.detach(environment) }
        if let outputLimiter { engine?.detach(outputLimiter) }
        stereoSource = nil
        engine = nil
        environment = nil
        loadedReverbPreset = -1
        outputLimiter = nil
        spatialNodes = []
        if spatialDSPs.isEmpty {
            if let primaryDSP { noise_destroy(primaryDSP) }
        } else {
            for pointer in spatialDSPs { noise_destroy(pointer) }
        }
        spatialDSPs = []
        primaryDSP = nil
        if let sceneEngine { noise_scene_destroy(sceneEngine) }
        sceneEngine = nil
        if let checkDSP { noise_destroy(checkDSP) }
        checkDSP = nil
        checkNode = nil
    }

    func stopDeviceMonitoring() {
        #if os(macOS)
        guard let listener = defaultDeviceListener else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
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

// Owns the AVAudioEngine graph, AVAudioEnvironmentNode, mono point emitters,
// and opaque C++ NoiseDSP handles. Real-time render blocks capture only raw pointers.
@MainActor final class SpatialAudioEngine {
    private let resources = EngineResources()

    var engine: AVAudioEngine? { resources.engine }
    var stereoSource: AVAudioSourceNode? { resources.stereoSource }
    var primaryDSP: OpaquePointer? { resources.primaryDSP }
    var sceneEngine: OpaquePointer? { resources.sceneEngine }
    var spatialDSPs: [OpaquePointer] { resources.spatialDSPs }
    var spatialNodes: [AVAudioSourceNode] { resources.spatialNodes }
    var environment: AVAudioEnvironmentNode? { resources.environment }
    var outputLimiter: AVAudioUnitEffect? { resources.outputLimiter }
    var checkDSP: OpaquePointer? { resources.checkDSP }
    var checkNode: AVAudioSourceNode? { resources.checkNode }
    var isRunning: Bool { resources.engine?.isRunning == true }
    var hasActiveDSP: Bool { resources.sceneEngine != nil || resources.primaryDSP != nil }
    var isSpatialGraph: Bool { !resources.spatialNodes.isEmpty }
    private(set) var sampleRate = 0.0

    func setUseCustomLayerMode(_ custom: Bool) {
        if let sceneEngine = resources.sceneEngine {
            noise_scene_set_bypass(sceneEngine, custom ? 1 : 0)
        }
    }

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

    nonisolated private static func zeroBuffers(_ list: UnsafeMutableAudioBufferListPointer) {
        for buffer in list {
            if let data = buffer.mData, buffer.mDataByteSize > 0 {
                memset(data, 0, Int(buffer.mDataByteSize))
            }
        }
    }

    nonisolated static func monoSource(pointer: OpaquePointer, format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { isSilence, _, frameCount, buffers in
            let list = UnsafeMutableAudioBufferListPointer(buffers)
            guard !list.isEmpty else {
                isSilence.pointee = true
                return kAudio_ParamError
            }
            guard list.count == 1, let data = list[0].mData else {
                Self.zeroBuffers(list)
                isSilence.pointee = true
                return kAudio_ParamError
            }
            let stride = UInt32(MemoryLayout<Float>.stride)
            let capacityFrames = list[0].mDataByteSize / stride
            let frames = min(frameCount, capacityFrames)
            guard frames > 0 else {
                Self.zeroBuffers(list)
                isSilence.pointee = true
                return noErr
            }
            if frames < frameCount {
                Self.zeroBuffers(list)
            }
            noise_render(pointer, data.assumingMemoryBound(to: Float.self), nil, frames)
            return noErr
        }
    }

    nonisolated private static func productMonoSource(
        sceneEngine: OpaquePointer,
        channelIndex: Int32,
        fallbackPointer: OpaquePointer?,
        format: AVAudioFormat
    ) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { isSilence, timestamp, frameCount, buffers in
            let list = UnsafeMutableAudioBufferListPointer(buffers)
            guard !list.isEmpty else {
                isSilence.pointee = true
                return kAudio_ParamError
            }
            guard list.count == 1, let data = list[0].mData else {
                Self.zeroBuffers(list)
                isSilence.pointee = true
                return kAudio_ParamError
            }
            let stride = UInt32(MemoryLayout<Float>.stride)
            let capacityFrames = list[0].mDataByteSize / stride
            let frames = min(frameCount, capacityFrames)
            guard frames > 0 else {
                Self.zeroBuffers(list)
                isSilence.pointee = true
                return noErr
            }
            if frames < frameCount {
                Self.zeroBuffers(list)
            }
            let out = data.assumingMemoryBound(to: Float.self)
            let sampleTime: Int64
            if (timestamp.pointee.mFlags.rawValue & AudioTimeStampFlags.sampleTimeValid.rawValue) != 0,
               timestamp.pointee.mSampleTime.isFinite,
               timestamp.pointee.mSampleTime >= Double(Int64.min / 2),
               timestamp.pointee.mSampleTime <= Double(Int64.max / 2) {
                sampleTime = Int64(timestamp.pointee.mSampleTime.rounded())
            } else {
                sampleTime = 0
            }
            #if AUDIO_TESTING
            if let fallbackPointer, noise_scene_get_bypass(sceneEngine) != 0 {
                noise_render(fallbackPointer, out, nil, frames)
            } else {
                noise_scene_render_channel(sceneEngine, channelIndex, sampleTime, out, frames)
            }
            #else
            _ = fallbackPointer
            noise_scene_render_channel(sceneEngine, channelIndex, sampleTime, out, frames)
            #endif
            return noErr
        }
    }

    nonisolated private static func makeStereoSource(pointer: OpaquePointer, format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { isSilence, _, frameCount, buffers -> OSStatus in
            let list = UnsafeMutableAudioBufferListPointer(buffers)
            guard !list.isEmpty else {
                isSilence.pointee = true
                return noErr
            }
            let stride = UInt32(MemoryLayout<Float>.stride)
            var frames = frameCount
            for buffer in list {
                guard buffer.mData != nil else {
                    Self.zeroBuffers(list)
                    isSilence.pointee = true
                    return noErr
                }
                let capacityFrames = buffer.mDataByteSize / stride
                if capacityFrames < frames {
                    frames = capacityFrames
                }
            }
            guard frames > 0, let first = list[0].mData else {
                Self.zeroBuffers(list)
                isSilence.pointee = true
                return noErr
            }
            if frames < frameCount {
                Self.zeroBuffers(list)
            }
            let left = first.assumingMemoryBound(to: Float.self)
            let right = list.count > 1 ? list[1].mData?.assumingMemoryBound(to: Float.self) : nil
            noise_render(pointer, left, right, frames)
            if list.count > 2 {
                for index in 2..<list.count {
                    if let extra = list[index].mData, list[index].mDataByteSize > 0 {
                        memset(extra, 0, Int(list[index].mDataByteSize))
                    }
                }
            }
            return noErr
        }
    }

    func build(
        spatial: Bool,
        product: Bool,
        emitterCount: Int,
        seed: UInt64,
        includeDiagnosticReference: Bool,
        headTracking: Bool = true,
        offlineRate: Double? = nil
    ) throws {
        tearDown()
        let newEngine = AVAudioEngine()
        let hardware = offlineRate == nil ? newEngine.outputNode.outputFormat(forBus: 0) : nil
        let sr = offlineRate ?? hardware!.sampleRate
        guard sr.isFinite, sr > 0, offlineRate != nil || hardware!.channelCount > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2) else {
            throw NSError(
                domain: "Still.Audio",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "No output device is available."]
            )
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
        if spatial {
            let count = max(1, emitterCount)
            resources.engine = newEngine
            sampleRate = sr

            if product {
                guard let sEngine = noise_scene_create(sr, seed) else {
                    tearDown()
                    throw NSError(domain: "Still.Audio", code: 2, userInfo: [NSLocalizedDescriptionKey: "Could not create v3 spatial scene engine."])
                }
                resources.sceneEngine = sEngine
            }

            let allocateLegacyDSPs: Bool
            #if AUDIO_TESTING
            allocateLegacyDSPs = true
            #else
            allocateLegacyDSPs = !product
            #endif
            if allocateLegacyDSPs {
                guard let ptr = noise_create(sr, seed) else {
                    tearDown()
                    throw NSError(domain: "Still.Audio", code: 2)
                }
                resources.primaryDSP = ptr
                for i in 0..<count {
                    guard let pointer = i == 0 ? ptr : noise_create(sr, seed &+ UInt64(i) &* 7919) else {
                        tearDown()
                        throw NSError(
                            domain: "Still.Audio",
                            code: 2,
                            userInfo: [NSLocalizedDescriptionKey: "Could not create spatial sources."]
                        )
                    }
                    resources.spatialDSPs.append(pointer)
                }
            }

            let space = AVAudioEnvironmentNode()
            Self.configureSpatialEnvironment(space, offline: offlineRate != nil, headTracking: headTracking)
            resources.environment = space
            newEngine.attach(space)

            if product {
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
                    throw NSError(
                        domain: "Still.Audio",
                        code: Int(status),
                        userInfo: [NSLocalizedDescriptionKey: "Could not configure output peak protection."]
                    )
                }
                newEngine.connect(space, to: limiter, format: format)
                newEngine.connect(limiter, to: newEngine.mainMixerNode, format: format)
                newEngine.mainMixerNode.outputVolume = SoundScene.outputCeiling
            } else {
                newEngine.connect(space, to: newEngine.mainMixerNode, format: format)
            }

            let mono = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1)!
            for idx in 0..<count {
                let emitter: AVAudioSourceNode
                if product, let sEngine = resources.sceneEngine {
                    let fallback = idx < resources.spatialDSPs.count ? resources.spatialDSPs[idx] : nil
                    emitter = Self.productMonoSource(
                        sceneEngine: sEngine,
                        channelIndex: Int32(idx),
                        fallbackPointer: fallback,
                        format: mono
                    )
                } else {
                    emitter = Self.monoSource(pointer: resources.spatialDSPs[idx], format: mono)
                }
                newEngine.attach(emitter)
                newEngine.connect(emitter, to: space, fromBus: 0, toBus: space.nextAvailableInputBus, format: mono)
                Self.configureSpatialEmitter(emitter)
                resources.spatialNodes.append(emitter)
            }
            if includeDiagnosticReference {
                guard let reference = noise_create(sr, seed) else {
                    tearDown()
                    throw NSError(domain: "Still.Audio", code: 2)
                }
                resources.checkDSP = reference
                let emitter = Self.monoSource(pointer: reference, format: mono)
                newEngine.attach(emitter)
                newEngine.connect(emitter, to: space, fromBus: 0, toBus: space.nextAvailableInputBus, format: mono)
                Self.configureSpatialEmitter(emitter)
                resources.checkNode = emitter
            }
            newEngine.prepare()
            return
        }

        guard let ptr = noise_create(sr, seed) else {
            throw NSError(domain: "Still.Audio", code: 2)
        }
        let node = Self.makeStereoSource(pointer: ptr, format: format)
        resources.primaryDSP = ptr
        resources.stereoSource = node
        resources.engine = newEngine
        sampleRate = sr
        newEngine.attach(node)
        newEngine.connect(node, to: newEngine.mainMixerNode, format: format)
        newEngine.prepare()
    }

    func updateRoomAmbience(enabled: Bool) {
        guard let environment else { return }
        if environment.reverbParameters.enable != enabled {
            environment.reverbParameters.enable = enabled
        }
        let blend: Float = enabled ? 0.15 : 0
        for node in spatialNodes where node.reverbBlend != blend {
            node.reverbBlend = blend
        }
        if let checkNode, checkNode.reverbBlend != blend {
            checkNode.reverbBlend = blend
        }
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

    #if AUDIO_TESTING
    func replaceReferenceEmitter(_ reference: AVAudioSourceNode) throws {
        guard let engine, let environment, let checkNode else {
            tearDown()
            throw NSError(
                domain: "Still.Test",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Reference injection requires the spatial graph."]
            )
        }
        let mono = checkNode.outputFormat(forBus: 0)
        engine.detach(checkNode)
        engine.attach(reference)
        engine.connect(reference, to: environment, fromBus: 0, toBus: environment.nextAvailableInputBus, format: mono)
        Self.configureSpatialEmitter(reference)
        resources.checkNode = reference
    }
    #endif

    func tearDown() {
        resources.tearDown()
    }

    // MARK: - Output Route Query & Monitoring

    func queryOutputRoute() -> (name: String, deviceChanged: Bool, isBuiltInSpeaker: Bool) {
        #if os(macOS)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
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
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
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

    func stopDeviceMonitoring() {
        resources.stopDeviceMonitoring()
    }
}
