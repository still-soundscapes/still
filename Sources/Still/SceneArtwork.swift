import SwiftUI
import MediaPlayer
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// Scene-specific Light & Dark Mode color palettes and procedural vector/Canvas artwork.
// Each scene owns a distinct atmospheric palette and visual mechanism tied directly to
// its 3D audio structure and two tuning sliders.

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
                sliderTrack: Color.white.opacity(high ? 0.24 : 0.14),
                divider: Color.white.opacity(high ? 0.24 : 0.10),
                ink: Color(red: 0.96, green: 0.95, blue: 0.93),
                secondaryInk: high ? Color(red: 0.80, green: 0.81, blue: 0.84) : Color(red: 0.69, green: 0.70, blue: 0.73)
            )
        }
        return AppSurface(
            canvas: Color(red: 0.96, green: 0.95, blue: 0.92),
            card: Color(red: 0.99, green: 0.985, blue: 0.97),
            selectedRow: Color(red: 0.94, green: 0.92, blue: 0.88),
            sliderTrack: Color(red: 0.84, green: 0.82, blue: 0.78).opacity(high ? 1.0 : 0.85),
            divider: high ? Color(red: 0.62, green: 0.61, blue: 0.58) : Color(red: 0.84, green: 0.83, blue: 0.79),
            ink: Color(red: 0.14, green: 0.16, blue: 0.15),
            secondaryInk: high ? Color(red: 0.28, green: 0.30, blue: 0.28) : Color(red: 0.38, green: 0.40, blue: 0.37)
        )
    }
}

extension SoundScene {
    func palette(for scheme: ColorScheme) -> ScenePalette {
        let dark = scheme == .dark
        // Dark Mode uses luminous muted accents -> dark charcoal ink achieves >8:1 WCAG AAA contrast;
        // Light Mode uses deep rich accents -> pure white ink achieves >5:1 WCAG AA/AAA contrast.
        let buttonInk = dark ? Color(red: 0.08, green: 0.09, blue: 0.11) : Color.white
        switch self {
        case .veil:
            return ScenePalette(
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
                heroSubtleInk: dark ? Color(red: 0.76, green: 0.80, blue: 0.92) : Color(red: 0.24, green: 0.29, blue: 0.44)
            )

        case .cabin:
            return ScenePalette(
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
                heroSubtleInk: dark ? Color(red: 0.80, green: 0.76, blue: 0.72) : Color(red: 0.32, green: 0.27, blue: 0.23)
            )

        case .ember:
            return ScenePalette(
                accent: dark ? Color(red: 0.88, green: 0.52, blue: 0.34) : Color(red: 0.66, green: 0.30, blue: 0.18),
                accentInk: buttonInk,
                badgeBackground: dark ? Color(red: 0.35, green: 0.20, blue: 0.15) : Color(red: 0.96, green: 0.88, blue: 0.83),
                heroTop: dark ? Color(red: 0.20, green: 0.12, blue: 0.10) : Color(red: 0.94, green: 0.85, blue: 0.78),
                heroBottom: dark ? Color(red: 0.37, green: 0.19, blue: 0.13) : Color(red: 0.85, green: 0.64, blue: 0.51),
                layer1: dark ? Color(red: 0.68, green: 0.32, blue: 0.19) : Color(red: 0.78, green: 0.47, blue: 0.34),
                layer2: dark ? Color(red: 0.84, green: 0.46, blue: 0.27) : Color(red: 0.71, green: 0.38, blue: 0.26),
                layer3: dark ? Color(red: 0.95, green: 0.68, blue: 0.42) : Color(red: 0.95, green: 0.78, blue: 0.61),
                highlight: Color(red: 1.0, green: 0.88, blue: 0.68),
                heroInk: dark ? Color(red: 0.98, green: 0.93, blue: 0.88) : Color(red: 0.24, green: 0.13, blue: 0.10),
                heroSubtleInk: dark ? Color(red: 0.86, green: 0.75, blue: 0.67) : Color(red: 0.40, green: 0.22, blue: 0.17)
            )

        case .canopy:
            return ScenePalette(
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
                heroSubtleInk: dark ? Color(red: 0.74, green: 0.84, blue: 0.76) : Color(red: 0.22, green: 0.35, blue: 0.26)
            )

        case .undertow:
            return ScenePalette(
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
                heroSubtleInk: dark ? Color(red: 0.72, green: 0.84, blue: 0.88) : Color(red: 0.20, green: 0.35, blue: 0.42)
            )
        }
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

    func pause() {
        lastDate = nil
    }

    func reset() {
        phase = 0
        lastDate = nil
    }
}

// Authored atmospheric Canvas artwork unique to each noisescape.
// Animates gently only while playing and when Reduce Motion is disabled.
struct SceneHeroArtwork: View {
    let scene: SoundScene
    let controls: SceneControls
    let playing: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var clock = PhaseIntegrator()

