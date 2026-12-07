import AVFoundation
import NoiseDSP

struct SceneControls: Codable, Equatable {
    var primary: Double = 0.5
    var secondary: Double = 0.5

    var clamped: SceneControls {
        SceneControls(
            primary: primary.isFinite ? min(1, max(0, primary)) : 0.5,
            secondary: secondary.isFinite ? min(1, max(0, secondary)) : 0.5
        )
    }
}

struct ControlDescriptor {
    let label: String
    let lowLabel: String
    let highLabel: String
    let accessibilityHint: String
}

enum SoundScene: String, Codable, CaseIterable, Identifiable {
    case veil, cabin, ember, canopy, undertow

    // Output limiter runs at neutral 0 dB pre-gain purely as peak protection.
    static let outputGainDB: Float = 0
    static let outputCeiling: Float = 0.85

    var id: Self { self }

    var name: String {
        switch self {
        case .veil: String(localized: "Veil")
        case .cabin: String(localized: "Cabin")
        case .ember: String(localized: "Ember")
        case .canopy: String(localized: "Canopy")
        case .undertow: String(localized: "Undertow")
        }
    }

    var detail: String {
        switch self {
        case .veil: String(localized: "Soft drifting noise")
        case .cabin: String(localized: "Rain on a quiet roof")
        case .ember: String(localized: "Warm hearth glow")
        case .canopy: String(localized: "Wind in the trees")
        case .undertow: String(localized: "Ocean swells & mist")
        }
    }

    var icon: String {
        switch self {
        case .veil: "aqi.medium"
        case .cabin: "house"
        case .ember: "flame"
        case .canopy: "wind"
        case .undertow: "water.waves"
        }
    }

    var primaryControl: ControlDescriptor {
        switch self {
        case .veil:
            ControlDescriptor(
                label: String(localized: "Shade"),
                lowLabel: String(localized: "Deep"),
                highLabel: String(localized: "Bright"),
                accessibilityHint: String(localized: "Shifts the 3D noise cloud between deep warmth and airy brightness.")
            )
        case .cabin:
            ControlDescriptor(
                label: String(localized: "Weather"),
                lowLabel: String(localized: "Calm"),
                highLabel: String(localized: "Rain"),
                accessibilityHint: String(localized: "Blends soft muffled rain on the roof overhead and distant weather outside.")
            )
        case .ember:
            ControlDescriptor(
                label: String(localized: "Flicker"),
                lowLabel: String(localized: "Steady"),
                highLabel: String(localized: "Lively"),
                accessibilityHint: String(localized: "Controls organic thermal convection and soft moving hearth drafts.")
            )
        case .canopy:
            ControlDescriptor(
                label: String(localized: "Breeze"),
                lowLabel: String(localized: "Calm"),
                highLabel: String(localized: "Gusty"),
                accessibilityHint: String(localized: "Scales wind gust swells and counter-rotating 3D drift speed.")
            )
        case .undertow:
            ControlDescriptor(
                label: String(localized: "Swell"),
                lowLabel: String(localized: "Calm"),
                highLabel: String(localized: "Rolling"),
                accessibilityHint: String(localized: "Blends from a deep calm ocean bed into slow rolling swells.")
            )
        }
    }

    var secondaryControl: ControlDescriptor {
        switch self {
        case .veil:
            ControlDescriptor(
                label: String(localized: "Drift"),
                lowLabel: String(localized: "Still"),
                highLabel: String(localized: "Swirl"),
                accessibilityHint: String(localized: "Controls how freely the frequency layers glide around and over you.")
            )
        case .cabin:
            ControlDescriptor(
                label: String(localized: "Room"),
                lowLabel: String(localized: "Open"),
                highLabel: String(localized: "Cozy"),
                accessibilityHint: String(localized: "Draws the virtual room closer and slightly warmer.")
            )
        case .ember:
            ControlDescriptor(
                label: String(localized: "Warmth"),
                lowLabel: String(localized: "Muffled"),
                highLabel: String(localized: "Warm"),
                accessibilityHint: String(localized: "Opens the moving hearth glow from muffled embers to rich warmth.")
            )
        case .canopy:
            ControlDescriptor(
                label: String(localized: "Leaves"),
                lowLabel: String(localized: "Hushed"),
                highLabel: String(localized: "Airy"),
                accessibilityHint: String(localized: "Blends in the overhead rustling leaf canopy.")
            )
        case .undertow:
            ControlDescriptor(
                label: String(localized: "Spray"),
                lowLabel: String(localized: "Deep"),
                highLabel: String(localized: "Mist"),
                accessibilityHint: String(localized: "Blends soft receding mist washing past behind each wave crest.")
            )
        }
    }

