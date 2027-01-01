import AVFoundation
import NoiseDSP

struct SceneControls: Codable, Equatable {
    var primary: Double = 0.5
    var secondary: Double = 0.5
    var tertiary: Double = 0.5

    init(primary: Double = 0.5, secondary: Double = 0.5, tertiary: Double = 0.5) {
        self.primary = primary
        self.secondary = secondary
        self.tertiary = tertiary
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        primary = (try? container.decodeIfPresent(Double.self, forKey: .primary)) ?? 0.5
        secondary = (try? container.decodeIfPresent(Double.self, forKey: .secondary)) ?? 0.5
        tertiary = (try? container.decodeIfPresent(Double.self, forKey: .tertiary)) ?? 0.5
    }

    var clamped: SceneControls {
        SceneControls(
            primary: primary.isFinite ? min(1, max(0, primary)) : 0.5,
            secondary: secondary.isFinite ? min(1, max(0, secondary)) : 0.5,
            tertiary: tertiary.isFinite ? min(1, max(0, tertiary)) : 0.5
        )
    }
}

struct ControlDescriptor {
    let label: String
    let lowLabel: String
    let highLabel: String
    let accessibilityHint: String
    var detents: [Double] = []
    var detentLabels: [String] = []
}

enum SoundSceneCategory: String, CaseIterable, Identifiable {
    case atmospheric
    case nature
    case shelter

    var id: Self { self }

    var title: String {
        switch self {
        case .atmospheric: String(localized: "Atmospheric")
        case .nature: String(localized: "Nature")
        case .shelter: String(localized: "Shelter & Transit")
        }
    }

    var scenes: [SoundScene] {
        SoundScene.allCases.filter { $0.category == self }
    }
}

enum SoundScene: String, Codable, CaseIterable, Identifiable {
    case veil, cabin, canopy, undertow, rain, steam, drift, train

    // Output limiter runs at neutral 0 dB pre-gain purely as peak protection.
    static let outputGainDB: Float = 0
    static let outputCeiling: Float = 0.85

    var id: Self { self }

    var dspSceneID: Int32 {
        switch self {
        case .veil: Int32(STILL_SCENE_VEIL.rawValue)
        case .cabin: Int32(STILL_SCENE_CABIN.rawValue)
        case .canopy: Int32(STILL_SCENE_CANOPY.rawValue)
        case .undertow: Int32(STILL_SCENE_UNDERTOW.rawValue)
        case .rain: Int32(STILL_SCENE_RAIN.rawValue)
        case .steam: Int32(STILL_SCENE_STEAM.rawValue)
        case .drift: Int32(STILL_SCENE_DRIFT.rawValue)
        case .train: Int32(STILL_SCENE_TRAIN.rawValue)
        }
    }

    var category: SoundSceneCategory {
        switch self {
        case .veil, .drift: .atmospheric
        case .canopy, .undertow, .rain: .nature
        case .cabin, .steam, .train: .shelter
        }
    }

    var name: String {
        switch self {
        case .veil: String(localized: "Veil")
        case .cabin: String(localized: "Cabin")
        case .canopy: String(localized: "Canopy")
        case .undertow: String(localized: "Undertow")
        case .rain: String(localized: "Rain")
        case .steam: String(localized: "Steam")
        case .drift: String(localized: "scene.drift.name", defaultValue: "Drift")
        case .train: String(localized: "Train")
        }
    }

    var detail: String {
        switch self {
        case .veil: String(localized: "Soft drifting noise")
        case .cabin: String(localized: "Rain on a quiet roof")
        case .canopy: String(localized: "Wind in the trees")
        case .undertow: String(localized: "Ocean swells & mist")
        case .rain: String(localized: "Gentle outdoor rainfall")
        case .steam: String(localized: "Warm radiator & vapor")
        case .drift: String(localized: "Quiet nocturnal cabin hum")
        case .train: String(localized: "Steady rail & coach rhythm")
        }
    }

    var icon: String {
        switch self {
        case .veil: "aqi.medium"
        case .cabin: "house"
        case .canopy: "wind"
        case .undertow: "water.waves"
        case .rain: "cloud.rain"
        case .steam: "humidity"
        case .drift: "road.lanes"
        case .train: "tram"
        }
    }

