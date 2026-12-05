import AVFoundation

// Audible lifecycle test. Historical file name keeps existing script callers working.
@main struct SpatialPlaybackTests {
    static func require(_ condition: Bool, _ message: String) throws {
        if !condition {
            throw NSError(domain: "Still.Lifecycle", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
        }
    }

    @MainActor static func main() async throws {
        let saved = UserDefaults.standard.data(forKey: ScenePreferences.key)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: ScenePreferences.key) }
            else { UserDefaults.standard.removeObject(forKey: ScenePreferences.key) }
        }
        let model = AudioModel()
        defer { model.pause(immediate: true) }
        model.preferences = ScenePreferences()
        for scene in SoundScene.allCases {
            model.preferences.scene = scene
            model.play()
            try await Task.sleep(nanoseconds: 150_000_000)
            try require(model.playing && model.error == nil, model.error ?? "Playback failed")
            try require(model.automaticRenderingConfigured && model.spatialRenderingActive,
                        "Live renderer lost its configuration")
            model.pause(immediate: true)
        }
        model.setTimer(15)
        model.preferences.activeControls = SceneControls(primary: 0.75, secondary: 0.25)
        model.play()
        let before = try JSONEncoder().encode(model.preferences)
        model.outputRouteChanged()
        try require(!model.playing && !model.spatialRenderingActive, "Route change must pause")
        model.play()
        try require(model.playing && model.automaticRenderingConfigured && model.error == nil,
                    "Explicit play after route pause failed")
        try require(
            try JSONSerialization.jsonObject(with: before) as! NSDictionary ==
                JSONSerialization.jsonObject(with: JSONEncoder().encode(model.preferences)) as! NSDictionary,
            "Restart changed product preferences"
        )
        let restored = AudioModel()
        try require(
            restored.preferences.scene == SoundScene.allCases.last! &&
                restored.preferences.timer == 15 &&
                abs(restored.preferences.activeControls.primary - 0.75) < 1e-9 &&
                !restored.playing,
            "Preferences must restore without autoplay"
        )
        print("PASS three product restarts, route pause/restart and saved choices")
    }
}
