import SwiftUI
import MediaPlayer
import NoiseDSP
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// Scene-specific Light & Dark Mode color palettes and procedural Canvas artwork.
// Each of the 8 Still v3 scenes owns a distinct atmospheric palette and state-responsive
// visual mechanism tied to all three tuning sliders and live lock-free audio telemetry.

struct ScenePalette {
    let accent: Color
    let accentInk: Color
    let badgeBackground: Color
    let heroTop: Color
    let heroBottom: Color
    let layer1: Color
    let layer2: Color
    let layer3: Color
    let highlight: Color
    let heroInk: Color
    let heroSubtleInk: Color
}

struct AppSurface {
    let canvas: Color
    let card: Color
    let selectedRow: Color
    let sliderTrack: Color
    let divider: Color
    let ink: Color
    let secondaryInk: Color

    static func forScheme(_ scheme: ColorScheme, contrast: ColorSchemeContrast = .standard) -> AppSurface {
        let high = contrast == .increased
        if scheme == .dark {
            return AppSurface(
                canvas: Color(red: 0.08, green: 0.09, blue: 0.11),
                card: Color(red: 0.13, green: 0.14, blue: 0.17),
                selectedRow: Color(red: 0.19, green: 0.21, blue: 0.25),
                sliderTrack: Color.white.opacity(high ? 0.50 : 0.36),
                divider: Color.white.opacity(high ? 0.24 : 0.10),
                ink: Color(red: 0.96, green: 0.95, blue: 0.93),
                secondaryInk: high ? Color(red: 0.80, green: 0.81, blue: 0.84) : Color(red: 0.69, green: 0.70, blue: 0.73)
            )
        }
        return AppSurface(
            canvas: Color(red: 0.96, green: 0.95, blue: 0.92),
            card: Color(red: 0.99, green: 0.985, blue: 0.97),
            selectedRow: Color(red: 0.94, green: 0.92, blue: 0.88),
            sliderTrack: high ? Color(red: 0.45, green: 0.43, blue: 0.40) : Color(red: 0.58, green: 0.56, blue: 0.52),
            divider: high ? Color(red: 0.62, green: 0.61, blue: 0.58) : Color(red: 0.84, green: 0.83, blue: 0.79),
            ink: Color(red: 0.14, green: 0.16, blue: 0.15),
            secondaryInk: high ? Color(red: 0.28, green: 0.30, blue: 0.28) : Color(red: 0.38, green: 0.40, blue: 0.37)
        )
    }
}

