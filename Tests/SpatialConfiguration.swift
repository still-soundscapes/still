import AVFoundation
import NoiseDSP

@main struct SpatialConfiguration {
    static func require(_ condition: Bool, _ message: String) throws {
        if !condition {
            throw NSError(domain: "Still.Configuration", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
        }
    }

    static let directions: [(name: String, point: AVAudio3DPoint)] = [
        ("front_left",  .init(x: -0.5, y: 0, z: -0.8660254)),
        ("front_right", .init(x:  0.5, y: 0, z: -0.8660254)),
        ("front",       .init(x:  0,   y: 0, z: -1)),
        ("back",        .init(x:  0,   y: 0, z:  1)),
        ("up",          .init(x:  0,   y: 1, z:  0)),
        ("down",        .init(x:  0,   y: -1, z: 0)),
        ("rear_left",   .init(x: -0.5, y: 0, z:  0.8660254)),
        ("rear_right",  .init(x:  0.5, y: 0, z:  0.8660254))
    ]

    @MainActor static func impulse(position: AVAudio3DPoint, sampleRate: Double = 48000, framesTotal: Int? = nil) throws -> [[Float]] {
        let engine = AVAudioEngine()
        let stereo = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let mono = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        try engine.enableManualRenderingMode(.offline, format: stereo, maximumFrameCount: 1024)
        let environment = AVAudioEnvironmentNode()
        AudioModel.configureSpatialEnvironment(environment, offline: true)
        let trigger = Int(sampleRate / 2)
        let total = framesTotal ?? Int(sampleRate)
        var cursor = 0
        let emitter = AVAudioSourceNode(format: mono) { _, _, frames, buffers in
            let output = UnsafeMutableAudioBufferListPointer(buffers)[0].mData!.assumingMemoryBound(to: Float.self)
            for i in 0..<Int(frames) {
                output[i] = cursor == trigger ? 0.02 : 0
                cursor += 1
            }
            return noErr
        }
        engine.attach(environment)
        engine.attach(emitter)
        engine.connect(environment, to: engine.mainMixerNode, format: stereo)
        engine.connect(emitter, to: environment, format: mono)
        AudioModel.configureSpatialEmitter(emitter)
        emitter.position = position
        try require(emitter.pointSourceInHeadMode == .mono, "Preserve Apple's default in-head behavior")
        try engine.start()
        defer { engine.stop() }
        var output = [[Float](), [Float]()]
        while output[0].count < total {
            let chunk = min(1024, total - output[0].count)
            let buffer = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: AVAudioFrameCount(chunk))!
            try require(try engine.renderOffline(AVAudioFrameCount(chunk), to: buffer) == .success, "Offline impulse failed")
            for channel in 0..<2 {
                output[channel] += UnsafeBufferPointer(start: buffer.floatChannelData![channel], count: Int(buffer.frameLength))
            }
        }
        try require(output.flatMap { $0 }.allSatisfy { $0.isFinite && abs($0) < 0.5 }, "Invalid impulse signal")
        return output
    }

    static func energy(_ a: [Float]) -> Double { a.reduce(0.0) { $0 + Double($1) * Double($1) } }
    static func power(_ samples: [[Float]]) -> Double { energy(samples[0]) + energy(samples[1]) }

    // Reject simple scalar gain/pan differences by fitting an optimal gain factor.
    static func residual(_ a: [Float], _ b: [Float]) -> Double {
        let aa = energy(a)
        let bb = energy(b)
        let ab = zip(a, b).reduce(0.0) { $0 + Double($1.0) * Double($1.1) }
        guard aa > 0, bb > 0 else { return 0 }
        let gain = ab / aa
        let err = zip(a, b).reduce(0.0) { $0 + pow(Double($1.1) - gain * Double($1.0), 2) }
        return sqrt(err / bb)
    }