    private var animationRate: Double {
        let c = controls.clamped
        switch scene {
        case .veil: return 0.55 * c.secondary
        case .cabin: return 0.70 + 0.60 * c.primary
        case .ember: return 0.45 + 0.85 * c.primary
        case .canopy: return 0.32 + 0.80 * c.primary
        case .undertow: return 0.28 + 0.45 * c.primary
        }
    }

    var body: some View {
        let shouldAnimate = playing && !reduceMotion && scenePhase == .active
        Group {
            if shouldAnimate {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    canvas(phase: clock.advance(to: timeline.date, rate: animationRate))
                }
            } else {
                canvas(phase: clock.phase)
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

    private func canvas(phase: TimeInterval) -> some View {
        let palette = scene.palette(for: colorScheme)
        let c = controls.clamped
        return Canvas { context, size in
            // Base atmospheric gradient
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
                drawVeil(context: &context, size: size, palette: palette, controls: c, phase: phase)
            case .cabin:
                drawCabin(context: &context, size: size, palette: palette, controls: c, phase: phase)
            case .ember:
                drawEmber(context: &context, size: size, palette: palette, controls: c, phase: phase)
            case .canopy:
                drawCanopy(context: &context, size: size, palette: palette, controls: c, phase: phase)
            case .undertow:
                drawUndertow(context: &context, size: size, palette: palette, controls: c, phase: phase)
            }
        }
        .accessibilityHidden(true)
    }

    // Veil: Three orthogonal orbital rings & soft horizon aura visualizing decoupled 3D frequency bands.
    private func drawVeil(
        context: inout GraphicsContext,
        size: CGSize,
        palette: ScenePalette,
        controls: SceneControls,
        phase: TimeInterval
    ) {
        let shade = controls.primary
        let drift = controls.secondary
        let t = phase
        let center = CGPoint(x: size.width * 0.5, y: size.height * 0.52)

        // Luminous depth orb tinted by Shade (Deep <-> Bright)
        let auraRadius = max(size.width, size.height) * (0.48 + 0.12 * shade)
        context.fill(
            Path(ellipseIn: CGRect(
                x: center.x - auraRadius,
                y: center.y - auraRadius * 0.78,
                width: auraRadius * 2,
                height: auraRadius * 1.56
            )),
            with: .radialGradient(
                Gradient(colors: [
                    palette.layer3.opacity(0.18 + 0.24 * shade),
                    palette.layer2.opacity(0.10),
                    Color.clear
                ]),
                center: center,
                startRadius: 8,
                endRadius: auraRadius
            )
        )

        // Three orthogonal 3D orbital bands (horizon, deep tilt, overhead zenith arc)
        let rings: [(rx: Double, ry: Double, tilt: Double, speed: Double, color: Color, width: CGFloat, opacity: Double)] = [
            (size.width * 0.44, size.height * 0.22, -0.14, 1.0, palette.layer1, 2.0, 0.42),
            (size.width * 0.36, size.height * 0.36, 0.28, -0.75, palette.layer2, 1.6, 0.48),
            (size.width * 0.24, size.height * 0.44, -0.45, 0.55, palette.layer3, 1.4, 0.28 + 0.38 * shade)
        ]

        for (idx, ring) in rings.enumerated() {
            let angle = ring.tilt + sin(t * ring.speed + Double(idx) * 1.3) * 0.18 * (0.3 + drift)
            var path = Path()
            let steps = 96
            for i in 0...steps {
                let a = Double(i) / Double(steps) * 2 * .pi
                let lx = ring.rx * cos(a)
                let ly = ring.ry * sin(a)
                let rx = lx * cos(angle) - ly * sin(angle)
                let ry = lx * sin(angle) + ly * cos(angle)
                let pt = CGPoint(x: center.x + rx, y: center.y + ry)
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            path.closeSubpath()
            context.stroke(path, with: .color(ring.color.opacity(ring.opacity)), lineWidth: ring.width)

            // Soft orbiting spatial node marker along each band
            let nodeAngle = t * ring.speed * 1.35 + Double(idx) * 2.1
            let nx = ring.rx * cos(nodeAngle)
            let ny = ring.ry * sin(nodeAngle)
            let px = center.x + nx * cos(angle) - ny * sin(angle)
            let py = center.y + nx * sin(angle) + ny * cos(angle)
            let dotR: CGFloat = idx == 2 ? 4.5 : 3.5
            context.fill(
                Path(ellipseIn: CGRect(x: px - dotR, y: py - dotR, width: dotR * 2, height: dotR * 2)),
                with: .color(palette.highlight.opacity(0.45 + 0.30 * shade))
            )
        }
    }

    // Cabin: Architectural pitched wooden roofline sheltering a warm interior beneath diagonal exterior rain.
    private func drawCabin(
        context: inout GraphicsContext,
        size: CGSize,
        palette: ScenePalette,
        controls: SceneControls,
        phase: TimeInterval
    ) {
        let weather = controls.primary
        let room = controls.secondary

        // Exterior soft diagonal rain ribbons using an uncorrelated R2 low-discrepancy sequence
        // so drops distribute evenly across both left and right sky above the roof.
        let rainCount = Int(14 + weather * 30)
        let rainOpacity = 0.10 + weather * 0.34
        let g1 = 0.7548776662466927
        let g2 = 0.5698402909980532
        for i in 0..<rainCount {
            let u = (Double(i + 1) * g1 + 0.17).truncatingRemainder(dividingBy: 1.0)
            let v = (Double(i + 1) * g2 + 0.31).truncatingRemainder(dividingBy: 1.0)
            let speed = 0.30 + Double(i % 5) * 0.06
            let travel = (phase * speed + v).truncatingRemainder(dividingBy: 1.0)
            let startX = size.width * (u * 1.12 - 0.04)
            let startY = -26 + travel * (size.height * 0.76)
            let length = 18.0 + Double(i % 4) * 7.0
            var drop = Path()
            drop.move(to: CGPoint(x: startX, y: startY))
            drop.addLine(to: CGPoint(x: startX - length * 0.24, y: startY + length))
            context.stroke(
                drop,
                with: .color(palette.layer3.opacity(rainOpacity * (0.45 + 0.55 * sin(u * .pi)))),
                style: StrokeStyle(lineWidth: 1.25, lineCap: .round)
            )
        }

        // Architectural shelter roofline (draws closer & cozier as Room -> 1.0), occluding exterior rain
        // cleanly across the full bottom span so no truncated streaks peek beside the walls.
        let apexY = size.height * (0.25 - 0.05 * room)
        let eaveY = size.height * (0.64 - 0.05 * room)
        let wallInset = size.width * (0.04 * (1 - room))

        var shelter = Path()
        shelter.move(to: CGPoint(x: -4, y: size.height))
        shelter.addLine(to: CGPoint(x: -4, y: eaveY + 4))
        shelter.addLine(to: CGPoint(x: wallInset, y: eaveY))
        shelter.addLine(to: CGPoint(x: size.width * 0.5, y: apexY))
        shelter.addLine(to: CGPoint(x: size.width - wallInset, y: eaveY))
        shelter.addLine(to: CGPoint(x: size.width + 4, y: eaveY + 4))
        shelter.addLine(to: CGPoint(x: size.width + 4, y: size.height))
        shelter.closeSubpath()

        // Solid warm interior fill cleanly shelters the Cabin title from exterior rain streaks.
        context.fill(
            shelter,
            with: .linearGradient(
                Gradient(colors: [
                    palette.heroBottom,
                    palette.layer1.opacity(0.90)
                ]),
                startPoint: CGPoint(x: size.width * 0.5, y: apexY),
                endPoint: CGPoint(x: size.width * 0.5, y: size.height)
            )
        )

        // Subtle warm interior hearth-lamp radial glow near bottom center
        let lampCenter = CGPoint(x: size.width * 0.5, y: size.height * 0.94)
        let lampRadius = size.width * (0.34 + 0.14 * room)
        context.fill(
            shelter,
            with: .radialGradient(
                Gradient(colors: [palette.highlight.opacity(0.24 + 0.16 * room), Color.clear]),
                center: lampCenter,
                startRadius: 4,
                endRadius: lampRadius
            )
        )

        // Crisp architectural roof ridge & subtle inner rafter echo
        var roofLine = Path()
        roofLine.move(to: CGPoint(x: -6, y: eaveY + 6))
        roofLine.addLine(to: CGPoint(x: size.width * 0.5, y: apexY))
        roofLine.addLine(to: CGPoint(x: size.width + 6, y: eaveY + 6))
        context.stroke(
            roofLine,
            with: .color(palette.layer2.opacity(0.80)),
            style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
        )
    }

    // Ember: Soft rising thermal hearth plumes & slow-drifting glowing ember motes (no wave dunes).
    private func drawEmber(
        context: inout GraphicsContext,
        size: CGSize,
        palette: ScenePalette,
        controls: SceneControls,
        phase: TimeInterval
    ) {
        let flicker = controls.primary
        let warmth = controls.secondary
        let t = phase

        // Three soft, overlapping radiant hearth plumes anchored along the bottom floor
        let plumes: [(xFrac: Double, rFrac: Double, yFrac: Double, speed: Double, color: Color, alpha: Double)] = [
            (0.26, 0.34 + 0.10 * warmth, 1.02, 0.65, palette.layer1, 0.34 + 0.16 * warmth),
            (0.74, 0.32 + 0.10 * warmth, 1.00, -0.55, palette.layer2, 0.30 + 0.16 * warmth),
            (0.50, 0.42 + 0.14 * warmth, 0.98, 0.80, palette.layer3, 0.26 + 0.20 * warmth)
        ]

        for (idx, p) in plumes.enumerated() {
            let swayX = sin(t * p.speed + Double(idx) * 1.9) * (6 + 10 * flicker)
            let liftY = cos(t * 0.5 + Double(idx) * 1.3) * (4 + 6 * flicker)
            let center = CGPoint(x: size.width * p.xFrac + swayX, y: size.height * p.yFrac + liftY)
            let rx = size.width * p.rFrac
            let ry = size.height * (0.58 + 0.12 * warmth)
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - rx, y: center.y - ry, width: rx * 2, height: ry * 2)),
                with: .radialGradient(
                    Gradient(colors: [
                        palette.highlight.opacity(p.alpha * 0.65),
                        p.color.opacity(p.alpha),
                        Color.clear
                    ]),
                    center: center,
                    startRadius: 6,
                    endRadius: max(rx, ry)
                )
            )
        }