extension SoundScene {
    func palette(for scheme: ColorScheme, contrast: ColorSchemeContrast = .standard) -> ScenePalette {
        let dark = scheme == .dark
        let buttonInk = dark ? Color(red: 0.08, green: 0.09, blue: 0.11) : Color.white
        let base: ScenePalette
        switch self {
        case .veil:
            base = ScenePalette(
                accent: dark ? Color(red: 0.56, green: 0.64, blue: 0.88) : Color(red: 0.31, green: 0.38, blue: 0.60),
                accentInk: buttonInk,
                badgeBackground: dark ? Color(red: 0.22, green: 0.26, blue: 0.40) : Color(red: 0.88, green: 0.90, blue: 0.96),
                heroTop: dark ? Color(red: 0.13, green: 0.15, blue: 0.25) : Color(red: 0.83, green: 0.86, blue: 0.93),
                heroBottom: dark ? Color(red: 0.22, green: 0.25, blue: 0.39) : Color(red: 0.69, green: 0.74, blue: 0.85),
                layer1: dark ? Color(red: 0.45, green: 0.52, blue: 0.76) : Color(red: 0.39, green: 0.46, blue: 0.68),
                layer2: dark ? Color(red: 0.62, green: 0.68, blue: 0.88) : Color(red: 0.50, green: 0.57, blue: 0.77),
                layer3: dark ? Color(red: 0.78, green: 0.83, blue: 0.96) : Color(red: 0.96, green: 0.97, blue: 1.00),
                highlight: Color.white,
                heroInk: dark ? Color(red: 0.94, green: 0.95, blue: 0.99) : Color(red: 0.13, green: 0.16, blue: 0.27),
                heroSubtleInk: dark ? Color(red: 0.82, green: 0.85, blue: 0.95) : Color(red: 0.16, green: 0.20, blue: 0.33)
            )

        case .cabin:
            base = ScenePalette(
                accent: dark ? Color(red: 0.78, green: 0.58, blue: 0.42) : Color(red: 0.54, green: 0.36, blue: 0.23),
                accentInk: buttonInk,
                badgeBackground: dark ? Color(red: 0.30, green: 0.23, blue: 0.18) : Color(red: 0.94, green: 0.89, blue: 0.84),
                heroTop: dark ? Color(red: 0.14, green: 0.17, blue: 0.20) : Color(red: 0.82, green: 0.85, blue: 0.87),
                heroBottom: dark ? Color(red: 0.25, green: 0.20, blue: 0.16) : Color(red: 0.89, green: 0.81, blue: 0.73),
                layer1: dark ? Color(red: 0.36, green: 0.27, blue: 0.20) : Color(red: 0.62, green: 0.47, blue: 0.35),
                layer2: dark ? Color(red: 0.52, green: 0.39, blue: 0.28) : Color(red: 0.76, green: 0.60, blue: 0.46),
                layer3: dark ? Color(red: 0.65, green: 0.74, blue: 0.82) : Color(red: 0.36, green: 0.45, blue: 0.53),
                highlight: dark ? Color(red: 0.96, green: 0.80, blue: 0.58) : Color(red: 0.99, green: 0.93, blue: 0.84),
                heroInk: dark ? Color(red: 0.96, green: 0.93, blue: 0.89) : Color(red: 0.18, green: 0.15, blue: 0.13),
                heroSubtleInk: dark ? Color(red: 0.86, green: 0.82, blue: 0.77) : Color(red: 0.21, green: 0.17, blue: 0.14)
            )

        case .canopy:
            base = ScenePalette(
                accent: dark ? Color(red: 0.48, green: 0.72, blue: 0.55) : Color(red: 0.23, green: 0.45, blue: 0.31),
                accentInk: buttonInk,
                badgeBackground: dark ? Color(red: 0.17, green: 0.27, blue: 0.20) : Color(red: 0.87, green: 0.93, blue: 0.88),
                heroTop: dark ? Color(red: 0.11, green: 0.18, blue: 0.14) : Color(red: 0.84, green: 0.90, blue: 0.85),
                heroBottom: dark ? Color(red: 0.18, green: 0.29, blue: 0.22) : Color(red: 0.67, green: 0.79, blue: 0.70),
                layer1: dark ? Color(red: 0.24, green: 0.41, blue: 0.30) : Color(red: 0.34, green: 0.52, blue: 0.40),
                layer2: dark ? Color(red: 0.36, green: 0.56, blue: 0.42) : Color(red: 0.47, green: 0.64, blue: 0.52),
                layer3: dark ? Color(red: 0.62, green: 0.80, blue: 0.66) : Color(red: 0.94, green: 0.97, blue: 0.93),
                highlight: Color(red: 0.92, green: 0.98, blue: 0.92),
                heroInk: dark ? Color(red: 0.93, green: 0.97, blue: 0.93) : Color(red: 0.12, green: 0.21, blue: 0.15),
                heroSubtleInk: dark ? Color(red: 0.80, green: 0.89, blue: 0.82) : Color(red: 0.13, green: 0.25, blue: 0.17)
            )

        case .undertow:
            base = ScenePalette(
                accent: dark ? Color(red: 0.44, green: 0.72, blue: 0.78) : Color(red: 0.18, green: 0.45, blue: 0.53),
                accentInk: buttonInk,
                badgeBackground: dark ? Color(red: 0.15, green: 0.26, blue: 0.30) : Color(red: 0.86, green: 0.92, blue: 0.94),
                heroTop: dark ? Color(red: 0.10, green: 0.17, blue: 0.22) : Color(red: 0.82, green: 0.89, blue: 0.92),
                heroBottom: dark ? Color(red: 0.15, green: 0.28, blue: 0.35) : Color(red: 0.62, green: 0.77, blue: 0.83),
                layer1: dark ? Color(red: 0.21, green: 0.39, blue: 0.47) : Color(red: 0.28, green: 0.51, blue: 0.59),
                layer2: dark ? Color(red: 0.31, green: 0.54, blue: 0.63) : Color(red: 0.42, green: 0.64, blue: 0.72),
                layer3: dark ? Color(red: 0.68, green: 0.85, blue: 0.90) : Color(red: 0.93, green: 0.97, blue: 0.98),
                highlight: Color(red: 0.94, green: 0.99, blue: 1.0),
                heroInk: dark ? Color(red: 0.92, green: 0.97, blue: 0.98) : Color(red: 0.10, green: 0.21, blue: 0.26),
                heroSubtleInk: dark ? Color(red: 0.79, green: 0.89, blue: 0.92) : Color(red: 0.11, green: 0.24, blue: 0.30)
            )

        case .rain:
            base = ScenePalette(
                accent: dark ? Color(red: 0.52, green: 0.69, blue: 0.76) : Color(red: 0.23, green: 0.42, blue: 0.50),
                accentInk: buttonInk,
                badgeBackground: dark ? Color(red: 0.16, green: 0.24, blue: 0.29) : Color(red: 0.86, green: 0.91, blue: 0.93),
                heroTop: dark ? Color(red: 0.11, green: 0.16, blue: 0.20) : Color(red: 0.83, green: 0.88, blue: 0.90),
                heroBottom: dark ? Color(red: 0.17, green: 0.25, blue: 0.29) : Color(red: 0.66, green: 0.76, blue: 0.79),
                layer1: dark ? Color(red: 0.23, green: 0.36, blue: 0.41) : Color(red: 0.32, green: 0.48, blue: 0.54),
                layer2: dark ? Color(red: 0.34, green: 0.51, blue: 0.55) : Color(red: 0.45, green: 0.61, blue: 0.65),
                layer3: dark ? Color(red: 0.72, green: 0.84, blue: 0.89) : Color(red: 0.92, green: 0.96, blue: 0.98),
                highlight: Color(red: 0.95, green: 0.99, blue: 1.00),
                heroInk: dark ? Color(red: 0.93, green: 0.96, blue: 0.98) : Color(red: 0.11, green: 0.20, blue: 0.24),
                heroSubtleInk: dark ? Color(red: 0.80, green: 0.88, blue: 0.91) : Color(red: 0.12, green: 0.23, blue: 0.28)
            )

        case .steam:
            base = ScenePalette(
                accent: dark ? Color(red: 0.80, green: 0.68, blue: 0.56) : Color(red: 0.52, green: 0.40, blue: 0.31),
                accentInk: buttonInk,
                badgeBackground: dark ? Color(red: 0.28, green: 0.24, blue: 0.21) : Color(red: 0.93, green: 0.90, blue: 0.87),
                heroTop: dark ? Color(red: 0.17, green: 0.16, blue: 0.16) : Color(red: 0.90, green: 0.88, blue: 0.85),
                heroBottom: dark ? Color(red: 0.26, green: 0.22, blue: 0.20) : Color(red: 0.79, green: 0.74, blue: 0.69),
                layer1: dark ? Color(red: 0.42, green: 0.36, blue: 0.32) : Color(red: 0.55, green: 0.47, blue: 0.41),
                layer2: dark ? Color(red: 0.59, green: 0.52, blue: 0.46) : Color(red: 0.69, green: 0.61, blue: 0.55),
                layer3: dark ? Color(red: 0.86, green: 0.83, blue: 0.80) : Color(red: 0.98, green: 0.97, blue: 0.95),
                highlight: Color(red: 1.0, green: 0.97, blue: 0.93),
                heroInk: dark ? Color(red: 0.96, green: 0.94, blue: 0.91) : Color(red: 0.19, green: 0.16, blue: 0.14),
                heroSubtleInk: dark ? Color(red: 0.86, green: 0.82, blue: 0.78) : Color(red: 0.21, green: 0.18, blue: 0.15)
            )

        case .drift:
            base = ScenePalette(
                accent: dark ? Color(red: 0.67, green: 0.60, blue: 0.84) : Color(red: 0.39, green: 0.33, blue: 0.56),
                accentInk: buttonInk,
                badgeBackground: dark ? Color(red: 0.23, green: 0.20, blue: 0.33) : Color(red: 0.90, green: 0.88, blue: 0.95),
                heroTop: dark ? Color(red: 0.12, green: 0.11, blue: 0.19) : Color(red: 0.86, green: 0.84, blue: 0.92),
                heroBottom: dark ? Color(red: 0.21, green: 0.18, blue: 0.31) : Color(red: 0.72, green: 0.69, blue: 0.82),
                layer1: dark ? Color(red: 0.37, green: 0.32, blue: 0.53) : Color(red: 0.45, green: 0.40, blue: 0.62),
                layer2: dark ? Color(red: 0.53, green: 0.47, blue: 0.71) : Color(red: 0.58, green: 0.53, blue: 0.74),
                layer3: dark ? Color(red: 0.80, green: 0.76, blue: 0.93) : Color(red: 0.96, green: 0.95, blue: 0.99),
                highlight: Color(red: 0.98, green: 0.94, blue: 1.0),
                heroInk: dark ? Color(red: 0.95, green: 0.94, blue: 0.99) : Color(red: 0.16, green: 0.14, blue: 0.25),
                heroSubtleInk: dark ? Color(red: 0.84, green: 0.81, blue: 0.93) : Color(red: 0.19, green: 0.16, blue: 0.30)
            )

        case .train:
            base = ScenePalette(
                accent: dark ? Color(red: 0.76, green: 0.61, blue: 0.48) : Color(red: 0.47, green: 0.35, blue: 0.27),
                accentInk: buttonInk,
                badgeBackground: dark ? Color(red: 0.26, green: 0.22, blue: 0.19) : Color(red: 0.92, green: 0.89, blue: 0.86),
                heroTop: dark ? Color(red: 0.13, green: 0.14, blue: 0.18) : Color(red: 0.84, green: 0.85, blue: 0.88),
                heroBottom: dark ? Color(red: 0.24, green: 0.20, blue: 0.18) : Color(red: 0.78, green: 0.73, blue: 0.68),
                layer1: dark ? Color(red: 0.38, green: 0.32, blue: 0.28) : Color(red: 0.50, green: 0.43, blue: 0.38),
                layer2: dark ? Color(red: 0.55, green: 0.46, blue: 0.39) : Color(red: 0.64, green: 0.55, blue: 0.48),
                layer3: dark ? Color(red: 0.84, green: 0.77, blue: 0.69) : Color(red: 0.96, green: 0.94, blue: 0.91),
                highlight: Color(red: 0.99, green: 0.91, blue: 0.78),
                heroInk: dark ? Color(red: 0.96, green: 0.94, blue: 0.91) : Color(red: 0.17, green: 0.15, blue: 0.14),
                heroSubtleInk: dark ? Color(red: 0.85, green: 0.82, blue: 0.79) : Color(red: 0.19, green: 0.17, blue: 0.15)
            )
        }
        guard contrast == .increased else { return base }
        return ScenePalette(
            accent: base.accent,
            accentInk: base.accentInk,
            badgeBackground: base.badgeBackground,
            heroTop: base.heroTop,
            heroBottom: base.heroBottom,
            layer1: base.layer1,
            layer2: base.layer2,
            layer3: base.layer3,
            highlight: base.highlight,
            heroInk: base.heroInk,
            heroSubtleInk: base.heroInk
        )
    }
}