    @MainActor static func checkDistance() throws {
        func at(_ distance: Float) throws -> [[Float]] {
            try impulse(position: .init(x: -0.5 * distance, y: 0, z: -0.8660254 * distance))
        }
        let far = try at(1), farther = try at(2), near = try at(0.25), center = try at(0)
        let drop = 10 * log10(power(far) / power(farther))
        try require(abs(drop - 6.02) < 0.5, "Distance doubling must attenuate approximately 6 dB: \(drop)")
        let dot = zip(far.flatMap { $0 }, near.flatMap { $0 }).reduce(0.0) { $0 + Double($1.0) * Double($1.1) }
        let correlation = dot / sqrt(power(far) * power(near))
        try require(abs(correlation) < 0.999, "Near-field response must not be just a scalar gain")
        try require(power(center) > 0, "In-head source is silent")
        try require(zip(center[0], center[1]).allSatisfy { abs($0 - $1) < 0.000001 }, "Default in-head source must become mono")
        print("PASS shared Auto configuration: 1→2 m drop \(drop) dB; 0.25/1 m correlation \(correlation); in-head mono")
    }

    @MainActor static func checkEightDirectionHRTF() throws {
        for sr in [44100.0, 48000.0, 96000.0] {
            let start = Int(sr / 2)
            let end = start + Int(sr * 0.04)
            let maxLag = Int(sr * 0.001)
            var responses: [[[Float]]] = []
            for (idx, dir) in directions.enumerated() {
                let out = try impulse(position: dir.point, sampleRate: sr)
                let window = out.map { Array($0[(start - 64)..<end]) }
                try require(out.allSatisfy { energy(Array($0[end...])) < 1e-12 }, "\(dir.name) impulse exceeded window")
                let left = window[0], right = window[1]
                let ild = 10 * log10(energy(left) / max(energy(right), 1e-30))
                let denom = sqrt(energy(left) * energy(right))
                var bestLag = 0, bestCorr = -Double.infinity
                for lag in -maxLag...maxLag {
                    var sum = 0.0
                    for i in max(0, -lag)..<min(right.count, left.count - lag) {
                        sum += Double(left[i + lag]) * Double(right[i])
                    }
                    let corr = sum / max(denom, 1e-30)
                    if corr > bestCorr { bestCorr = corr; bestLag = lag }
                }
                if [0, 6].contains(idx) {
                    try require(ild > 1.0 && bestLag < 0, "\(Int(sr)) Hz \(dir.name) left ILD/ITD reversed (ild=\(ild), lag=\(bestLag))")
                }
                if [1, 7].contains(idx) {
                    try require(ild < -1.0 && bestLag > 0, "\(Int(sr)) Hz \(dir.name) right ILD/ITD reversed (ild=\(ild), lag=\(bestLag))")
                }
                responses.append(window)
            }
            for (a, b, label) in [(2, 3, "front/back"), (4, 5, "up/down"), (0, 6, "left front/rear"), (1, 7, "right front/rear")] {
                for ear in 0..<2 {
                    let diff = residual(responses[a][ear], responses[b][ear])
                    try require(diff > 0.05, "\(Int(sr)) Hz \(label) ear \(ear) collapsed to gain change: \(diff)")
                }
            }
            print("PASS \(Int(sr)) Hz 8-direction HRTF ILD/ITD and front/back, up/down, front/rear residuals")
        }
    }

