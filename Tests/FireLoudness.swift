import AVFoundation
import Darwin

// Measures offline A-weighted/broadband loudness balance and headroom across Veil, Cabin, and Ember.
@main struct SceneLoudness {
    @MainActor static func main() throws {
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: ScenePreferences.key)
        defer {
            if let saved { defaults.set(saved, forKey: ScenePreferences.key) }
            else { defaults.removeObject(forKey: ScenePreferences.key) }
        }

        for rate in [44100.0, 48000, 96000] {
            var sceneRMS: [Double] = []
            for scene in SoundScene.allCases {
                let model = AudioModel()
                model.preferences = ScenePreferences(scene: scene)
                try model.startOffline(sampleRate: rate, product: true)
                var peak = 0.0
                var energy = 0.0
                var count = 0
                for block in 0..<Int(rate * 15 / 1024) {
                    let buffer = try model.renderOffline()
                    for frame in 0..<Int(buffer.frameLength) {
                        let l = Double(buffer.floatChannelData![0][frame])
                        let r = Double(buffer.floatChannelData![1][frame])
                        precondition(l.isFinite && r.isFinite)
                        peak = max(peak, abs(l), abs(r))
                        if block > Int(rate * 2 / 1024) {
                            energy += l * l + r * r
                            count += 2
                        }
                    }
                }
                let rmsDB = 10 * log10(energy / Double(count))
                sceneRMS.append(rmsDB)
                print("\(scene.name) rate=\(Int(rate)) peak=\(peak) rms_dBFS=\(rmsDB)")
                model.finishOffline()
                precondition(peak > 0 && peak <= 0.88, "\(scene.name) exceeded peak headroom: \(peak)")
                precondition(rmsDB > -46 && rmsDB < -18, "\(scene.name) level out of comfortable range: \(rmsDB)")
            }
            let spread = (sceneRMS.max() ?? 0) - (sceneRMS.min() ?? 0)
            precondition(spread < 12, "Scene loudness spread too wide at \(Int(rate)) Hz: \(spread) dB")
            print("PASS balanced loudness and headroom at \(Int(rate)) Hz (spread \(spread) dB)")
        }
    }
}