    var primaryControl: ControlDescriptor {
        switch self {
        case .veil:
            ControlDescriptor(
                label: String(localized: "Shade"),
                lowLabel: String(localized: "Brown"),
                highLabel: String(localized: "White"),
                accessibilityHint: String(localized: "Sweeps the 3D noise cloud smoothly between warm brown, balanced pink, and airy white noise."),
                detents: [0.0, 0.5, 1.0],
                detentLabels: [String(localized: "Brown"), String(localized: "Pink"), String(localized: "White")]
            )
        case .cabin:
            ControlDescriptor(
                label: String(localized: "slider.cabin.downpour.label", defaultValue: "Downpour"),
                lowLabel: String(localized: "Mist"),
                highLabel: String(localized: "Heavy"),
                accessibilityHint: String(localized: "Sweeps from faint misty drizzle to a steady continuous roof downpour.")
            )
        case .canopy:
            ControlDescriptor(
                label: String(localized: "Breeze"),
                lowLabel: String(localized: "Calm"),
                highLabel: String(localized: "Gusty"),
                accessibilityHint: String(localized: "Scales passing woodland wind gusts sweeping across the tree crowns.")
            )
        case .undertow:
            ControlDescriptor(
                label: String(localized: "Swell"),
                lowLabel: String(localized: "Calm"),
                highLabel: String(localized: "Rolling"),
                accessibilityHint: String(localized: "Blends from a deep calm ocean bed into slow rolling wave sets.")
            )
        case .rain:
            ControlDescriptor(
                label: String(localized: "Intensity"),
                lowLabel: String(localized: "Drizzle"),
                highLabel: String(localized: "slider.rain.intensity.high", defaultValue: "Downpour"),
                accessibilityHint: String(localized: "Adjusts rainfall density from a soft drizzle to a lush shower.")
            )
        case .steam:
            ControlDescriptor(
                label: String(localized: "Pressure"),
                lowLabel: String(localized: "Low"),
                highLabel: String(localized: "Full"),
                accessibilityHint: String(localized: "Controls the steady warmth and surge of the boiler undertone.")
            )
        case .drift:
            ControlDescriptor(
                label: String(localized: "Cruise"),
                lowLabel: String(localized: "Idle"),
                highLabel: String(localized: "Highway"),
                accessibilityHint: String(localized: "Shifts the warm cabin hum from a quiet idle to a steady cruise.")
            )
        case .train:
            ControlDescriptor(
                label: String(localized: "Speed"),
                lowLabel: String(localized: "Slow"),
                highLabel: String(localized: "Cruising"),
                accessibilityHint: String(localized: "Adjusts the pacing of the rail carriage and track rhythm.")
            )
        }
    }

    var secondaryControl: ControlDescriptor {
        switch self {
        case .veil:
            ControlDescriptor(
                label: String(localized: "slider.veil.drift.label", defaultValue: "Drift"),
                lowLabel: String(localized: "slider.veil.drift.low", defaultValue: "Still"),
                highLabel: String(localized: "Swirl"),
                accessibilityHint: String(localized: "Controls how freely the frequency layers glide around and over you.")
            )
        case .cabin:
            ControlDescriptor(
                label: String(localized: "Shelter"),
                lowLabel: String(localized: "Open"),
                highLabel: String(localized: "Cozy"),
                accessibilityHint: String(localized: "Draws the virtual cabin walls closer and slightly warmer.")
            )
        case .canopy:
            ControlDescriptor(
                label: String(localized: "Leaves"),
                lowLabel: String(localized: "Hushed"),
                highLabel: String(localized: "Airy"),
                accessibilityHint: String(localized: "Blends in the overhead rustling leaf canopy and delicate dry-leaf shimmer.")
            )
        case .undertow:
            ControlDescriptor(
                label: String(localized: "Spray"),
                lowLabel: String(localized: "Deep"),
                highLabel: String(localized: "Mist"),
                accessibilityHint: String(localized: "Blends soft receding mist and delicate crest shimmer trailing each wave.")
            )
        case .rain:
            ControlDescriptor(
                label: String(localized: "Drops"),
                lowLabel: String(localized: "Soft"),
                highLabel: String(localized: "Crisp"),
                accessibilityHint: String(localized: "Balances soft distant rainfall against crisp nearby leaf and puddle drops.")
            )
        case .steam:
            ControlDescriptor(
                label: String(localized: "Hiss"),
                lowLabel: String(localized: "Warm"),
                highLabel: String(localized: "Airy"),
                accessibilityHint: String(localized: "Opens the overhead vapor hiss from warm steam to bright air.")
            )
        case .drift:
            ControlDescriptor(
                label: String(localized: "slider.drift.cabin.label", defaultValue: "Cabin"),
                lowLabel: String(localized: "Cozy"),
                highLabel: String(localized: "Open"),
                accessibilityHint: String(localized: "Expands the interior space and soft overhead airflow.")
            )
        case .train:
            ControlDescriptor(
                label: String(localized: "Track"),
                lowLabel: String(localized: "Soft"),
                highLabel: String(localized: "Clack"),
                accessibilityHint: String(localized: "Brings forward the rhythmic rail-joint clacks and gentle coach sway.")
            )
        }
    }

