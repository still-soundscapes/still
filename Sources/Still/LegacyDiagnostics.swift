import AVFoundation
import Foundation

// Legacy settings/migration types retained for byte-preserving upgrade from
// older UserDefaults blobs (`still.settings`, `still.product.v1`) and standalone diagnostics.

enum SoundPreset: Int, Codable, CaseIterable, Identifiable {
    case white, pink, brown
    var id: Self { self }
    var name: String { ["White", "Pink", "Brownian noise"][rawValue] }
    var detail: String { ["Airy & bright", "Soft & balanced", "Deep & warm"][rawValue] }

    var layers: [(texture: Int, color: Float, level: Double)] {
        switch self {
        case .white: return [(0, 0, 0.72), (0, 0.18, 0.62), (2, 0.5, 0.18), (1, 0.7, 0.12)]
        case .pink: return [(0, 0.9, 0.70), (0, 1.1, 0.65), (2, 1, 0.16), (1, 1.2, 0.20)]
        case .brown: return [(0, 1.8, 0.75), (0, 2, 0.65), (1, 1.8, 0.22), (2, 1.7, 0.08)]
        }
    }
}

enum SoundMovement: String, Codable, CaseIterable, Identifiable {
    case still, flow, swirl
    var id: Self { self }
    var name: String { rawValue.capitalized }
}

struct ProductPreferences: Codable {
    static let key = "still.product.v1"
    static let timers = [0, 15, 30, 60, 120, 240, 480]

    var preset: SoundPreset = .pink
    var movement: SoundMovement = .flow
    var warmth = 0.0
    var timer = 0

    static func load(from defaults: UserDefaults = .standard) -> Self {
        var result = Self()
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode(Self.self, from: data) {
            result = saved
        } else if let data = defaults.data(forKey: "still.settings"),
                  let legacy = try? JSONDecoder().decode(ListeningSettings.self, from: data) {
            if legacy.color.isFinite {
                result.preset = SoundPreset(rawValue: Int(min(2, max(0, legacy.color)).rounded())) ?? .pink
            }
            result.timer = legacy.timer
        }
        result.warmth = result.warmth.isFinite ? min(6, max(-6, result.warmth)) : 0
        if !timers.contains(result.timer) { result.timer = 0 }
        return result
    }
}

struct SpatialSource: Codable {
    var enabled = true
    var texture = 0
    var level = 0.7
    var moving = false

    static let directions = [
        "Front left", "Front right", "Front", "Back",
        "Up", "Down", "Rear left", "Rear right"
    ]
    static let count = directions.count
    static let defaults = (0..<count).map { _ in SpatialSource(texture: 0) }
}

struct ListeningSettings: Codable {
    // Legacy decoding and standalone diagnostic controls; product preferences are separate.
    var spatialEnabled: Bool? = false
    var directionMotion: Bool? = true
    var roomAmbience: Bool? = false
    var sixDirectionHeadphones: Bool? = false
    var spatialRevision: Int? = 3
    var spatialSources: [SpatialSource]? = SpatialSource.defaults
    var volume = 0.35
    var color = 1.0
    var highpass = 20.0
    var lowpass = 18000.0
    var warmth = 0.0
    var presence = 0.0
    var width = 0.55
    var motion = false
    var texture = 0
    var timer = 0
    var seed: UInt64 = 2026
}

#if AUDIO_TESTING
// Position observations and offline inspection helpers belong to standalone diagnostics,
// never to the production SwiftUI view hierarchy.
@MainActor final class SpatialDisplayState: ObservableObject {
    @Published var positions = AudioModel.spatialPositions
    @Published var referencePosition: AVAudio3DPoint?
}

extension AudioModel {
    var headphoneRenderingConfigured: Bool { audioEngine.environment?.outputType == .headphones }
    var spatialOutputGain: Float? { audioEngine.environment?.outputVolume }
    var productBoostDB: Float? { audioEngine.engine?.attachedNodes.compactMap { $0 as? AVAudioUnitEQ }.first?.globalGain }

    var automaticRenderingConfigured: Bool {
        guard let environment = audioEngine.environment, !audioEngine.spatialNodes.isEmpty else { return false }
        return environment.outputType == (offlineRendering ? .headphones : .auto) &&
            audioEngine.spatialNodes.allSatisfy { $0.renderingAlgorithm == .auto && $0.sourceMode == .pointSource } &&
            (audioEngine.checkNode == nil || (audioEngine.checkNode?.renderingAlgorithm == .auto && audioEngine.checkNode?.sourceMode == .pointSource))
    }