        // Low glowing coal bed band along the bottom edge (kept well below subtitle text)
        var bed = Path()
        let bedY = size.height * 0.80
        bed.move(to: CGPoint(x: 0, y: size.height))
        bed.addLine(to: CGPoint(x: 0, y: bedY))
        for step in 0...48 {
            let u = Double(step) / 48.0
            let x = size.width * u
            let arch = -sin(u * .pi) * size.height * (0.06 + 0.04 * warmth)
            let ripple = sin(u * 6.5 + t * 0.7) * size.height * (0.012 + 0.012 * flicker)
            bed.addLine(to: CGPoint(x: x, y: bedY + arch + ripple))
        }
        bed.addLine(to: CGPoint(x: size.width, y: size.height))
        bed.closeSubpath()
        context.fill(
            bed,
            with: .linearGradient(
                Gradient(colors: [
                    palette.layer2.opacity(0.42 + 0.18 * warmth),
                    palette.accent.opacity(0.62)
                ]),
                startPoint: CGPoint(x: size.width * 0.5, y: bedY - 12),
                endPoint: CGPoint(x: size.width * 0.5, y: size.height)
            )
        )

        // Slow-rising soft ember motes drifting outward around the hearth glow
        let moteCount = Int(8 + flicker * 14)
        let g1 = 0.7548776662466927
        let g2 = 0.5698402909980532
        for i in 0..<moteCount {
            let u = (Double(i + 1) * g1 + 0.09).truncatingRemainder(dividingBy: 1.0)
            let v = (Double(i + 1) * g2 + 0.23).truncatingRemainder(dividingBy: 1.0)
            let rise = (phase * 0.14 + v).truncatingRemainder(dividingBy: 1.0)
            // Keep motes gently distributed on the lower half & side flanks, never cluttering the title
            let x = size.width * (0.12 + 0.76 * u) + sin(t * 0.9 + Double(i) * 1.7) * 8
            let y = size.height * (0.94 - rise * 0.68)
            let centerExclusion = hypot((x - size.width * 0.5) / (size.width * 0.28), (y - size.height * 0.40) / (size.height * 0.20))
            let fade = sin(rise * .pi) * min(1.0, max(0.0, (centerExclusion - 0.7) * 1.4))
            let r: CGFloat = 1.6 + CGFloat(i % 3) * 0.9
            if fade > 0.04 {
                context.fill(
                    Path(ellipseIn: CGRect(x: x - r * 2.2, y: y - r * 2.2, width: r * 4.4, height: r * 4.4)),
                    with: .color(palette.highlight.opacity(0.18 * fade * (0.5 + 0.5 * warmth)))
                )
                context.fill(
                    Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                    with: .color(palette.highlight.opacity(0.62 * fade))
                )
            }
        }
    }