// Integrates animation phase incrementally (phase += dt * rate) so adjusting speed sliders
// or pausing/resuming is 100% bumpless with zero phase jumps.
private final class PhaseIntegrator {
    var phase: Double = 0
    private var lastDate: Date?

    func advance(to date: Date, rate: Double) -> Double {
        if let last = lastDate {
            let dt = min(0.1, max(0, date.timeIntervalSince(last)))
            phase += dt * rate
        }
        lastDate = date
        return phase
    }

    func pause() { lastDate = nil }
    func reset() { phase = 0; lastDate = nil }
}

// Authored atmospheric Canvas artwork unique to each of the 8 soundscapes.
// Animates gently at 30 Hz ONLY while foreground + playing + !reduceMotion (0 Hz behind Lock Screen).
struct SceneHeroArtwork: View {
    let scene: SoundScene
    let controls: SceneControls
    let playing: Bool
    var telemetryProvider: () -> NoiseVisualTelemetry = { NoiseVisualTelemetry() }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var clock = PhaseIntegrator()

    private var animationRate: Double {
        let c = controls.clamped
        switch scene {
        case .veil: return 0.55 * c.secondary
        case .cabin: return 0.50 + 0.85 * c.primary
        case .canopy: return 0.34 + 0.82 * c.primary
        case .undertow: return 0.28 + 0.45 * c.primary
        case .rain: return 0.48 + 0.78 * c.primary
        case .steam: return 0.38 + 0.65 * c.primary
        case .drift: return 0.25 + 0.75 * c.primary
        case .train: return 0.42 + 0.95 * c.primary
        }
    }

    var body: some View {
        let shouldAnimate = playing && !reduceMotion && scenePhase == .active
        Group {
            if shouldAnimate {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    let tel = telemetryProvider()
                    canvas(phase: clock.advance(to: timeline.date, rate: animationRate), telemetry: tel)
                }
            } else {
                canvas(phase: clock.phase, telemetry: NoiseVisualTelemetry())
            }
        }
        .onChange(of: playing) { _, isPlaying in
            if !isPlaying { clock.pause() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { clock.pause() }
        }
        .onChange(of: scene) { _, _ in
            clock.reset()
        }
    }