    // Continuous motion speed scale driven by the scene's controls (0 = frozen seamlessly in place).
    func motionSpeed(for controls: SceneControls) -> Double {
        let c = controls.clamped
        switch self {
        case .veil:
            return c.secondary * 1.4
        case .cabin:
            return 0.55 + 0.55 * c.primary
        case .ember:
            return 0.45 + 0.95 * c.primary
        case .canopy:
            return 0.35 + 1.15 * c.primary
        case .undertow:
            return 0.55 + 0.65 * c.primary
        }
    }
}

struct ScenePreferences: Codable, Equatable {
    static let key = "still.scenes.v2"
    static let legacySceneKey = "still.scenes.v1"
    static let timers = ProductPreferences.timers

    var scene: SoundScene = .veil
    var controlsByScene: [String: SceneControls] = [:]
    var timer = 0
    var headTracking = true

    init(scene: SoundScene = .veil, controls: [SoundScene: SceneControls] = [:], timer: Int = 0, headTracking: Bool = true) {
        self.scene = scene
        self.controlsByScene = Dictionary(uniqueKeysWithValues: controls.map { ($0.key.rawValue, $0.value.clamped) })
        self.timer = timer
        self.headTracking = headTracking
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let rawScene = try? container.decodeIfPresent(String.self, forKey: .scene),
           let decodedScene = SoundScene(rawValue: rawScene) {
            scene = decodedScene
        } else {
            scene = .veil
        }
        controlsByScene = (try? container.decodeIfPresent([String: SceneControls].self, forKey: .controlsByScene)) ?? [:]
        timer = (try? container.decodeIfPresent(Int.self, forKey: .timer)) ?? 0
        headTracking = (try? container.decodeIfPresent(Bool.self, forKey: .headTracking)) ?? true
    }

    var activeControls: SceneControls {
        get { controls(for: scene) }
        set { setControls(newValue, for: scene) }
    }

    func controls(for scene: SoundScene) -> SceneControls {
        (controlsByScene[scene.rawValue] ?? SceneControls()).clamped
    }

    mutating func setControls(_ value: SceneControls, for scene: SoundScene) {
        controlsByScene[scene.rawValue] = value.clamped
    }

    private struct LegacyScenePreferencesV1: Codable {
        var timer: Int = 0
    }

    static func load(from defaults: UserDefaults = .standard) -> Self {
        var result = Self()
        if let data = defaults.data(forKey: key) {
            result = (try? JSONDecoder().decode(Self.self, from: data)) ?? Self()
        } else if let v1Data = defaults.data(forKey: legacySceneKey),
                  let v1 = try? JSONDecoder().decode(LegacyScenePreferencesV1.self, from: v1Data) {
            result.timer = v1.timer
        } else {
            result.timer = ProductPreferences.load(from: defaults).timer
        }
        for s in SoundScene.allCases {
            if let saved = result.controlsByScene[s.rawValue] {
                result.controlsByScene[s.rawValue] = saved.clamped
            }
        }
        if !timers.contains(result.timer) { result.timer = 0 }
        return result
    }
}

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

// Continuous 3D motion descriptors for spatial emitters.
// Static emitters use .still (zero extra timer wakeups once positions converge).
enum EmitterMotion: Equatable {
    case still
    case orbit(periodSeconds: Double, phaseOffset: Double = 0)
    case overheadArc(periodSeconds: Double, phaseOffset: Double = 0)
    case wander(periodSeconds: Double, amplitude: Double, phaseOffset: Double = 0)
    case breathe(periodSeconds: Double, radiusDelta: Double, phaseOffset: Double = 0)