    var outputChannelCount: AVAudioChannelCount {
        guard let engine = audioEngine.engine else { return 0 }
        return offlineRendering
            ? engine.manualRenderingFormat.channelCount
            : engine.outputNode.outputFormat(forBus: 0).channelCount
    }

    var spatialSignalEnabled: Bool {
        spatialRenderingActive && settings.volume > 0 && (directionCheck != nil ||
            (settings.spatialSources ?? SpatialSource.defaults).contains { $0.enabled && $0.level > 0 })
    }

    // Engine configuration is not proof of perceived 3D or active personalization.
    var spatialSuccessReported: Bool { spatialSignalEnabled && automaticRenderingConfigured }

    var spatialPlaybackLabel: String {
        if error != nil { return "Audio needs attention" }
        guard settings.spatialEnabled == true else { return "Spatial sound off · stereo selected" }
        guard spatialRenderingActive else { return "Spatial sound paused · press Play" }
        guard spatialSignalEnabled else { return "Spatial sound muted · raise volume or a source level" }
        return "Automatic spatial rendering playing"
    }

    var outputFormatDescription: String {
        guard sampleRate > 0, let engine = audioEngine.engine else { return "Detected when playback starts" }
        if offlineRendering { return "\(Int(sampleRate)) Hz · \(outputChannelCount) channels · offline" }
        let hardware = engine.outputNode.outputFormat(forBus: 0)
        return "\(Int(sampleRate)) Hz render · \(Int(hardware.sampleRate)) Hz / \(hardware.channelCount) device channels"
    }

    var spatialOutputStatus: String {
        "\(outputDeviceName) · \(spatialPlaybackLabel)"
    }

    func chooseColor(_ index: Int) {
        var updated = settings
        updated.texture = 0
        updated.color = Double(index)
        if updated.spatialEnabled == true {
            updated.spatialSources = updated.spatialSources?.map {
                var source = $0
                source.texture = 0
                return source
            }
        }
        settings = updated
    }

    func chooseTexture(_ index: Int) {
        var updated = settings
        updated.texture = index
        if updated.spatialEnabled == true {
            updated.spatialSources = updated.spatialSources?.map {
                var source = $0
                source.texture = index
                return source
            }
        }
        settings = updated
    }

    func setSpatialConfiguration(_ index: Int, _ value: SpatialSource) {
        var configurations = settings.spatialSources ?? SpatialSource.defaults
        configurations[index] = value
        settings.spatialSources = configurations
    }

    func checkDirection(_ index: Int?) {
        guard settings.spatialEnabled == true,
              index == nil || (0..<SpatialSource.count).contains(index!) else { return }
        directionCheck = index
        if index != nil && !playing { play() } else { send() }
    }

    func setSpatialEnabled(_ enabled: Bool) {
        directionCheck = nil
        settings.spatialEnabled = enabled
        rebuildIfNeeded()
    }

    // Exercise variable emitter counts and custom recipes in offline tests.
    func applyCustomEmitters(_ emitters: [SceneEmitter]) {
        usingCustomEmitters = true
        sceneEmitters = emitters
        settings.spatialSources = emitters.map { SpatialSource(level: $0.level) }
        if scenePositions.count < emitters.count {
            scenePositions.append(contentsOf: emitters[scenePositions.count...].map {
                $0.motion.position(base: $0.position, time: sceneMotionTime)
            })
        }
        if audioEngine.engine != nil && productPlayback && emitters.count > audioEngine.spatialNodes.count && !offlineRendering {
            rebuildIfNeeded()
        } else {
            send()
        }
        syncTimers()
    }

    // Exercise the production graph, generators, settings and final stereo mix.
    func startOffline(sampleRate: Double, reference: AVAudioSourceNode? = nil, product: Bool = false) throws {
        tearDown()
        productPlayback = product
        try buildEngine(offlineRate: sampleRate)
        if let reference {
            try audioEngine.replaceReferenceEmitter(reference)
        }
        playing = true
        send()
        try audioEngine.engine?.start()
        spatialRenderingActive = !audioEngine.spatialNodes.isEmpty
    }

    func renderOffline() throws -> AVAudioPCMBuffer {
        let engine = audioEngine.engine!
        advanceMotion(seconds: 1024 / engine.manualRenderingFormat.sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 1024)!
        guard try engine.renderOffline(1024, to: buffer) == .success else {
            throw NSError(domain: "Still.Test", code: 1)
        }
        return buffer
    }

    func finishOffline() {
        playing = false
        tearDown()
    }
}
#endif