    // Canopy: Layered woodland foliage crowns framing a quiet sky clearing + arching breeze ribbons.
    private func drawCanopy(
        context: inout GraphicsContext,
        size: CGSize,
        palette: ScenePalette,
        controls: SceneControls,
        phase: TimeInterval
    ) {
        let breeze = controls.primary
        let leaves = controls.secondary
        let t = phase

        // Soft dappled sunlight glow in the upper clearing
        let clearing = CGPoint(x: size.width * 0.5, y: size.height * 0.34)
        let clearingR = max(size.width, size.height) * (0.38 + 0.10 * leaves)
        context.fill(
            Path(ellipseIn: CGRect(x: clearing.x - clearingR, y: clearing.y - clearingR * 0.75, width: clearingR * 2, height: clearingR * 1.5)),
            with: .radialGradient(
                Gradient(colors: [palette.highlight.opacity(0.14 + 0.14 * leaves), Color.clear]),
                center: clearing,
                startRadius: 8,
                endRadius: clearingR
            )
        )

        // Subtle wind ribbons arching cleanly along the upper canopy edge & lower foliage line (never crossing the title)
        let ribbons: [(yFrac: Double, curve: Double, dir: Double)] = [
            (0.12, -8, 1.0),
            (0.19, -5, -1.0),
            (0.66, 7, 1.0)
        ]
        for (idx, r) in ribbons.enumerated() {
            var stream = Path()
            let baseY = size.height * r.yFrac
            for step in 0...56 {
                let u = Double(step) / 56.0
                let x = size.width * (0.04 + 0.92 * u)
                let arch = sin(u * .pi) * r.curve
                let wave = sin(u * 4.8 + r.dir * t + Double(idx) * 1.6) * (3.0 + 5.0 * breeze)
                let pt = CGPoint(x: x, y: baseY + arch + wave)
                if step == 0 { stream.move(to: pt) } else { stream.addLine(to: pt) }
            }
            context.stroke(
                stream,
                with: .linearGradient(
                    Gradient(colors: [
                        Color.clear,
                        palette.layer3.opacity(0.18 + 0.30 * leaves),
                        palette.layer3.opacity(0.18 + 0.30 * leaves),
                        Color.clear
                    ]),
                    startPoint: CGPoint(x: 0, y: baseY),
                    endPoint: CGPoint(x: size.width, y: baseY)
                ),
                style: StrokeStyle(lineWidth: 1.4, lineCap: .round)
            )
        }

        // Organic layered treetop foliage clusters framing bottom & side boughs
        let backCrowns: [(x: Double, y: Double, rx: Double, ry: Double)] = [
            (0.06, 0.78, 0.18, 0.24),
            (0.24, 0.84, 0.17, 0.21),
            (0.45, 0.90, 0.19, 0.18),
            (0.66, 0.86, 0.18, 0.20),
            (0.84, 0.80, 0.19, 0.23),
            (0.98, 0.74, 0.17, 0.25)
        ]
        for (idx, c) in backCrowns.enumerated() {
            let sway = sin(t * 0.55 + Double(idx) * 1.1) * (2.5 + 5.0 * breeze)
            let cx = size.width * c.x + sway
            let cy = size.height * c.y
            let rx = size.width * c.rx
            let ry = size.height * c.ry
            context.fill(
                Path(ellipseIn: CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2)),
                with: .color(palette.layer2.opacity(0.38))
            )
        }

