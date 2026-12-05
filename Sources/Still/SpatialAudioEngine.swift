import AVFoundation
import NoiseDSP
#if os(macOS)
import CoreAudio
import Security
#endif

// Owns the AVAudioEngine graph, AVAudioEnvironmentNode, mono point emitters,
// and opaque C++ NoiseDSP handles. Real-time render blocks capture only raw pointers.
final class SpatialAudioEngine {
    private(set) var engine: AVAudioEngine?
    private(set) var stereoSource: AVAudioSourceNode?
    private(set) var primaryDSP: OpaquePointer?
    private(set) var spatialDSPs: [OpaquePointer] = []
    private(set) var spatialNodes: [AVAudioSourceNode] = []
    private(set) var environment: AVAudioEnvironmentNode?
    private(set) var outputLimiter: AVAudioUnitEffect?
    private(set) var checkDSP: OpaquePointer?
    private(set) var checkNode: AVAudioSourceNode?
    private(set) var sampleRate = 0.0

    #if os(macOS)
    private var defaultDeviceListener: AudioObjectPropertyListenerBlock?
    private(set) var outputDeviceID = AudioDeviceID(0)
    #else
    private var builtIOSRouteSignature: String?
    #endif

    deinit {
        stopDeviceMonitoring()
        tearDown()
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

    static func monoSource(pointer: OpaquePointer, format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, _, frames, buffers in
            let list = UnsafeMutableAudioBufferListPointer(buffers)
            guard list.count == 1, let data = list[0].mData else { return kAudio_ParamError }
            noise_render(pointer, data.assumingMemoryBound(to: Float.self), nil, frames)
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
        guard let ptr = noise_create(sr, seed) else {
            throw NSError(domain: "Still.Audio", code: 2)
        }

        #if os(iOS)
        if offlineRate == nil {
            builtIOSRouteSignature = currentIOSRouteSignature()
        }
        #endif
        if spatial {
            let count = max(1, emitterCount)
            engine = newEngine
            primaryDSP = ptr
            sampleRate = sr

            for i in 0..<count {
                guard let pointer = i == 0 ? ptr : noise_create(sr, seed &+ UInt64(i) &* 7919) else {
                    tearDown()
                    throw NSError(
                        domain: "Still.Audio",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "Could not create spatial sources."]
                    )
                }
                spatialDSPs.append(pointer)
            }

            let space = AVAudioEnvironmentNode()
            Self.configureSpatialEnvironment(space, offline: offlineRate != nil, headTracking: headTracking)
            environment = space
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
                outputLimiter = limiter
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
            var pointers = spatialDSPs
            if includeDiagnosticReference {
                guard let reference = noise_create(sr, seed) else {
                    tearDown()
                    throw NSError(domain: "Still.Audio", code: 2)
                }
                checkDSP = reference
                pointers.append(reference)
            }

            for pointer in pointers {
                let emitter = Self.monoSource(pointer: pointer, format: mono)
                newEngine.attach(emitter)
                newEngine.connect(emitter, to: space, fromBus: 0, toBus: space.nextAvailableInputBus, format: mono)
                Self.configureSpatialEmitter(emitter)
                if pointer == checkDSP {
                    checkNode = emitter
                } else {
                    spatialNodes.append(emitter)
                }
            }
            newEngine.prepare()
            return
        }

        let node = AVAudioSourceNode(format: format) { _, _, frames, buffers -> OSStatus in
            let list = UnsafeMutableAudioBufferListPointer(buffers)
            guard let first = list[0].mData else { return 0 }
            let left = first.assumingMemoryBound(to: Float.self)
            let right = list.count > 1 ? list[1].mData?.assumingMemoryBound(to: Float.self) : nil
            noise_render(ptr, left, right, frames)
            return 0
        }
        primaryDSP = ptr
        stereoSource = node
        engine = newEngine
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
        self.checkNode = reference
    }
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
        outputLimiter = nil
        spatialNodes = []
        if spatialDSPs.isEmpty {
            if let primaryDSP { noise_destroy(primaryDSP) }
        } else {
            for pointer in spatialDSPs { noise_destroy(pointer) }
        }
        spatialDSPs = []
        primaryDSP = nil
        if let checkDSP { noise_destroy(checkDSP) }
        checkDSP = nil
        checkNode = nil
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
        let changed = device != outputDeviceID
        outputDeviceID = device
        return (newName, changed, false)
        #else
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        let names = outputs.map(\.portName).joined(separator: ", ")
        let builtInSpeaker = !outputs.isEmpty && outputs.allSatisfy { $0.portType == .builtInSpeaker }
        return (names, false, builtInSpeaker)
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

    func startDeviceMonitoring(onChange: @escaping () -> Void) {
        #if os(macOS)
        guard defaultDeviceListener == nil else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let listener: AudioObjectPropertyListenerBlock = { _, _ in
            onChange()
        }
        let status = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.main,
            listener
        )
        if status == noErr {
            defaultDeviceListener = listener
        }
        #endif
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