    private func canvas(phase: TimeInterval, telemetry: NoiseVisualTelemetry) -> some View {
        let palette = scene.palette(for: colorScheme, contrast: contrast)
        let c = controls.clamped
        return Canvas { context, size in
            context.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .linearGradient(
                    Gradient(colors: [palette.heroTop, palette.heroBottom]),
                    startPoint: CGPoint(x: size.width * 0.15, y: 0),
                    endPoint: CGPoint(x: size.width * 0.85, y: size.height)
                )
            )

            switch scene {
            case .veil:
                drawVeil(context: &context, size: size, palette: palette, controls: c, phase: phase, tel: telemetry)
            case .cabin:
                drawCabin(context: &context, size: size, palette: palette, controls: c, phase: phase, tel: telemetry)
            case .canopy:
                drawCanopy(context: &context, size: size, palette: palette, controls: c, phase: phase, tel: telemetry)
            case .undertow:
                drawUndertow(context: &context, size: size, palette: palette, controls: c, phase: phase, tel: telemetry)
            case .rain:
                drawRain(context: &context, size: size, palette: palette, controls: c, phase: phase, tel: telemetry)
            case .steam:
                drawSteam(context: &context, size: size, palette: palette, controls: c, phase: phase, tel: telemetry)
            case .drift:
                drawDrift(context: &context, size: size, palette: palette, controls: c, phase: phase, tel: telemetry)
            case .train:
                drawTrain(context: &context, size: size, palette: palette, controls: c, phase: phase, tel: telemetry)
            }
        }
        .accessibilityHidden(true)
    }

    // 1. Veil: Three orthogonal orbital rings & soft horizon aura responding to Shade, Drift & Space.
    private func drawVeil(
        context: inout GraphicsContext, size: CGSize, palette: ScenePalette,
        controls: SceneControls, phase: TimeInterval, tel: NoiseVisualTelemetry
    ) {
        let shade = controls.primary
        let drift = controls.secondary
        let space = controls.tertiary
        let envBoost = Double(tel.envelopeDepth) * 0.12
        let center = CGPoint(x: size.width * 0.5, y: size.height * 0.52)

        let auraRadius = max(size.width, size.height) * (0.42 + 0.14 * space + 0.08 * shade + envBoost)
        context.fill(
            Path(ellipseIn: CGRect(x: center.x - auraRadius, y: center.y - auraRadius * 0.78, width: auraRadius * 2, height: auraRadius * 1.56)),
            with: .radialGradient(
                Gradient(colors: [
                    palette.layer3.opacity(0.16 + 0.24 * shade + envBoost * 0.6),
                    palette.layer2.opacity(0.10),
                    Color.clear
                ]),
                center: center, startRadius: 8, endRadius: auraRadius
            )
        )

        let scale = 0.84 + 0.28 * space
        let rings: [(rx: Double, ry: Double, tilt: Double, speed: Double, color: Color, width: CGFloat, opacity: Double)] = [
            (size.width * 0.42 * scale, size.height * 0.22 * scale, -0.14, 1.0, palette.layer1, 2.0, 0.42 + Double(tel.lowEnergy) * 0.18),
            (size.width * 0.35 * scale, size.height * 0.35 * scale, 0.28, -0.75, palette.layer2, 1.6, 0.46 + Double(tel.midEnergy) * 0.18),
            (size.width * 0.23 * scale, size.height * 0.42 * scale, -0.45, 0.55, palette.layer3, 1.4, 0.26 + 0.38 * shade + Double(tel.highEnergy) * 0.18)
        ]

        for (idx, ring) in rings.enumerated() {
            let angle = ring.tilt + sin(phase * ring.speed + Double(idx) * 1.3) * 0.18 * (0.3 + drift)
            var path = Path()
            for i in 0...96 {
                let a = Double(i) / 96.0 * 2 * .pi
                let lx = ring.rx * cos(a), ly = ring.ry * sin(a)
                let pt = CGPoint(x: center.x + lx * cos(angle) - ly * sin(angle), y: center.y + lx * sin(angle) + ly * cos(angle))
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            path.closeSubpath()
            context.stroke(path, with: .color(ring.color.opacity(min(0.88, ring.opacity))), lineWidth: ring.width)

            let nodeAngle = phase * ring.speed * 1.35 + Double(idx) * 2.1
            let nx = ring.rx * cos(nodeAngle), ny = ring.ry * sin(nodeAngle)
            let px = center.x + nx * cos(angle) - ny * sin(angle)
            let py = center.y + nx * sin(angle) + ny * cos(angle)
            let dotR: CGFloat = idx == 2 ? 4.5 : 3.5
            context.fill(
                Path(ellipseIn: CGRect(x: px - dotR, y: py - dotR, width: dotR * 2, height: dotR * 2)),
                with: .color(palette.highlight.opacity(0.45 + 0.30 * shade))
            )
        }
    }

    // 2. Cabin: Architectural pitched wooden roofline sheltering a warm interior beneath diagonal rain.
    private func drawCabin(
        context: inout GraphicsContext, size: CGSize, palette: ScenePalette,
        controls: SceneControls, phase: TimeInterval, tel: NoiseVisualTelemetry
    ) {
        let downpour = controls.primary
        let shelter = controls.secondary
        let drops = controls.tertiary
        let pulse = Double(tel.transientPulse)

        let rainCount = Int(10 + downpour * 38)
        let rainOpacity = 0.08 + downpour * 0.36
        let g1 = 0.7548776662466927, g2 = 0.5698402909980532
        for i in 0..<rainCount {
            let u = (Double(i + 1) * g1 + 0.17).truncatingRemainder(dividingBy: 1.0)
            let v = (Double(i + 1) * g2 + 0.31).truncatingRemainder(dividingBy: 1.0)
            let speed = 0.30 + Double(i % 5) * 0.06
            let travel = (phase * speed + v).truncatingRemainder(dividingBy: 1.0)
            let startX = size.width * (u * 1.12 - 0.04)
            let startY = -26 + travel * (size.height * 0.76)
            let length = 14.0 + downpour * 12.0 + Double(i % 4) * 5.0
            var drop = Path()
            drop.move(to: CGPoint(x: startX, y: startY))
            drop.addLine(to: CGPoint(x: startX - length * 0.24, y: startY + length))
            context.stroke(
                drop,
                with: .color(palette.layer3.opacity(rainOpacity * (0.45 + 0.55 * sin(u * .pi)))),
                style: StrokeStyle(lineWidth: 1.15, lineCap: .round)
            )
        }

        let apexY = size.height * (0.25 - 0.05 * shelter)
        let eaveY = size.height * (0.64 - 0.05 * shelter)
        let wallInset = size.width * (0.04 * (1 - shelter))

        var shelterPath = Path()
        shelterPath.move(to: CGPoint(x: -4, y: size.height))
        shelterPath.addLine(to: CGPoint(x: -4, y: eaveY + 4))
        shelterPath.addLine(to: CGPoint(x: wallInset, y: eaveY))
        shelterPath.addLine(to: CGPoint(x: size.width * 0.5, y: apexY))
        shelterPath.addLine(to: CGPoint(x: size.width - wallInset, y: eaveY))
        shelterPath.addLine(to: CGPoint(x: size.width + 4, y: eaveY + 4))
        shelterPath.addLine(to: CGPoint(x: size.width + 4, y: size.height))
        shelterPath.closeSubpath()

        context.fill(
            shelterPath,
            with: .linearGradient(
                Gradient(colors: [palette.heroBottom, palette.layer1.opacity(0.90)]),
                startPoint: CGPoint(x: size.width * 0.5, y: apexY),
                endPoint: CGPoint(x: size.width * 0.5, y: size.height)
            )
        )

        let lampCenter = CGPoint(x: size.width * 0.5, y: size.height * 0.94)
        let lampRadius = size.width * (0.34 + 0.14 * shelter + Double(tel.lowEnergy) * 0.06)
        context.fill(
            shelterPath,
            with: .radialGradient(
                Gradient(colors: [palette.highlight.opacity(0.24 + 0.16 * shelter), Color.clear]),
                center: lampCenter, startRadius: 4, endRadius: lampRadius
            )
        )

        var roofLine = Path()
        roofLine.move(to: CGPoint(x: -6, y: eaveY + 6))
        roofLine.addLine(to: CGPoint(x: size.width * 0.5, y: apexY))
        roofLine.addLine(to: CGPoint(x: size.width + 6, y: eaveY + 6))
        context.stroke(
            roofLine,
            with: .color(palette.layer2.opacity(0.80 + 0.15 * drops)),
            style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
        )

        // Subtle roof-drop impact glints along the pitched roof ridge driven by Roof Drops & live transients
        let glintCount = Int(3 + drops * 5)
        for i in 0..<glintCount {
            let u = (Double(i + 1) * g1 + 0.21).truncatingRemainder(dividingBy: 1.0)
            let cycle = (phase * (0.85 + Double(i % 3) * 0.35) + u * 3.0).truncatingRemainder(dividingBy: 1.0)
            let fade = max(0.0, 1.0 - cycle * 2.2) * (0.35 + 0.65 * drops) * (0.65 + 0.55 * pulse)
            if fade > 0.05 {
                let gx = size.width * (0.14 + 0.72 * u)
                let distFromCenter = abs(gx - size.width * 0.5) / (size.width * 0.5)
                let gy = apexY + (eaveY - apexY) * distFromCenter
                let r = CGFloat(2.0 + cycle * 6.0)
                context.stroke(
                    Path(ellipseIn: CGRect(x: gx - r, y: gy - r * 0.5, width: r * 2, height: r)),
                    with: .color(palette.highlight.opacity(fade * 0.55)),
                    lineWidth: 1.0
                )
            }
        }
    }

    // 3. Canopy: Layered woodland foliage crowns framing a quiet sky clearing + arching breeze ribbons.
    private func drawCanopy(
        context: inout GraphicsContext, size: CGSize, palette: ScenePalette,
        controls: SceneControls, phase: TimeInterval, tel: NoiseVisualTelemetry
    ) {
        let breeze = controls.primary
        let leaves = controls.secondary
        let depth = controls.tertiary
        let gustBoost = Double(tel.envelopeDepth) * 0.45

        let clearing = CGPoint(x: size.width * 0.5, y: size.height * 0.34)
        let clearingR = max(size.width, size.height) * (0.35 + 0.12 * leaves + 0.06 * depth)
        context.fill(
            Path(ellipseIn: CGRect(x: clearing.x - clearingR, y: clearing.y - clearingR * 0.75, width: clearingR * 2, height: clearingR * 1.5)),
            with: .radialGradient(
                Gradient(colors: [palette.highlight.opacity(0.14 + 0.14 * leaves), Color.clear]),
                center: clearing, startRadius: 8, endRadius: clearingR
            )
        )

        let ribbons: [(yFrac: Double, curve: Double, dir: Double)] = [(0.12, -8, 1.0), (0.19, -5, -1.0), (0.66, 7, 1.0)]
        for (idx, r) in ribbons.enumerated() {
            var stream = Path()
            let baseY = size.height * r.yFrac
            for step in 0...56 {
                let u = Double(step) / 56.0
                let x = size.width * (0.04 + 0.92 * u)
                let arch = sin(u * .pi) * r.curve
                let wave = sin(u * 4.8 + r.dir * phase + Double(idx) * 1.6) * (3.0 + (5.0 + 4.0 * gustBoost) * breeze)
                let pt = CGPoint(x: x, y: baseY + arch + wave)
                if step == 0 { stream.move(to: pt) } else { stream.addLine(to: pt) }
            }
            context.stroke(
                stream,
                with: .linearGradient(
                    Gradient(colors: [Color.clear, palette.layer3.opacity(0.18 + 0.30 * leaves + Double(tel.highEnergy) * 0.14), palette.layer3.opacity(0.18 + 0.30 * leaves), Color.clear]),
                    startPoint: CGPoint(x: 0, y: baseY), endPoint: CGPoint(x: size.width, y: baseY)
                ),
                style: StrokeStyle(lineWidth: 1.4, lineCap: .round)
            )
        }

        let depthScale = 1.05 - 0.14 * depth
        let layers: [(crowns: [(Double, Double, Double, Double)], color: Color, alpha: Double, speed: Double)] = [
            ([(0.06, 0.78, 0.18, 0.24), (0.24, 0.84, 0.17, 0.21), (0.45, 0.90, 0.19, 0.18), (0.66, 0.86, 0.18, 0.20), (0.84, 0.80, 0.19, 0.23), (0.98, 0.74, 0.17, 0.25)], palette.layer2, 0.38, 0.55),
            ([(-0.02, 0.88, 0.20, 0.24), (0.16, 0.92, 0.18, 0.20), (0.37, 0.96, 0.18, 0.17), (0.58, 0.95, 0.19, 0.18), (0.79, 0.91, 0.19, 0.21), (0.99, 0.86, 0.20, 0.25)], palette.layer1, 0.56, 0.65),
            ([(0.05, 1.00, 0.21, 0.20), (0.28, 1.03, 0.20, 0.17), (0.54, 1.04, 0.22, 0.16), (0.80, 1.02, 0.21, 0.19), (0.98, 0.98, 0.19, 0.21)], palette.accent, 0.64, 0.75)
        ]
        for (lIdx, layer) in layers.enumerated() {
            for (idx, c) in layer.crowns.enumerated() {
                let sway = sin(phase * layer.speed + Double(idx + lIdx) * 1.2) * (2.2 + (4.5 + 3.5 * gustBoost) * breeze)
                let cx = size.width * c.0 + sway
                let cy = size.height * c.1
                let rx = size.width * c.2 * depthScale
                let ry = size.height * c.3 * depthScale
                context.fill(
                    Path(ellipseIn: CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2)),
                    with: .color(layer.color.opacity(layer.alpha))
                )
            }
        }
    }

    // 4. Undertow: Deep rolling ocean swells with luminous receding sea-mist crests.
    private func drawUndertow(
        context: inout GraphicsContext, size: CGSize, palette: ScenePalette,
        controls: SceneControls, phase: TimeInterval, tel: NoiseVisualTelemetry
    ) {
        let swell = controls.primary
        let spray = controls.secondary
        let shore = controls.tertiary
        let swellLift = Double(tel.lowEnergy) * 0.018

        let bands: [(y: Double, freq: Double, speed: Double, color: Color, opacity: Double)] = [
            (0.65 + 0.04 * shore, 3.6 - 0.5 * shore, 0.70, palette.layer2, 0.34),
            (0.76 + 0.02 * shore, 4.4 - 0.4 * shore, -0.55, palette.layer1, 0.48),
            (0.87, 5.1, 0.85, palette.accent, 0.60)
        ]

        for (idx, band) in bands.enumerated() {
            let baseY = size.height * band.y
            let amp = size.height * (0.024 + 0.036 * swell + swellLift)
            var fillPath = Path()
            var crestPath = Path()
            fillPath.move(to: CGPoint(x: 0, y: size.height))
            for step in 0...72 {
                let u = Double(step) / 72.0
                let x = size.width * u
                let y = baseY + sin(u * band.freq + phase * band.speed + Double(idx) * 1.5) * amp
                    + cos(u * (band.freq * 1.8) - phase * 0.4) * amp * 0.30
                let pt = CGPoint(x: x, y: y)
                fillPath.addLine(to: pt)
                if step == 0 { crestPath.move(to: pt) } else { crestPath.addLine(to: pt) }
            }
            fillPath.addLine(to: CGPoint(x: size.width, y: size.height))
            fillPath.closeSubpath()

            context.fill(fillPath, with: .color(band.color.opacity(band.opacity)))
            context.stroke(
                crestPath,
                with: .color(palette.layer3.opacity(0.16 + 0.48 * spray + Double(tel.highEnergy) * 0.16)),
                style: StrokeStyle(lineWidth: 1.4 + CGFloat(spray) * 1.2, lineCap: .round)
            )
        }
    }

    // 5. Rain: Gentle outdoor rainfall into concentric water ripples, morphing Sheltered <-> Open trees.
    private func drawRain(
        context: inout GraphicsContext, size: CGSize, palette: ScenePalette,
        controls: SceneControls, phase: TimeInterval, tel: NoiseVisualTelemetry
    ) {
        let intensity = controls.primary
        let drops = controls.secondary
        let expanse = controls.tertiary
        let pulse = Double(tel.transientPulse)
        let g1 = 0.7548776662466927, g2 = 0.5698402909980532

        // Subtle falling rain streaks across the sky
        let count = Int(16 + intensity * 32)
        for i in 0..<count {
            let u = (Double(i + 1) * g1 + 0.11).truncatingRemainder(dividingBy: 1.0)
            let v = (Double(i + 1) * g2 + 0.27).truncatingRemainder(dividingBy: 1.0)
            let speed = 0.36 + Double(i % 4) * 0.08
            let travel = (phase * speed + v).truncatingRemainder(dividingBy: 1.0)
            let x = size.width * (u * 1.08 - 0.04)
            let y = -20 + travel * (size.height * 0.92)
            let len = 12.0 + intensity * 10.0 + Double(i % 3) * 4.0
            let slant = 0.08 + 0.18 * expanse
            var streak = Path()
            streak.move(to: CGPoint(x: x, y: y))
            streak.addLine(to: CGPoint(x: x - len * slant, y: y + len))
            context.stroke(
                streak,
                with: .color(palette.layer3.opacity((0.12 + 0.26 * intensity) * (0.45 + 0.55 * sin(u * .pi)))),
                style: StrokeStyle(lineWidth: 1.1, lineCap: .round)
            )
        }

        // Subtle open-canopy wet bough silhouettes along the top corners as Expanse -> Open
        if expanse > 0.08 {
            let sway = sin(phase * 0.6) * (3.0 + 4.0 * expanse)
            let cornerBoughs: [(x: Double, y: Double, rx: Double, ry: Double)] = [
                (-0.04, 0.04, 0.22, 0.20), (0.14, -0.02, 0.18, 0.15),
                (1.04, 0.05, 0.22, 0.20), (0.86, -0.02, 0.18, 0.15)
            ]
            for b in cornerBoughs {
                let cx = size.width * b.x + sway
                let cy = size.height * b.y
                let rx = size.width * b.rx, ry = size.height * b.ry
                context.fill(
                    Path(ellipseIn: CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2)),
                    with: .color(palette.layer1.opacity(0.28 * expanse))
                )
            }
        }

        // Calm puddle water surface + expanding concentric raindrop ripples along bottom third
        let waterY = size.height * 0.68
        context.fill(
            Path(CGRect(x: 0, y: waterY, width: size.width, height: size.height - waterY)),
            with: .linearGradient(
                Gradient(colors: [palette.layer1.opacity(0.26), palette.accent.opacity(0.42)]),
                startPoint: CGPoint(x: size.width * 0.5, y: waterY),
                endPoint: CGPoint(x: size.width * 0.5, y: size.height)
            )
        )

        let rippleCount = Int(5 + drops * 7)
        for i in 0..<rippleCount {
            let u = (Double(i + 1) * g1 + 0.37).truncatingRemainder(dividingBy: 1.0)
            let v = (Double(i + 1) * g2 + 0.53).truncatingRemainder(dividingBy: 1.0)
            let life = (phase * (0.42 + Double(i % 3) * 0.12) + v).truncatingRemainder(dividingBy: 1.0)
            let cx = size.width * (0.08 + 0.84 * u)
            let cy = waterY + size.height * (0.07 + 0.22 * v)
            let maxR = CGFloat(14.0 + 18.0 * drops + 8.0 * pulse)
            let rx = maxR * CGFloat(life)
            let ry = rx * 0.32
            let alpha = (1.0 - life) * (0.20 + 0.38 * drops)
            if alpha > 0.03 {
                context.stroke(
                    Path(ellipseIn: CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2)),
                    with: .color(palette.layer3.opacity(alpha)),
                    lineWidth: 1.2
                )
            }
        }
    }

    // 6. Steam: Warm cast-iron architectural radiator ribs releasing curling luminous vapor plumes.
    private func drawSteam(
        context: inout GraphicsContext, size: CGSize, palette: ScenePalette,
        controls: SceneControls, phase: TimeInterval, tel: NoiseVisualTelemetry
    ) {
        let pressure = controls.primary
        let hiss = controls.secondary
        let pipes = controls.tertiary
        let breath = Double(tel.envelopeDepth) * 0.18

        // Soft ascending vapor plumes drifting across the upper field
        let plumeCount = 5
        for i in 0..<plumeCount {
            let frac = (Double(i) + 0.5) / Double(plumeCount)
            let spreadX = 0.5 + (frac - 0.5) * (0.42 + 0.48 * pipes)
            let sway = sin(phase * (0.52 + Double(i) * 0.11) + Double(i) * 1.4) * (10.0 + 14.0 * hiss)
            let riseY = (phase * (0.16 + 0.08 * pressure) + Double(i) * 0.23).truncatingRemainder(dividingBy: 1.0)
            let cx = size.width * spreadX + sway
            let cy = size.height * (0.84 - riseY * 0.72)
            let rx = size.width * (0.14 + 0.10 * hiss + 0.08 * riseY)
            let ry = size.height * (0.16 + 0.10 * pressure)
            let fade = sin(riseY * .pi) * (0.14 + 0.20 * hiss + breath)
            context.fill(
                Path(ellipseIn: CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2)),
                with: .radialGradient(
                    Gradient(colors: [palette.layer3.opacity(fade), Color.clear]),
                    center: CGPoint(x: cx, y: cy), startRadius: 4, endRadius: max(rx, ry)
                )
            )
        }

        // Architectural cast-iron radiator ribs resting quietly along the bottom edge
        let ribCount = 9
        let totalSpan = size.width * (0.42 + 0.42 * pipes)
        let startX = (size.width - totalSpan) * 0.5
        let ribW = max(6.0, totalSpan / Double(ribCount) * 0.46)
        let ribTop = size.height * (0.76 - 0.05 * pressure)
        for i in 0..<ribCount {
            let u = Double(i) / Double(ribCount - 1)
            let x = startX + u * totalSpan - ribW * 0.5
            let rect = CGRect(x: x, y: ribTop, width: ribW, height: size.height - ribTop + 8)
            context.fill(
                Path(roundedRect: rect, cornerRadius: ribW * 0.45),
                with: .linearGradient(
                    Gradient(colors: [palette.layer2.opacity(0.60), palette.layer1.opacity(0.85)]),
                    startPoint: CGPoint(x: x, y: ribTop),
                    endPoint: CGPoint(x: x, y: size.height)
                )
            )
        }
    }

    // 7. Drift: Serene twilight horizon bands & cushioned nocturnal light ribbons gliding smoothly past.
    private func drawDrift(
        context: inout GraphicsContext, size: CGSize, palette: ScenePalette,
        controls: SceneControls, phase: TimeInterval, tel: NoiseVisualTelemetry
    ) {
        let cruise = controls.primary
        let cabin = controls.secondary
        let road = controls.tertiary
        let glow = Double(tel.lowEnergy) * 0.16

        // Soft twilight horizon glow
        let horizonY = size.height * (0.68 - 0.05 * cabin)
        context.fill(
            Path(ellipseIn: CGRect(x: -size.width * 0.1, y: horizonY - size.height * 0.32, width: size.width * 1.2, height: size.height * 0.64)),
            with: .radialGradient(
                Gradient(colors: [palette.layer3.opacity(0.18 + 0.14 * cabin + glow), Color.clear]),
                center: CGPoint(x: size.width * 0.5, y: horizonY),
                startRadius: 6, endRadius: size.width * 0.62
            )
        )

        // Smooth nocturnal horizontal drift ribbons gliding steadily past the window
        let lanes: [(yFrac: Double, speed: Double, width: CGFloat, alpha: Double)] = [
            (0.72, 0.45, 2.2, 0.34),
            (0.80, 0.72, 1.8, 0.44),
            (0.88, 1.05, 1.5, 0.52)
        ]
        for (idx, lane) in lanes.enumerated() {
            let y = size.height * lane.yFrac
            var path = Path()
            for step in 0...56 {
                let u = Double(step) / 56.0
                let x = size.width * u
                let ripple = sin(u * 5.0 + phase * lane.speed + Double(idx) * 1.7) * (1.5 + 3.2 * road)
                let pt = CGPoint(x: x, y: y + ripple)
                if step == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            context.stroke(
                path,
                with: .linearGradient(
                    Gradient(colors: [Color.clear, palette.layer2.opacity(lane.alpha), palette.layer3.opacity(lane.alpha), Color.clear]),
                    startPoint: CGPoint(x: 0, y: y), endPoint: CGPoint(x: size.width, y: y)
                ),
                style: StrokeStyle(lineWidth: lane.width, lineCap: .round)
            )

            // Soft passing light bokeh gliding silently across the horizon
            let px = size.width * (1.15 - (phase * (0.16 + 0.24 * cruise) * lane.speed + Double(idx) * 0.37).truncatingRemainder(dividingBy: 1.3))
            let r = CGFloat(6.0 + 5.0 * cabin)
            context.fill(
                Path(ellipseIn: CGRect(x: px - r * 2.2, y: y - r * 0.6, width: r * 4.4, height: r * 1.2)),
                with: .color(palette.highlight.opacity(0.22 + 0.16 * cruise))
            )
        }
    }

    // 8. Train: Rhythmic twilight horizon rails & scrolling sleeper ties beneath a warm coach vista.
    private func drawTrain(
        context: inout GraphicsContext, size: CGSize, palette: ScenePalette,
        controls: SceneControls, phase: TimeInterval, tel: NoiseVisualTelemetry
    ) {
        let speed = controls.primary
        let track = controls.secondary
        let coach = controls.tertiary
        let pulse = Double(tel.transientPulse)

        let horizonY = size.height * 0.66
        // Ground twilight embankment
        context.fill(
            Path(CGRect(x: 0, y: horizonY, width: size.width, height: size.height - horizonY)),
            with: .linearGradient(
                Gradient(colors: [palette.layer1.opacity(0.45), palette.layer1.opacity(0.82)]),
                startPoint: CGPoint(x: size.width * 0.5, y: horizonY),
                endPoint: CGPoint(x: size.width * 0.5, y: size.height)
            )
        )

        // Two clean receding perspective rails converging toward the horizon center
        let vp = CGPoint(x: size.width * 0.5, y: horizonY)
        let spread = size.width * (0.20 + 0.12 * coach)
        for sign in [-1.0, 1.0] {
            var rail = Path()
            rail.move(to: CGPoint(x: vp.x + sign * 8.0, y: horizonY))
            rail.addLine(to: CGPoint(x: vp.x + sign * spread, y: size.height + 4))
            context.stroke(
                rail,
                with: .color(palette.layer3.opacity(0.55 + 0.25 * track)),
                style: StrokeStyle(lineWidth: 1.8, lineCap: .round)
            )
        }

        // Gently scrolling perspective sleeper ties synced to Speed + subtle Track pulse
        let tieCount = 8
        for i in 0..<tieCount {
            let u = (phase * (0.32 + 0.45 * speed) + Double(i) / Double(tieCount)).truncatingRemainder(dividingBy: 1.0)
            let persp = u * u // quadratic depth foreshortening
            let y = horizonY + (size.height - horizonY + 8) * persp
            let halfW = 10.0 + spread * 1.15 * persp
            var tie = Path()
            tie.move(to: CGPoint(x: vp.x - halfW, y: y))
            tie.addLine(to: CGPoint(x: vp.x + halfW, y: y))
            context.stroke(
                tie,
                with: .color(palette.layer2.opacity((0.20 + 0.42 * persp) * (0.65 + 0.35 * track + 0.25 * pulse))),
                style: StrokeStyle(lineWidth: CGFloat(1.0 + 2.2 * persp), lineCap: .round)
            )
        }

        // Subtle warm coach-window side vignette softening the edges as Coach -> Muffled
        let sideOpacity = 0.24 * (1.0 - coach * 0.65)
        context.fill(
            Path(CGRect(x: 0, y: 0, width: size.width * 0.10, height: size.height)),
            with: .linearGradient(Gradient(colors: [palette.layer1.opacity(sideOpacity), Color.clear]),
                                  startPoint: .zero, endPoint: CGPoint(x: size.width * 0.10, y: 0))
        )
        context.fill(
            Path(CGRect(x: size.width * 0.90, y: 0, width: size.width * 0.10, height: size.height)),
            with: .linearGradient(Gradient(colors: [Color.clear, palette.layer1.opacity(sideOpacity)]),
                                  startPoint: CGPoint(x: size.width * 0.90, y: 0), endPoint: CGPoint(x: size.width, y: 0))
        )
    }
}