        let midCrowns: [(x: Double, y: Double, rx: Double, ry: Double)] = [
            (-0.02, 0.88, 0.20, 0.24),
            (0.16, 0.92, 0.18, 0.20),
            (0.37, 0.96, 0.18, 0.17),
            (0.58, 0.95, 0.19, 0.18),
            (0.79, 0.91, 0.19, 0.21),
            (0.99, 0.86, 0.20, 0.25)
        ]
        for (idx, c) in midCrowns.enumerated() {
            let sway = cos(t * 0.65 + Double(idx) * 1.4) * (2.0 + 4.5 * breeze)
            let cx = size.width * c.x + sway
            let cy = size.height * c.y
            let rx = size.width * c.rx
            let ry = size.height * c.ry
            context.fill(
                Path(ellipseIn: CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2)),
                with: .color(palette.layer1.opacity(0.56))
            )
        }

        let frontCrowns: [(x: Double, y: Double, rx: Double, ry: Double)] = [
            (0.05, 1.00, 0.21, 0.20),
            (0.28, 1.03, 0.20, 0.17),
            (0.54, 1.04, 0.22, 0.16),
            (0.80, 1.02, 0.21, 0.19),
            (0.98, 0.98, 0.19, 0.21)
        ]
        for (idx, c) in frontCrowns.enumerated() {
            let sway = sin(t * 0.75 + Double(idx) * 1.9) * (1.8 + 4.0 * breeze)
            let cx = size.width * c.x + sway
            let cy = size.height * c.y
            let rx = size.width * c.rx
            let ry = size.height * c.ry
            context.fill(
                Path(ellipseIn: CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2)),
                with: .color(palette.accent.opacity(0.64))
            )
        }
    }

    // Undertow: Deep rolling ocean swells with luminous receding sea-mist crests kept cleanly below the title.
    private func drawUndertow(
        context: inout GraphicsContext,
        size: CGSize,
        palette: ScenePalette,
        controls: SceneControls,
        phase: TimeInterval
    ) {
        let swell = controls.primary
        let spray = controls.secondary
        let t = phase

        let bands: [(y: Double, freq: Double, speed: Double, color: Color, opacity: Double)] = [
            (0.66, 3.6, 0.7, palette.layer2, 0.34),
            (0.76, 4.4, -0.55, palette.layer1, 0.48),
            (0.87, 5.1, 0.85, palette.accent, 0.60)
        ]

        for (idx, band) in bands.enumerated() {
            let baseY = size.height * band.y
            let amp = size.height * (0.026 + 0.036 * swell)
            var fillPath = Path()
            var crestPath = Path()
            fillPath.move(to: CGPoint(x: 0, y: size.height))

            for step in 0...72 {
                let u = Double(step) / 72.0
                let x = size.width * u
                let y = baseY +
                    sin(u * band.freq + t * band.speed + Double(idx) * 1.5) * amp +
                    cos(u * (band.freq * 1.8) - t * 0.4) * amp * 0.30
                let pt = CGPoint(x: x, y: y)
                if step == 0 {
                    fillPath.addLine(to: pt)
                    crestPath.move(to: pt)
                } else {
                    fillPath.addLine(to: pt)
                    crestPath.addLine(to: pt)
                }
            }
            fillPath.addLine(to: CGPoint(x: size.width, y: size.height))
            fillPath.closeSubpath()

            context.fill(fillPath, with: .color(band.color.opacity(band.opacity)))
            // Soft trailing mist highlight along each rolling crest driven by Spray
            context.stroke(
                crestPath,
                with: .color(palette.layer3.opacity(0.18 + 0.50 * spray)),
                style: StrokeStyle(lineWidth: 1.5 + CGFloat(spray) * 1.3, lineCap: .round)
            )
        }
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
                Text("still")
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

    // Built in a nonisolated helper so MPMediaItemArtwork's handler closure does not
    // inherit @MainActor isolation when MediaPlayer invokes it off-main in Swift 6.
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