    func position(base: AVAudio3DPoint, time: Double) -> AVAudio3DPoint {
        switch self {
        case .still:
            return base
        case let .orbit(periodSeconds, phaseOffset):
            guard periodSeconds.isFinite, abs(periodSeconds) > 1e-6 else { return base }
            let angle = 2 * .pi * time / periodSeconds + phaseOffset
            let c = cos(angle), s = sin(angle)
            let x = Double(base.x), z = Double(base.z)
            return AVAudio3DPoint(
                x: Float(x * c - z * s),
                y: base.y,
                z: Float(x * s + z * c)
            )
        case let .overheadArc(periodSeconds, phaseOffset):
            guard periodSeconds.isFinite, abs(periodSeconds) > 1e-6 else { return base }
            let angle = 2 * .pi * time / periodSeconds + phaseOffset
            let c = cos(angle), s = sin(angle)
            let y = Double(base.y), z = Double(base.z)
            return AVAudio3DPoint(
                x: base.x,
                y: Float(y * c - z * s),
                z: Float(y * s + z * c)
            )
        case let .wander(periodSeconds, amplitude, phaseOffset):
            guard periodSeconds.isFinite, periodSeconds > 1e-6, amplitude.isFinite else { return base }
            let phase = 2 * .pi * time / periodSeconds + phaseOffset
            return AVAudio3DPoint(
                x: base.x + Float(amplitude * sin(phase)),
                y: base.y + Float(amplitude * 0.55 * sin(phase * 0.73 + 1.1)),
                z: base.z + Float(amplitude * cos(phase * 0.89))
            )
        case let .breathe(periodSeconds, radiusDelta, phaseOffset):
            guard periodSeconds.isFinite, periodSeconds > 1e-6, radiusDelta.isFinite else { return base }
            let x = Double(base.x), y = Double(base.y), z = Double(base.z)
            let r = sqrt(x * x + y * y + z * z)
            guard r > 1e-6 else { return base }
            let targetR = max(0.35, r + radiusDelta * sin(2 * .pi * time / periodSeconds + phaseOffset))
            let scale = Float(targetR / r)
            return AVAudio3DPoint(x: base.x * scale, y: base.y * scale, z: base.z * scale)
        }
    }
}

// Per-layer spatial recipe: each layer owns its own 3D region, emitter count,
// stratification offset, perceptual level, and motion so layers decouple cleanly in space.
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
        // Decorrelated noise sums in power (sqrt(N)); coherent tones sum in amplitude (N).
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

struct SceneEmitter {
    let generator: NoiseLayer
    let position: AVAudio3DPoint
    let level: Double
    let motion: EmitterMotion

    init(generator: NoiseLayer, position: AVAudio3DPoint, level: Double, motion: EmitterMotion = .still) {
        self.generator = generator
        self.position = position
        self.level = level
        self.motion = motion
    }
}

private func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
    a + (b - a) * t
}

