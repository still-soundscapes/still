import AVFoundation
import Foundation
import NoiseDSP

// Legacy settings/migration types retained for byte-preserving upgrade from
// older UserDefaults blobs (`still.settings`, `still.product.v1`) and standalone diagnostics.

enum SoundPreset: Int, Codable, CaseIterable, Identifiable {
    case white, pink, brown
    var id: Self { self }
}

enum SoundMovement: String, Codable, CaseIterable, Identifiable {
    case still, flow, swirl
    var id: Self { self }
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

    func checkDirection(_ index: Int?) {
        guard settings.spatialEnabled == true,
              index == nil || (0..<SpatialSource.count).contains(index!) else { return }
        directionCheck = index
        if index != nil && !playing { play() } else { send() }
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

#if AUDIO_TESTING
// Bounds are compiled configurations. Radius ranges describe uniform volume/area;
// equal radii describe a shell. Azimuth runs clockwise from Apple's -Z forward.
enum SourceRegion {
    case rectilinear(x: ClosedRange<Double>, y: ClosedRange<Double>, z: ClosedRange<Double>)
    case cylindrical(radius: ClosedRange<Double>, azimuth: ClosedRange<Double>, height: ClosedRange<Double>)
    case spherical(radius: ClosedRange<Double>, azimuth: ClosedRange<Double>, elevation: ClosedRange<Double>)

    func point(u: Double, v: Double, w: Double) -> AVAudio3DPoint {
        precondition([u, v, w].allSatisfy { $0.isFinite && (0...1).contains($0) })
        func lerp(_ bounds: ClosedRange<Double>, _ t: Double) -> Double {
            precondition(bounds.lowerBound.isFinite && bounds.upperBound.isFinite)
            return bounds.lowerBound + (bounds.upperBound - bounds.lowerBound) * t
        }
        switch self {
        case let .rectilinear(x, y, z):
            return AVAudio3DPoint(x: Float(lerp(x, u)), y: Float(lerp(y, v)), z: Float(lerp(z, w)))
        case let .cylindrical(radius, azimuth, height):
            precondition(radius.lowerBound > 0)
            let r = sqrt(lerp(pow(radius.lowerBound, 2)...pow(radius.upperBound, 2), v))
            let a = lerp(azimuth, u) * .pi / 180
            return AVAudio3DPoint(x: Float(r * sin(a)), y: Float(lerp(height, w)), z: Float(-r * cos(a)))
        case let .spherical(radius, azimuth, elevation):
            precondition(radius.lowerBound > 0 && elevation.lowerBound >= -90 && elevation.upperBound <= 90)
            let r = pow(lerp(pow(radius.lowerBound, 3)...pow(radius.upperBound, 3), v), 1.0 / 3.0)
            let a = lerp(azimuth, u) * .pi / 180
            let sine = lerp(sin(elevation.lowerBound * .pi / 180)...sin(elevation.upperBound * .pi / 180), w)
            let horizontal = r * sqrt(max(0, 1 - sine * sine))
            return AVAudio3DPoint(x: Float(horizontal * sin(a)), y: Float(r * sine), z: Float(-horizontal * cos(a)))
        }
    }
}

// Per-layer spatial recipe retained for custom diagnostic/test emitter pools.
struct LayerRecipe {
    enum AzimuthPlacement {
        case centered(offset: Double = 0)
        case spanEndpoints
    }

    var generator: NoiseLayer
    var region: SourceRegion
    var emitterCount: Int = 4
    var level: Double
    var trimDB: Double = 0
    var placement: AzimuthPlacement = .centered()
    var stratificationShift: Int = 0
    var motion: (Int) -> EmitterMotion = { _ in .still }

    func compile() -> [SceneEmitter] {
        precondition(emitterCount > 0)
        let normalizationScale = generator.excitation == 2 ? Double(emitterCount) : sqrt(Double(emitterCount))
        let perEmitterLevel = max(1e-4, level / normalizationScale)
        let levelDB = 20 * log10(perEmitterLevel)

        return (0..<emitterCount).map { index in
            var layerGen = generator
            layerGen.presentationDB = min(24, max(-60, layerGen.presentationDB + trimDB + levelDB))
            layerGen.driverSeed = UInt64(2026 + index * 7919)

            let u: Double
            switch placement {
            case let .centered(offset):
                let shifted = (Double(index) + 0.5 + offset).truncatingRemainder(dividingBy: Double(emitterCount))
                u = (shifted < 0 ? shifted + Double(emitterCount) : shifted) / Double(emitterCount)
            case .spanEndpoints:
                u = emitterCount == 1 ? 0.5 : Double(index) / Double(emitterCount - 1)
            }

            let vOrder = [1, 3, 0, 2]
            let wOrder = [0, 2, 3, 1]
            let v: Double
            let w: Double
            if emitterCount == 4 && stratificationShift == 0 {
                v = Double(vOrder[index]) / 3.0
                w = Double(wOrder[index]) / 3.0
            } else {
                let shifted = index + stratificationShift
                v = (Double((shifted * 3 + 1) % max(1, emitterCount)) + 0.5) / Double(emitterCount)
                w = (Double((shifted * 5 + 2) % max(1, emitterCount)) + 0.5) / Double(emitterCount)
            }

            let pos = region.point(u: u, v: v, w: w)
            return SceneEmitter(generator: layerGen, position: pos, level: perEmitterLevel, motion: motion(index))
        }
    }
}
#endif