// Renders and caches square Lock Screen / Control Center artwork matching each scene's Canvas art.
@MainActor enum SceneArtworkRenderer {
    private static var cache: [SoundScene: MPMediaItemArtwork] = [:]

    static func nowPlayingArtwork(for scene: SoundScene) -> MPMediaItemArtwork? {
        if let existing = cache[scene] { return existing }
        let palette = scene.palette(for: .dark)
        let tile = ZStack {
            SceneHeroArtwork(scene: scene, controls: SceneControls(), playing: false)
            VStack(spacing: 10) {
                Text(scene.name)
                    .font(.system(size: 58, weight: .medium, design: .serif))
                    .tracking(-0.8)
                Text(verbatim: "still")
                    .font(.system(size: 22, weight: .regular, design: .serif))
                    .foregroundStyle(palette.heroSubtleInk)
            }
            .foregroundStyle(palette.heroInk)
            .padding(.bottom, scene == .veil || scene == .cabin ? 0 : 48)
        }
        .frame(width: 512, height: 512)
        .environment(\.colorScheme, .dark)

        let renderer = ImageRenderer(content: tile)
        renderer.scale = 1.0
        #if os(iOS)
        guard let image = renderer.uiImage else { return nil }
        let artwork = makeArtwork(image: image)
        #else
        guard let cgImage = renderer.cgImage else { return nil }
        let size = CGSize(width: cgImage.width, height: cgImage.height)
        let artwork = makeArtwork(cgImage: cgImage, size: size)
        #endif
        cache[scene] = artwork
        return artwork
    }

    #if os(iOS)
    private nonisolated static func makeArtwork(image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
    #else
    private nonisolated static func makeArtwork(cgImage: CGImage, size: CGSize) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: size) { _ in NSImage(cgImage: cgImage, size: size) }
    }
    #endif
}
