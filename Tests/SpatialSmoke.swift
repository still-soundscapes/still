import AVFoundation

// Audible live smoke test; select the intended output and lower device volume first.
@main struct SpatialSmoke {
    static func require(_ condition: Bool, _ message: String) throws {
        if !condition {
            throw NSError(domain: "Still.Live", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
        }
    }

    @MainActor static func main() throws {
        let saved = UserDefaults.standard.data(forKey: ScenePreferences.key)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: ScenePreferences.key) }
            else { UserDefaults.standard.removeObject(forKey: ScenePreferences.key) }
        }
        let environment = AVAudioEnvironmentNode()
        AudioModel.configureSpatialEnvironment(environment)
        if #available(macOS 15.0, *) {
            try require(environment.isListenerHeadTrackingEnabled == AudioModel.headTrackingRequested,
                        "Tracking request must follow authorization")
        }
        let model = AudioModel()
        defer { model.pause(immediate: true) }
        model.preferences = ScenePreferences()
        try require(!model.playing && !model.spatialRenderingActive, "Never autoplay")
        model.play()
        try require(model.playing && model.error == nil, model.error ?? "Playback failed")
        for scene in SoundScene.allCases {
            model.preferences.scene = scene
            for controls in [SceneControls(primary: 0, secondary: 0), SceneControls(primary: 1, secondary: 1)] {
                model.preferences.activeControls = controls
                try require(model.automaticRenderingConfigured && model.spatialRenderingActive,
                            "Product controls must retain automatic spatial rendering")
                try require(
                    model.audioEngine.spatialNodes.count == 12 &&
                        AudioModel.defaultVolume == 0.7 &&
                        model.spatialOutputGain == 0.5 &&
                        model.hasOutputLimiter &&
                        model.hasNoOutputEQ,
                    "Product controls changed source count/gain or limiter"
                )
            }
        }
        try require(model.outputChannelCount > 0, "No negotiated output")
        print("Active output: \(model.outputDeviceName); \(model.outputFormatDescription)")
        model.pause(immediate: true)
        try require(!model.playing && !model.spatialRenderingActive, "Pause failed")
        print("PASS live v3 scenes, controls, automatic output and pause")
    }
}