extension SoundScene {
    // Structural generator fields stay constant as knobs move so live slider adjustments
    // smoothly morph `presentationDB`, 3D regions, and motion speed with zero silence dips.
    func layerRecipes(controls: SceneControls = SceneControls()) -> [LayerRecipe] {
        let c = controls.clamped

        switch self {
        case .veil:
            // Pure abstract 3D spectral-decoupled noise with independent Poisson spectral drift
            // across all 12 emitters so timbre continuously evolves without repeating.
            let shade = c.primary // 0 = Deep, 1 = Bright

            var deep = NoiseLayer()
            deep.excitation = 0; deep.exponent = 2.2; deep.lowHz = 32; deep.highHz = 460; deep.loudnessMode = 1
            deep.spectralDriftRate = 0.18; deep.spectralDriftOctaves = 0.65

            var horizon = NoiseLayer()
            horizon.excitation = 0; horizon.exponent = 1.05; horizon.lowHz = 180; horizon.highHz = 3400; horizon.loudnessMode = 1
            horizon.spectralDriftRate = 0.25; horizon.spectralDriftOctaves = 0.85

            var canopy = NoiseLayer()
            canopy.excitation = 0; canopy.exponent = 0.35; canopy.lowHz = 1200; canopy.highHz = 9500; canopy.loudnessMode = 1
            canopy.spectralDriftRate = 0.30; canopy.spectralDriftOctaves = 0.75

            let deepTrim = lerp(2.5, -11.0, shade)
            let horizonTrim = lerp(-2.5, -1.0, shade)
            let canopyTrim = lerp(-18.0, 0.5, shade)

            let deepRegion: SourceRegion = .spherical(radius: 1.35...1.35, azimuth: -180...180, elevation: -28 ... -6)
            let horizonRegion: SourceRegion = .cylindrical(radius: 1.25...1.25, azimuth: -180...180, height: -0.10...0.20)
            let canopyRegion: SourceRegion = .spherical(radius: 1.30...1.30, azimuth: -180...180, elevation: 25...72)

            return [
                LayerRecipe(
                    generator: deep,
                    region: deepRegion,
                    emitterCount: 4,
                    level: 0.72,
                    trimDB: deepTrim,
                    placement: .centered(offset: 0.0),
                    stratificationShift: 0,
                    motion: { i in .breathe(periodSeconds: 29, radiusDelta: 0.35, phaseOffset: Double(i) * .pi / 2) }
                ),
                LayerRecipe(
                    generator: horizon,
                    region: horizonRegion,
                    emitterCount: 4,
                    level: 0.72,
                    trimDB: horizonTrim,
                    placement: .centered(offset: 0.33),
                    stratificationShift: 1,
                    motion: { _ in .orbit(periodSeconds: 37) }
                ),
                LayerRecipe(
                    generator: canopy,
                    region: canopyRegion,
                    emitterCount: 4,
                    level: 0.62,
                    trimDB: canopyTrim,
                    placement: .centered(offset: 0.66),
                    stratificationShift: 2,
                    motion: { i in .overheadArc(periodSeconds: -23, phaseOffset: Double(i) * .pi / 4) }
                )
            ]

        case .cabin:
            // Sheltered wooden cabin interior surrounded by soft muffled rain on the roof overhead
            // and distant weather brushing past the outer walls (100% continuous, zero knocks).
            let weather = c.primary // 0 = Calm, 1 = Rain
            let room = c.secondary  // 0 = Open, 1 = Cozy

            var interiorAir = NoiseLayer()
            interiorAir.excitation = 0; interiorAir.exponent = 1.15; interiorAir.lowHz = 110; interiorAir.highHz = 2800; interiorAir.loudnessMode = 1
            interiorAir.spectralDriftRate = 0.18; interiorAir.spectralDriftOctaves = 0.40

            var woodWarmth = NoiseLayer()
            woodWarmth.excitation = 0; woodWarmth.exponent = 1.55; woodWarmth.lowHz = 90; woodWarmth.highHz = 1300; woodWarmth.loudnessMode = 0
            woodWarmth.spectralDriftRate = 0.15; woodWarmth.spectralDriftOctaves = 0.38

            // Soft muffled rain heard through a wooden roof overhead (rolled off gently above 4.2 kHz).
            var roofRain = NoiseLayer()
            roofRain.excitation = 0; roofRain.exponent = 0.55; roofRain.lowHz = 420; roofRain.highHz = 4200; roofRain.loudnessMode = 1
            roofRain.period = 13.5; roofRain.jitter = 0.35; roofRain.rise = 2.8; roofRain.fall = 5.4; roofRain.floor = 0.55
            roofRain.spectralDriftRate = 0.38; roofRain.spectralDriftOctaves = 0.60

            // Distant muffled wind & weather sweeping around the outside of the cabin.
            var outsideWeather = NoiseLayer()
            outsideWeather.excitation = 0; outsideWeather.exponent = 1.45; outsideWeather.lowHz = 85; outsideWeather.highHz = 1450; outsideWeather.loudnessMode = 1
            outsideWeather.period = 12.0; outsideWeather.jitter = 0.40; outsideWeather.rise = 2.6; outsideWeather.fall = 5.2; outsideWeather.floor = 0.18; outsideWeather.brightness = 0.08
            outsideWeather.spectralDriftRate = 0.25; outsideWeather.spectralDriftOctaves = 0.65

            // Room draws interior walls and roof closer while distant weather stays outside at 2.15 m.
            let extent = lerp(1.75, 0.85, room)
            let roomHeight = lerp(0.40, 0.18, room)
            let roofRadius = lerp(1.30, 1.02, room)

            let interiorTrim = lerp(7.5, 2.5, room) - 2.0 * weather
            let woodTrim = lerp(1.0, 9.5, room) - 1.0 * weather
            let rainTrim = weather < 0.02 ? -55.0 : lerp(-13.0, 5.5, weather) + lerp(0.5, -1.5, room)
            let outsideTrim = weather < 0.02 ? -55.0 : lerp(-10.0, 7.5, weather)

            let interiorRegion: SourceRegion = .rectilinear(x: -extent...extent, y: -roomHeight...roomHeight, z: -extent...extent)
            let woodRegion: SourceRegion = .cylindrical(radius: (extent * 0.80)...(extent * 0.80), azimuth: -180...180, height: -0.22...0.08)
            let roofRegion: SourceRegion = .spherical(radius: roofRadius...roofRadius, azimuth: -180...180, elevation: 32...75)
            let outsideRegion: SourceRegion = .cylindrical(radius: 2.15...2.15, azimuth: -180...180, height: -0.05...0.30)

            return [
                LayerRecipe(
                    generator: interiorAir,
                    region: interiorRegion,
                    emitterCount: 4,
                    level: 0.68,
                    trimDB: interiorTrim,
                    placement: .centered(offset: 0.0),
                    stratificationShift: 0,
                    motion: { i in .wander(periodSeconds: 31 + Double(i) * 4, amplitude: 0.14, phaseOffset: Double(i)) }
                ),
                LayerRecipe(
                    generator: woodWarmth,
                    region: woodRegion,
                    emitterCount: 2,
                    level: 0.72,
                    trimDB: woodTrim,
                    placement: .centered(offset: 0.25),
                    stratificationShift: 1,
                    motion: { i in .breathe(periodSeconds: 23, radiusDelta: 0.14, phaseOffset: Double(i) * .pi) }
                ),
                LayerRecipe(
                    generator: roofRain,
                    region: roofRegion,
                    emitterCount: 4,
                    level: 0.64,
                    trimDB: rainTrim,
                    placement: .centered(offset: 0.5),
                    stratificationShift: 2,
                    motion: { i in .wander(periodSeconds: 19 + Double(i) * 3, amplitude: 0.22, phaseOffset: Double(i) * 1.4) }
                ),
                LayerRecipe(
                    generator: outsideWeather,
                    region: outsideRegion,
                    emitterCount: 2,
                    level: 0.75,
                    trimDB: outsideTrim,
                    placement: .centered(offset: 0.35),
                    stratificationShift: 1,
                    motion: { _ in .orbit(periodSeconds: 39) }
                )
            ]

        case .ember:
            // Pure rich moving 3D hearth glow (zero crackles):
            // - Deep velvety hearth core breathing around the front arc
            // - Moving warm convection glow (capped golden warm, never bright)
            // - Organic thermal flicker surges driven by Flicker slider + Poisson spectral drift
            let flicker = c.primary // 0 = Steady, 1 = Lively
            let warmth = c.secondary // 0 = Muffled, 1 = Warm

            var hearthCore = NoiseLayer()
            hearthCore.excitation = 0; hearthCore.exponent = 2.10; hearthCore.lowHz = 35; hearthCore.highHz = 480; hearthCore.loudnessMode = 0
            hearthCore.spectralDriftRate = 0.40; hearthCore.spectralDriftOctaves = 0.50

            var convectionGlow = NoiseLayer()
            convectionGlow.excitation = 0; convectionGlow.exponent = 1.65; convectionGlow.lowHz = 95; convectionGlow.highHz = 1150; convectionGlow.loudnessMode = 1
            convectionGlow.spectralDriftRate = 0.55; convectionGlow.spectralDriftOctaves = 0.70

            // Soft irregular thermal draft tongues — living flame motion without discrete crackles.
            var thermalFlicker = NoiseLayer()
            thermalFlicker.excitation = 0; thermalFlicker.exponent = 1.85; thermalFlicker.lowHz = 55; thermalFlicker.highHz = 760; thermalFlicker.loudnessMode = 1
            thermalFlicker.period = 4.6; thermalFlicker.jitter = 0.45; thermalFlicker.rise = 0.55; thermalFlicker.fall = 1.75; thermalFlicker.floor = 0.12
            thermalFlicker.spectralDriftRate = 0.75; thermalFlicker.spectralDriftOctaves = 0.65

            let arcHalfAngle = lerp(70.0, 145.0, warmth)
            let coreTrim = lerp(11.5, 7.5, warmth) - 2.0 * flicker
            let convectionTrim = lerp(-8.5, 1.5, warmth)
            let flickerTrim = flicker < 0.02 ? -55.0 : lerp(-14.0, 2.5, flicker) + lerp(-2.0, 1.0, warmth)

            let coreRegion: SourceRegion = .cylindrical(radius: 1.05...1.05, azimuth: -arcHalfAngle...arcHalfAngle, height: -0.25...0.05)
            let convectionRegion: SourceRegion = .cylindrical(radius: 1.25...1.25, azimuth: -180...180, height: 0.05...0.45)
            let flickerRegion: SourceRegion = .cylindrical(radius: 1.12...1.12, azimuth: -arcHalfAngle...arcHalfAngle, height: -0.10...0.30)

            return [
                LayerRecipe(
                    generator: hearthCore,
                    region: coreRegion,
                    emitterCount: 4,
                    level: 0.85,
                    trimDB: coreTrim,
                    placement: .spanEndpoints,
                    stratificationShift: 0,
                    motion: { i in .breathe(periodSeconds: 17, radiusDelta: 0.25, phaseOffset: Double(i) * .pi / 2) }
                ),
                LayerRecipe(
                    generator: convectionGlow,
                    region: convectionRegion,
                    emitterCount: 4,
                    level: 0.72,
                    trimDB: convectionTrim,
                    placement: .centered(offset: 0.25),
                    stratificationShift: 1,
                    motion: { _ in .orbit(periodSeconds: 31) }
                ),
                LayerRecipe(
                    generator: thermalFlicker,
                    region: flickerRegion,
                    emitterCount: 4,
                    level: 0.78,
                    trimDB: flickerTrim,
                    placement: .centered(offset: 0.5),
                    stratificationShift: 2,
                    motion: { i in .wander(periodSeconds: 15, amplitude: 0.30, phaseOffset: Double(i) * 1.57) }
                )
            ]

        case .canopy:
            // Abstract 3D wind through trees:
            // - Warm ground breeze orbiting clockwise at horizon level (37 s)
            // - Irregular mid-band wind gusts wandering around you (9.5 s jittered swells)
            // - Overhead rustling leaf canopy gliding counter-clockwise above (+28..+72 deg, -29 s)
            let breeze = c.primary // 0 = Calm, 1 = Gusty
            let leaves = c.secondary // 0 = Hushed, 1 = Airy

            var groundWind = NoiseLayer()
            groundWind.excitation = 0; groundWind.exponent = 1.55; groundWind.lowHz = 65; groundWind.highHz = 1200; groundWind.loudnessMode = 1
            groundWind.spectralDriftRate = 0.22; groundWind.spectralDriftOctaves = 0.60

            var gusts = NoiseLayer()
            gusts.excitation = 0; gusts.exponent = 1.15; gusts.lowHz = 140; gusts.highHz = 2400; gusts.loudnessMode = 1
            gusts.period = 9.5; gusts.jitter = 0.38; gusts.rise = 2.0; gusts.fall = 4.2; gusts.floor = 0.12; gusts.brightness = 0.10
            gusts.spectralDriftRate = 0.30; gusts.spectralDriftOctaves = 0.70

            var leafCanopy = NoiseLayer()
            leafCanopy.excitation = 0; leafCanopy.exponent = 0.65; leafCanopy.lowHz = 850; leafCanopy.highHz = 6200; leafCanopy.loudnessMode = 1
            leafCanopy.period = 7.8; leafCanopy.jitter = 0.40; leafCanopy.rise = 1.3; leafCanopy.fall = 3.2; leafCanopy.floor = 0.28
            leafCanopy.spectralDriftRate = 0.42; leafCanopy.spectralDriftOctaves = 0.80

            let groundTrim = lerp(7.0, 3.0, breeze)
            let gustTrim = breeze < 0.02 ? -18.5 : lerp(-6.5, 8.0, breeze)
            let leafTrim = lerp(-12.5, 5.5, leaves)

            let groundRegion: SourceRegion = .cylindrical(radius: 1.45...1.45, azimuth: -180...180, height: -0.20...0.05)
            let gustRegion: SourceRegion = .cylindrical(radius: 1.30...1.30, azimuth: -180...180, height: -0.05...0.25)
            let leafRegion: SourceRegion = .spherical(radius: 1.30...1.30, azimuth: -180...180, elevation: 28...72)

            return [
                LayerRecipe(
                    generator: groundWind,
                    region: groundRegion,
                    emitterCount: 4,
                    level: 0.75,
                    trimDB: groundTrim,
                    placement: .centered(offset: 0.0),
                    stratificationShift: 0,
                    motion: { _ in .orbit(periodSeconds: 37) }
                ),
                LayerRecipe(
                    generator: gusts,
                    region: gustRegion,
                    emitterCount: 4,
                    level: 0.78,
                    trimDB: gustTrim,
                    placement: .centered(offset: 0.33),
                    stratificationShift: 1,
                    motion: { i in .wander(periodSeconds: 23, amplitude: 0.30, phaseOffset: Double(i) * 1.57) }
                ),
                LayerRecipe(
                    generator: leafCanopy,
                    region: leafRegion,
                    emitterCount: 4,
                    level: 0.64,
                    trimDB: leafTrim,
                    placement: .centered(offset: 0.66),
                    stratificationShift: 2,
                    motion: { _ in .orbit(periodSeconds: -29) }
                )
            ]

        case .undertow:
            // Abstract slow 3D ocean swells with time-delayed mist receding past your ears:
            // - Deep velvety ocean bed gently breathing around you
            // - Slow rolling swells (~10.5 s jittered arrivals) across front/side arc
            // - Delayed misty wake (same driverSeed, +1.8 s lag) positioned farther around/behind
            let swell = c.primary // 0 = Calm, 1 = Rolling
            let spray = c.secondary // 0 = Deep, 1 = Mist

            var seaBed = NoiseLayer()
            seaBed.excitation = 0; seaBed.exponent = 1.85; seaBed.lowHz = 42; seaBed.highHz = 650; seaBed.loudnessMode = 0
            seaBed.spectralDriftRate = 0.16; seaBed.spectralDriftOctaves = 0.45

            var rollingSwell = NoiseLayer()
            rollingSwell.excitation = 0; rollingSwell.exponent = 1.15; rollingSwell.lowHz = 70; rollingSwell.highHz = 2200; rollingSwell.loudnessMode = 1
            rollingSwell.period = 10.5; rollingSwell.jitter = 0.32; rollingSwell.rise = 2.3; rollingSwell.fall = 4.8; rollingSwell.floor = 0.05; rollingSwell.brightness = 0.12

            var recedingMist = NoiseLayer()
            recedingMist.excitation = 0; recedingMist.exponent = 0.55; recedingMist.lowHz = 550; recedingMist.highHz = 5600; recedingMist.loudnessMode = 1
            recedingMist.period = 10.5; recedingMist.jitter = 0.32; recedingMist.delay = 1.8; recedingMist.rise = 1.2; recedingMist.fall = 4.4; recedingMist.floor = 0.02

            let bedTrim = lerp(15.0, 10.0, swell)
            let swellTrim = swell < 0.02 ? -18.0 : lerp(-6.0, 7.5, swell)
            let mistTrim = lerp(-16.0, 4.5, spray)

            let bedRegion: SourceRegion = .cylindrical(radius: 1.50...1.50, azimuth: -180...180, height: -0.25...0.0)
            let swellRegion: SourceRegion = .cylindrical(radius: 1.35...1.35, azimuth: -120...120, height: -0.10...0.10)
            let mistRegion: SourceRegion = .cylindrical(radius: 1.25...1.25, azimuth: -175...175, height: 0.0...0.25)

            return [
                LayerRecipe(
                    generator: seaBed,
                    region: bedRegion,
                    emitterCount: 4,
                    level: 0.80,
                    trimDB: bedTrim,
                    placement: .centered(offset: 0.0),
                    stratificationShift: 0,
                    motion: { i in .breathe(periodSeconds: 27, radiusDelta: 0.28, phaseOffset: Double(i) * .pi / 2) }
                ),
                LayerRecipe(
                    generator: rollingSwell,
                    region: swellRegion,
                    emitterCount: 4,
                    level: 0.78,
                    trimDB: swellTrim,
                    placement: .spanEndpoints,
                    stratificationShift: 1,
                    motion: { i in .wander(periodSeconds: 31, amplitude: 0.22, phaseOffset: Double(i) * 1.4) }
                ),
                LayerRecipe(
                    generator: recedingMist,
                    region: mistRegion,
                    emitterCount: 4,
                    level: 0.65,
                    trimDB: mistTrim,
                    placement: .centered(offset: 0.5),
                    stratificationShift: 2,
                    motion: { i in .wander(periodSeconds: 31, amplitude: 0.22, phaseOffset: Double(i) * 1.4 + 0.6) }
                )
            ]
        }
    }

    func emitters(controls: SceneControls = SceneControls()) -> [SceneEmitter] {
        layerRecipes(controls: controls).flatMap { $0.compile() }
    }
}