    @MainActor static func checkSceneReverb() throws {
        func renderScene(dry: Bool) throws -> [[Float]] {
            let model = AudioModel()
            model.preferences = ScenePreferences(scene: .cabin, controls: [.cabin: SceneControls(primary: 0.7, secondary: 0.5, tertiary: 0.6)])
            try model.startOffline(sampleRate: 48000)
            defer { model.finishOffline() }
            if dry {
                var dryLayout = model.preferences.scene.sceneLayout(controls: model.preferences.activeControls)
                dryLayout.reverbEnable = 0
                model.audioEngine.applySceneReverb(layout: dryLayout, emitterBlends: Array(repeating: 0, count: Int(STILL_SCENE_EMITTERS)))
            }
            var out = [[Float](), [Float]()]
            for block in 0..<120 {
                let buf = try model.renderOffline()
                if block < 40 { continue }
                for ch in 0..<2 {
                    out[ch] += UnsafeBufferPointer(start: buf.floatChannelData![ch], count: Int(buf.frameLength))
                }
            }
            try require(out.flatMap { $0 }.allSatisfy { $0.isFinite && abs($0) < 0.9 }, "Reverb test output invalid or clipped")
            return out
        }
        let dry = try renderScene(dry: true)
        let wet = try renderScene(dry: false)
        let diff = max(residual(dry[0], wet[0]), residual(dry[1], wet[1]))
        try require(diff > 0.001, "Scene reverb must add more than a gain change (residual=\(diff))")
        print("PASS v3 scene reverb acoustics: dry vs wet residual \(diff), finite and bounded")
    }

    @MainActor static func checkRoutePause() throws {
        let model = AudioModel()
        model.preferences = ScenePreferences(timer: 1)
        try model.startOffline(sampleRate: 48000)
        for _ in 0..<2672 { _ = try model.renderOffline() } // About 57 seconds of a 60-second timer.
        let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(model.preferences)) as! NSDictionary
        model.outputRouteChanged()
        try require(!model.playing && !model.spatialRenderingActive, "Route change must not resume on another output")
        try require(saved == JSONSerialization.jsonObject(with: JSONEncoder().encode(model.preferences)) as! NSDictionary,
                    "Route change must preserve saved preferences")
        // Explicit restart, still offline: the remaining timer must not restart at 60 seconds.
        try model.startOffline(sampleRate: 44100)
        defer { model.finishOffline() }
        for _ in 0..<216 { _ = try model.renderOffline() }
        let end = try model.renderOffline()
        for channel in 0..<2 {
            for frame in 0..<Int(end.frameLength) {
                try require(end.floatChannelData![channel][frame] == 0, "Route rebuild restarted the sleep timer")
            }
        }
        model.outputRouteChanged()
        try require(!model.playing, "Repeated route notifications must stay paused")
        print("PASS route pause, preferences preservation, 48→44.1 kHz rebuild and remaining timer")
    }

    @MainActor static func main() throws {
        let saved = UserDefaults.standard.data(forKey: ScenePreferences.key)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: ScenePreferences.key) }
            else { UserDefaults.standard.removeObject(forKey: ScenePreferences.key) }
        }
        let liveEnvironment = AVAudioEnvironmentNode()
        AudioModel.configureSpatialEnvironment(liveEnvironment)
        try require(liveEnvironment.outputType == .auto, "Live output must follow the route")
        let model = AudioModel()
        model.preferences = ScenePreferences()
        try model.startOffline(sampleRate: 48000)
        defer { model.finishOffline() }
        try require(model.headphoneRenderingConfigured, "Offline playback must explicitly identify intended headphones")
        try require(model.spatialOutputGain == 0.5 && model.hasOutputLimiter && model.hasNoOutputEQ,
                    "Production output must retain 0.5 headroom, PeakLimiter, and no output EQ")
        try require(model.audioEngine.spatialNodes.count == Int(STILL_SCENE_EMITTERS),
                    "Production graph must attach exactly 12 emitters")
        try require(model.automaticRenderingConfigured, "Entire graph must use Auto point sources")
        let offlineEnvironment = AVAudioEnvironmentNode()
        AudioModel.configureSpatialEnvironment(offlineEnvironment, offline: true)
        if #available(macOS 15.0, *) {
            try require(!offlineEnvironment.isListenerHeadTrackingEnabled, "Offline tests must never request tracking")
            try require(liveEnvironment.isListenerHeadTrackingEnabled == AudioModel.headTrackingRequested,
                        "Live tracking request must follow build authorization")
        }
        try checkDistance()
        try checkEightDirectionHRTF()
        try checkSceneReverb()
        try checkRoutePause()
        print("PASS live Auto output, production 12-emitter v3 graph, 8-direction HRTF, and reverb acoustics")
    }
}