    var tertiaryControl: ControlDescriptor {
        switch self {
        case .veil:
            ControlDescriptor(
                label: String(localized: "Space"),
                lowLabel: String(localized: "Close"),
                highLabel: String(localized: "Wide"),
                accessibilityHint: String(localized: "Widens the 3D sound field from an intimate cocoon to an open room.")
            )
        case .cabin:
            ControlDescriptor(
                label: String(localized: "Roof Drops"),
                lowLabel: String(localized: "Muffled"),
                highLabel: String(localized: "Crisp"),
                accessibilityHint: String(localized: "Sharpens the wooden-shingle raindrops pattering on the pitched roof overhead.")
            )
        case .canopy:
            ControlDescriptor(
                label: String(localized: "Depth"),
                lowLabel: String(localized: "Close"),
                highLabel: String(localized: "Distant"),
                accessibilityHint: String(localized: "Sets the surrounding woodland canopy closer or farther overhead.")
            )
        case .undertow:
            ControlDescriptor(
                label: String(localized: "Shore"),
                lowLabel: String(localized: "Near"),
                highLabel: String(localized: "Horizon"),
                accessibilityHint: String(localized: "Spreads the rolling ocean swells outward toward a wide horizon.")
            )
        case .rain:
            ControlDescriptor(
                label: String(localized: "Expanse"),
                lowLabel: String(localized: "Sheltered"),
                highLabel: String(localized: "Open"),
                accessibilityHint: String(localized: "Transitions from steady rain against sheltered walls to open wind-rustled trees.")
            )
        case .steam:
            ControlDescriptor(
                label: String(localized: "Pipes"),
                lowLabel: String(localized: "Centered"),
                highLabel: String(localized: "Wide"),
                accessibilityHint: String(localized: "Spreads the hollow radiator pipe resonance wider across the room.")
            )
        case .drift:
            ControlDescriptor(
                label: String(localized: "Road"),
                lowLabel: String(localized: "Smooth"),
                highLabel: String(localized: "Textured"),
                accessibilityHint: String(localized: "Adds subtle cushioned road seams and soft cabin texture.")
            )
        case .train:
            ControlDescriptor(
                label: String(localized: "Coach"),
                lowLabel: String(localized: "Muffled"),
                highLabel: String(localized: "Spacious"),
                accessibilityHint: String(localized: "Opens the rail carriage acoustics from a cozy sleeper to a spacious coach.")
            )
        }
    }

    func sceneLayout(controls: SceneControls = SceneControls()) -> StillSceneLayout {
        let c = controls.clamped
        var layout = StillSceneLayout()
        noise_scene_layout(dspSceneID, c.primary, c.secondary, c.tertiary, &layout)
        return layout
    }

    // Continuous motion speed scale driven by the scene's controls (0 = frozen seamlessly in place).
    func motionSpeed(for controls: SceneControls) -> Double {
        Double(sceneLayout(controls: controls).motionSpeed)
    }
}

