import AVFoundation
import NoiseDSP

@main struct ProductBaseline {
    static func require(_ condition: Bool, _ message: String) throws {
        if !condition {
            throw NSError(domain: "Still.Product", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
        }
    }

    static func distance(_ a: AVAudio3DPoint, _ b: AVAudio3DPoint) -> Double {
        sqrt(pow(Double(a.x - b.x), 2) + pow(Double(a.y - b.y), 2) + pow(Double(a.z - b.z), 2))
    }

    static func checkGeometry() throws {
        let box = SourceRegion.rectilinear(x: -2...2, y: 1...3, z: -4 ... -2)
        let point = box.point(u: 0.25, v: 0.5, w: 0.75)
        try require(point.x == -1 && point.y == 2 && point.z == -2.5, "Rectilinear coordinates")

        let cylinder = SourceRegion.cylindrical(radius: 1...3, azimuth: 0...360, height: -1...1)
        let radial = cylinder.point(u: 0.25, v: 0.5, w: 0.5)
        try require(abs(Double(radial.x) - sqrt(5)) < 1e-6 && abs(radial.z) < 1e-6 && radial.y == 0,
                    "Cylinder annulus must be uniform in area, +X right")

        let sphere = SourceRegion.spherical(radius: 1...3, azimuth: -180...180, elevation: -90...90)
        let pole = sphere.point(u: 0.5, v: 0.5, w: 1)
        try require(abs(Double(pole.y) - pow(14, 1.0 / 3.0)) < 1e-6 && abs(pole.z) < 1e-6, "Sphere volume and pole")

        let front = sphere.point(u: 0.5, v: 0, w: 0.5)
        try require(abs(front.x) < 1e-6 && abs(front.y) < 1e-6 && abs(front.z + 1) < 1e-6, "Apple -Z forward")
        try require(distance(sphere.point(u: 0, v: 0, w: 0.5), sphere.point(u: 1, v: 0, w: 0.5)) < 1e-6, "Azimuth seam")

        // Verify overheadArc passes smoothly through front -> overhead -> back.
        let arcBase = AVAudio3DPoint(x: 0, y: 0, z: -1)
        let arcQuarter = EmitterMotion.overheadArc(periodSeconds: 4).position(base: arcBase, time: 1)
        try require(abs(arcQuarter.y - 1) < 1e-5 && abs(arcQuarter.z) < 1e-5, "Overhead arc must lift to +Y zenith")

        try require(SoundScene.outputGainDB == 0, "Output peak limiter must stay at neutral 0 dB pre-gain")

        for scene in SoundScene.allCases {
            for controls in [SceneControls(primary: 0, secondary: 0, tertiary: 0),
                             SceneControls(primary: 0.5, secondary: 0.5, tertiary: 0.5),
                             SceneControls(primary: 1, secondary: 1, tertiary: 1)] {
                let emitters = scene.emitters(controls: controls)
                try require(emitters.count == 12, "\(scene.name) must compile 12 bounded emitters")
                try require(emitters.allSatisfy {
                    $0.level > 0 && $0.position.x.isFinite && $0.position.y.isFinite && $0.position.z.isFinite &&
                    $0.generator.presentationDB >= -60 && $0.generator.presentationDB <= 24
                }, "Valid emitter configuration for \(scene.name)")
                try require(emitters.allSatisfy { $0.generator.excitation <= 2 },
                            "\(scene.name) must stay 100% procedural")
            }
        }

        // Veil must decouple spectral layers across distinct elevations (low bed < 0, airy canopy > 0).
        let veil = SoundScene.veil.emitters()
        try require(veil[0].position.y < 0 && veil[8].position.y > 0.3,
                    "Veil must separate low bed and overhead canopy in elevation")

        // Cabin Shelter knob draws interior walls (0..3) closer while exterior rain (4..7) stays outside and roof drops (8..11) sit overhead.
        let cabinOpen = SoundScene.cabin.emitters(controls: SceneControls(primary: 0.5, secondary: 0, tertiary: 0.5))
        let cabinCozy = SoundScene.cabin.emitters(controls: SceneControls(primary: 0.5, secondary: 1, tertiary: 0.5))
        let origin = AVAudio3DPoint(x: 0, y: 0, z: 0)
        let avgRadius: ([SceneEmitter]) -> Double = { list in
            list.reduce(0.0) { $0 + distance($1.position, origin) } / Double(list.count)
        }
        try require(avgRadius(Array(cabinCozy.prefix(4))) < avgRadius(Array(cabinOpen.prefix(4))) * 0.70,
                    "Cabin Shelter knob must draw interior enclosure closer")
        try require(cabinCozy[8].position.y > 0.45 && distance(cabinCozy[4].position, origin) > 2.0,
                    "Cabin must keep roof rain overhead and distant weather outside the walls")

        print("PASS geometry, overheadArc, procedural recipes, Veil elevation decoupling and Cabin enclosure")
    }

    @MainActor static func checkLiveKnobMorphingAndMotion() throws {
        // Dragging either knob must never dip to silence (only presentationDB / geometry / motion speed change).
        for scene in SoundScene.allCases {
            let model = AudioModel()
            model.preferences = ScenePreferences(scene: scene)
            try model.startOffline(sampleRate: 48000, product: true)
            for _ in 0..<24 { _ = try model.renderOffline() } // settle startup ramp

            let beforePos = model.spatialDisplay.positions
            model.preferences.activeControls = SceneControls(primary: 0.9, secondary: 0.85, tertiary: 0.8)
            // Verify smooth repositioning (no instantaneous jump on knob change).
            try require(zip(beforePos, model.spatialDisplay.positions).allSatisfy { distance($0, $1) < 1e-6 },
                        "Knob adjustment must ease positions smoothly")

            // Render 0.4 s across the live morph: every 21 ms block must stay audible (no 240 ms dip-to-zero).
            for _ in 0..<20 {
                let buffer = try model.renderOffline()
                var energy = 0.0
                for ch in 0..<2 {
                    for f in 0..<Int(buffer.frameLength) {
                        let v = Double(buffer.floatChannelData![ch][f])
                        try require(v.isFinite && abs(v) < 0.9, "Knob morph output invalid or clipped")
                        energy += v * v
                    }
                }
                let rms = sqrt(energy / Double(2 * buffer.frameLength))
                try require(rms > 0.001, "\(scene.name) knob morph dipped to silence (rms=\(rms))")
            }
            model.finishOffline()
        }

        // Veil Drift = 0 (Still) must freeze motion; Drift = 1 (Swirl) must move emitters continuously.
        let model = AudioModel()
        model.preferences = ScenePreferences(
            scene: .veil,
            controls: [.veil: SceneControls(primary: 0.5, secondary: 0.0)]
        )
        try model.startOffline(sampleRate: 48000, product: true)
        let stillStart = model.spatialDisplay.positions
        for _ in 0..<48 { _ = try model.renderOffline() }
        let stillEnd = model.spatialDisplay.positions
        try require(zip(stillStart, stillEnd).allSatisfy { distance($0, $1) < 1e-5 },
                    "Veil Drift=0 must keep emitters still")

        model.preferences.activeControls.secondary = 1.0
        for _ in 0..<64 { _ = try model.renderOffline() }
        let swirlEnd = model.spatialDisplay.positions
        let maxMove = zip(stillEnd, swirlEnd).map { distance($0, $1) }.max() ?? 0
        try require(maxMove > 0.08, "Veil Drift=1 must move emitters continuously (moved \(maxMove))")
        model.finishOffline()

        // Verify Cabin's Weather slider measurably adds overhead rain/weather presence.
        func cabinWeatherPower(weather: Double) throws -> Double {
            let m = AudioModel()
            m.preferences = ScenePreferences(scene: .cabin, controls: [.cabin: SceneControls(primary: weather, secondary: 0.5)])
            try m.startOffline(sampleRate: 48000, product: true)
            defer { m.finishOffline() }
            var total = 0.0, high = 0.0, prev = 0.0
            for block in 0..<120 {
                let buf = try m.renderOffline()
                if block < 24 { continue }
                for f in 0..<Int(buf.frameLength) {
                    let s = 0.5 * (Double(buf.floatChannelData![0][f]) + Double(buf.floatChannelData![1][f]))
                    let diff = s - prev
                    prev = s
                    total += s * s
                    high += diff * diff
                }
            }
            return 10 * log10(high / max(total, 1e-20))
        }
        let calmTilt = try cabinWeatherPower(weather: 0.0)
        let rainTilt = try cabinWeatherPower(weather: 1.0)
        try require(rainTilt > calmTilt + 1.5,
                    "Cabin Weather=1 must add measurable overhead rain sheen over Calm (calm=\(calmTilt) dB, rain=\(rainTilt) dB)")
        print("PASS click-free live knob morphing, Veil Still↔Swirl, and Cabin Weather sheen (\(calmTilt) → \(rainTilt) dB)")
    }

    @MainActor static func checkVariableEmitters() throws {
        var low = NoiseLayer(); low.exponent = 2.0; low.lowHz = 30; low.highHz = 400; low.loudnessMode = 1
        var high = NoiseLayer(); high.exponent = 0.0; high.lowHz = 800; high.highHz = 12000; high.loudnessMode = 1
        let fiveEmitters = LayerRecipe(
            generator: low,
            region: .cylindrical(radius: 1.2...1.2, azimuth: -180...180, height: -0.4 ... -0.2),
            emitterCount: 2,
            level: 0.5,
            motion: { idx in .orbit(periodSeconds: 20, phaseOffset: Double(idx) * .pi) }
        ).compile() + LayerRecipe(
            generator: high,
            region: .spherical(radius: 1.5...1.5, azimuth: -180...180, elevation: 25...60),
            emitterCount: 3,
            level: 0.4,
            stratificationShift: 1,
            motion: { idx in .wander(periodSeconds: 14, amplitude: 0.15, phaseOffset: Double(idx)) }
        ).compile()

        let model = AudioModel()
        try model.startOffline(sampleRate: 48000, product: true)
        model.applyCustomEmitters(fiveEmitters)
        try require(model.spatialDisplay.positions.count == 5, "Active positions track active emitter count")
        var power = 0.0
        for _ in 0..<48 {
            let buffer = try model.renderOffline()
            for ch in 0..<2 {
                for f in 0..<Int(buffer.frameLength) {
                    let v = buffer.floatChannelData![ch][f]
                    try require(v.isFinite && abs(v) < 0.9, "Variable-emitter output finite and bounded")
                    power += Double(v) * Double(v)
                }
            }
        }
        try require(power > 0.0001, "Reduced emitter scene must remain audible")
        model.finishOffline()
        print("PASS variable emitter pool (12→5) without graph crash")
    }

    @MainActor static func checkAudio() throws {
        var peak: Float = 0
        let started = ProcessInfo.processInfo.systemUptime
        for rate in [44100.0, 48000, 96000] {
            let model = AudioModel()
            model.preferences = ScenePreferences()
            try model.startOffline(sampleRate: rate, product: true)
            try require(model.automaticRenderingConfigured, "Retain Apple Auto point renderer")
            try require(model.spatialOutputGain == 0.5 && model.productBoostDB == nil,
                        "Retain environment attenuation and neutral output limiter")
            for scene in SoundScene.allCases {
                for controls in [SceneControls(primary: 0, secondary: 0, tertiary: 0),
                                 SceneControls(primary: 0.5, secondary: 0.5, tertiary: 0.5),
                                 SceneControls(primary: 1, secondary: 1, tertiary: 1)] {
                    let before = model.spatialDisplay.positions
                    model.preferences.scene = scene
                    model.preferences.activeControls = controls
                    try require(model.playing, "Selection must preserve playback intent")
                    try require(zip(before, model.spatialDisplay.positions).allSatisfy { distance($0, $1) < 1e-6 },
                                "No instantaneous teleport on scene switch")
                    var power = 0.0
                    var prior = model.spatialDisplay.positions
                    for _ in 0..<Int(rate * 4 / 1024) {
                        let buffer = try model.renderOffline()
                        for (a, b) in zip(prior, model.spatialDisplay.positions) {
                            // At 44.1 kHz (dt=23.2 ms, tau=0.35 s), a 3.32 m chord steps ~0.213 m smoothly.
                            try require(distance(a, b) < 0.25, "Bounded smooth repositioning")
                        }
                        prior = model.spatialDisplay.positions
                        for channel in 0..<2 {
                            for frame in 0..<Int(buffer.frameLength) {
                                let value = buffer.floatChannelData![channel][frame]
                                try require(value.isFinite && abs(value) < 0.9, "Finite final output with headroom")
                                peak = max(peak, abs(value))
                                power += Double(value) * Double(value)
                            }
                        }
                    }
                    try require(power > 0.0001, "\(scene.name) must be audible in offline mix")
                }
            }
            model.pause()
            for _ in 0..<Int(rate * 4 / 1024) { _ = try model.renderOffline() }
            let silence = try model.renderOffline()
            for channel in 0..<2 {
                for frame in 0..<Int(silence.frameLength) {
                    try require(abs(silence.floatChannelData![channel][frame]) < 1e-6, "Pause fades to silence")
                }
            }
            model.finishOffline()
        }
        print("PASS all 8 v3 scenes across all 3-slider extremes and pause at 44.1/48/96 kHz; peak \(peak), wall \(ProcessInfo.processInfo.systemUptime - started)s")
    }

    @MainActor static func checkTimer() throws {
        let model = AudioModel()
        model.preferences = ScenePreferences(timer: 1)
        try model.startOffline(sampleRate: 48000, product: true)
        for _ in 0..<2672 { _ = try model.renderOffline() }
        model.preferences.scene = .cabin
        model.preferences.activeControls = SceneControls(primary: 0.8, secondary: 0.9)
        model.outputRouteChanged()
        try require(!model.playing, "Route change must pause")
        try model.startOffline(sampleRate: 44100, product: true)
        for _ in 0..<216 { _ = try model.renderOffline() }
        let end = try model.renderOffline()
        for channel in 0..<2 {
            for frame in 0..<Int(end.frameLength) {
                try require(end.floatChannelData![channel][frame] == 0,
                            "Scene, knob and route changes must not reset timer")
            }
        }
        model.finishOffline()
        print("PASS timer preserved across scene, knob, route and sample-rate changes")
    }

    @MainActor static func checkPendingTimer() throws {
        let model = AudioModel()
        model.preferences = ScenePreferences(timer: 15)
        try model.startOffline(sampleRate: 48000, product: true)
        for _ in 0..<100 { _ = try model.renderOffline() }
        model.pause(immediate: true)
        model.setTimer(30)
        model.preferences.scene = .rain
        model.outputRouteChanged()
        try model.startOffline(sampleRate: 44100, product: true)
        _ = try model.renderOffline()
        model.outputRouteChanged()
        try model.startOffline(sampleRate: 48000, product: true)
        var energy = 0.0
        for block in 0..<Int(905 * 48000 / 1024) {
            let buffer = try model.renderOffline()
            if block > Int(901 * 48000 / 1024) {
                for frame in 0..<Int(buffer.frameLength) {
                    let value = buffer.floatChannelData![0][frame]
                    energy += Double(value) * Double(value)
                }
            }
        }
        try require(energy > 0.01, "Route rebuild must not replace pending 30-minute selection with old countdown")
        model.finishOffline()
        print("PASS paused timer selection survives route and repeated sample-rate rebuilds")
    }

    @MainActor static func main() { exit(run()) }

    @MainActor static func run() -> Int32 {
        let defaults = UserDefaults.standard
        let keys = ["still.settings", "still.product.v1", ScenePreferences.legacySceneKey, ScenePreferences.key]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }
        do {
            for key in keys { defaults.removeObject(forKey: key) }
            var legacy = ListeningSettings(); legacy.volume = 0; legacy.color = 2; legacy.timer = 30
            let original = try JSONEncoder().encode(legacy)
            let product = try JSONEncoder().encode(ProductPreferences(preset: .brown, movement: .swirl, warmth: 6, timer: 15))
            let v1 = Data("{\"scene\":\"beach\",\"immersive\":true,\"timer\":60}".utf8)
            defaults.set(original, forKey: "still.settings")
            defaults.set(product, forKey: "still.product.v1")
            defaults.set(v1, forKey: ScenePreferences.legacySceneKey)

            let model = AudioModel()
            try require(!model.playing && model.preferences.scene == .veil, "Veil paused fresh-install default")
            try require(model.preferences.timer == 60 && model.settings.volume == 0.7,
                        "Copy only supported timer from v1 without copying legacy gain/EQ")

            // Per-scene 3-slider memory stays independent across switches.
            model.preferences.activeControls = SceneControls(primary: 0.2, secondary: 0.8, tertiary: 0.35)
            model.preferences.scene = .cabin
            model.preferences.activeControls = SceneControls(primary: 0.9, secondary: 0.3, tertiary: 0.75)
            model.preferences.scene = .veil
            try require(abs(model.preferences.activeControls.primary - 0.2) < 1e-9 &&
                        abs(model.preferences.activeControls.secondary - 0.8) < 1e-9 &&
                        abs(model.preferences.activeControls.tertiary - 0.35) < 1e-9,
                        "Per-scene 3-slider memory must stay independent")

            model.preferences.scene = .rain
            model.setTimer(30)
            let restored = AudioModel()
            try require(restored.preferences.scene == .rain && restored.preferences.timer == 30 && !restored.playing,
                        "Restore scene and timer without autoplay")
            try require(abs(restored.preferences.controls(for: .cabin).primary - 0.9) < 1e-9 &&
                        abs(restored.preferences.controls(for: .cabin).tertiary - 0.75) < 1e-9,
                        "Restore per-scene 3-slider values")

            defaults.set(Data("{\"scene\":\"unknown\",\"timer\":7}".utf8), forKey: ScenePreferences.key)
            try require(ScenePreferences.load().scene == .veil && ScenePreferences.load().timer == 0,
                        "Invalid scene data falls back safely")

            // Verify legacy 2-slider JSON (without `tertiary`) & removed scene `"ember"` upgrade gracefully!
            defaults.set(
                Data("{\"scene\":\"ember\",\"timer\":60,\"headTracking\":false,\"controlsByScene\":{\"cabin\":{\"primary\":0.75,\"secondary\":0.25}}}".utf8),
                forKey: ScenePreferences.key
            )
            let lenient = ScenePreferences.load()
            try require(lenient.scene == .veil && lenient.timer == 60 && lenient.headTracking == false &&
                        abs(lenient.controls(for: .cabin).primary - 0.75) < 1e-9 &&
                        abs(lenient.controls(for: .cabin).tertiary - 0.5) < 1e-9,
                        "Legacy 2-slider JSON and removed scenes must fall back leniently without resetting timer, head tracking, or controls")

            try checkGeometry()
            try checkLiveKnobMorphingAndMotion()
            try checkVariableEmitters()
            try checkAudio()
            try checkTimer()
            try checkPendingTimer()

            try require(defaults.data(forKey: "still.settings") == original &&
                        defaults.data(forKey: "still.product.v1") == product &&
                        defaults.data(forKey: ScenePreferences.legacySceneKey) == v1,
                        "All scene interactions must preserve legacy UserDefaults bytes")
            print("PASS preference migration, per-scene knob persistence, legacy byte preservation and no autoplay")
            return 0
        } catch {
            fputs("Product test failed: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }
}