struct ScenePreferences: Codable, Equatable {
    static let key = "still.scenes.v2"
    static let legacySceneKey = "still.scenes.v1"
    static let timers = ProductPreferences.timers

    // Never snaps positive durations to 0 ("Keep playing") and never overflows on extreme Int values.
    static func nearestTimer(for minutes: Int) -> Int {
        guard minutes > 0 else { return 0 }
        let clamped = min(480, max(1, minutes))
        let positiveTimers = timers.filter { $0 > 0 }
        return positiveTimers.min { abs($0 - clamped) < abs($1 - clamped) } ?? 15
    }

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

    init(layout: StillEmitterLayout) {
        switch layout.motionKind {
        case Int32(STILL_MOTION_ORBIT.rawValue):
            self = .orbit(periodSeconds: Double(layout.motionPeriod), phaseOffset: Double(layout.motionPhase))
        case Int32(STILL_MOTION_OVERHEAD_ARC.rawValue):
            self = .overheadArc(periodSeconds: Double(layout.motionPeriod), phaseOffset: Double(layout.motionPhase))
        case Int32(STILL_MOTION_WANDER.rawValue):
            self = .wander(periodSeconds: Double(layout.motionPeriod), amplitude: Double(layout.motionAmount), phaseOffset: Double(layout.motionPhase))
        case Int32(STILL_MOTION_BREATHE.rawValue):
            self = .breathe(periodSeconds: Double(layout.motionPeriod), radiusDelta: Double(layout.motionAmount), phaseOffset: Double(layout.motionPhase))
        default:
            self = .still
        }
    }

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
            guard periodSeconds.isFinite, abs(periodSeconds) > 1e-6, amplitude.isFinite else { return base }
            let phase = 2 * .pi * time / periodSeconds + phaseOffset
            return AVAudio3DPoint(
                x: base.x + Float(amplitude * sin(phase)),
                y: base.y + Float(amplitude * 0.55 * sin(phase * 0.73 + 1.1)),
                z: base.z + Float(amplitude * cos(phase * 0.89))
            )
        case let .breathe(periodSeconds, radiusDelta, phaseOffset):
            guard periodSeconds.isFinite, abs(periodSeconds) > 1e-6, radiusDelta.isFinite else { return base }
            let x = Double(base.x), y = Double(base.y), z = Double(base.z)
            let r = sqrt(x * x + y * y + z * z)
            guard r > 1e-6 else { return base }
            let targetR = max(0.35, r + radiusDelta * sin(2 * .pi * time / periodSeconds + phaseOffset))
            let scale = Float(targetR / r)
            return AVAudio3DPoint(x: base.x * scale, y: base.y * scale, z: base.z * scale)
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

struct SceneEmitter {
    let generator: NoiseLayer
    let position: AVAudio3DPoint
    let level: Double
    let motion: EmitterMotion
    let reverbBlend: Float

    init(generator: NoiseLayer, position: AVAudio3DPoint, level: Double, motion: EmitterMotion = .still, reverbBlend: Float = 0) {
        self.generator = generator
        self.position = position
        self.level = level
        self.motion = motion
        self.reverbBlend = reverbBlend
    }
}

extension SoundScene {
    func emitters(controls: SceneControls = SceneControls()) -> [SceneEmitter] {
        let c = controls.clamped
        let layout = sceneLayout(controls: c)
        let rawEmitters: [StillEmitterLayout] = withUnsafeBytes(of: layout.emitters) { raw in
            Array(raw.bindMemory(to: StillEmitterLayout.self))
        }
        return rawEmitters.enumerated().map { idx, em in
            var gen = NoiseLayer()
            gen.excitation = 0
            gen.lowHz = 30
            gen.highHz = 16000
            let bandWeight = idx < 4 ? (1.0 - c.primary) : (idx < 8 ? c.secondary : c.tertiary)
            gen.presentationDB = -6.0 + 12.0 * bandWeight
            gen.driverSeed = UInt64(2026 + idx * 7919)
            return SceneEmitter(
                generator: gen,
                position: AVAudio3DPoint(x: em.x, y: em.y, z: em.z),
                level: 0.72,
                motion: EmitterMotion(layout: em),
                reverbBlend: em.reverbBlend
            )
        }
    }
}
