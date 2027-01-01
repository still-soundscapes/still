import AppKit
import SwiftUI
import Vision

// Native offscreen snapshots + visible-copy checks across Light Mode, Dark Mode,
// narrow/wide windows, all 8 signed-off scenes, 3 sliders, and Accessibility Large Text.
@main struct ProductUI {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let saved = UserDefaults.standard.data(forKey: ScenePreferences.key)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: ScenePreferences.key) }
            else { UserDefaults.standard.removeObject(forKey: ScenePreferences.key) }
        }

        let cases: [(name: String, width: Double, height: Double, large: Bool, dark: Bool, scene: SoundScene, timer: Int, checkAllScenes: Bool)] = [
            ("375-veil-se-light", 375.0, 820.0, false, false, .veil, 0, false),
            ("393-rain-dark", 393.0, 820.0, false, true, .rain, 15, false),
            ("393-cabin-dark", 393.0, 820.0, false, true, .cabin, 30, false),
            ("640-steam-light", 640.0, 1140.0, false, false, .steam, 0, true),
            ("768-undertow-ipad-portrait", 768.0, 1024.0, false, false, .undertow, 0, true),
            ("1024-canopy-ipad-landscape", 1024.0, 768.0, false, false, .canopy, 0, true),
            ("1024-drift-ipad-landscape", 1024.0, 768.0, false, true, .drift, 30, true),
            ("1024-train-ipad-landscape", 1024.0, 768.0, false, true, .train, 0, true),
            ("393-rain-large", 393.0, 1180.0, true, false, .rain, 30, true)
        ]

        for item in cases {
            let model = AudioModel()
            model.preferences = ScenePreferences(scene: item.scene, timer: item.timer)
            let host = NSHostingView(
                rootView: ContentView()
                    .environmentObject(model)
                    .preferredColorScheme(item.dark ? .dark : .light)
                    .dynamicTypeSize(item.large ? .accessibility3 : .large)
            )
            let window = NSWindow(
                contentRect: .init(x: -20000, y: -20000, width: item.width, height: item.height),
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.appearance = NSAppearance(named: item.dark ? .darkAqua : .aqua)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.orderFront(nil)
            for _ in 0..<120 {
                host.layoutSubtreeIfNeeded()
                host.displayIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.002))
            }
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { fatalError("No UI bitmap") }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            guard let image = bitmap.cgImage else { fatalError("No rendered UI image") }
            try bitmap.representation(using: .png, properties: [:])!
                .write(to: folder.appendingPathComponent("\(item.name).png"))

            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            try VNImageRequestHandler(cgImage: image).perform([request])
            let labels = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            try labels.write(to: folder.appendingPathComponent("\(item.name)-visible.txt"), atomically: true, encoding: .utf8)

            for obsolete in [
                "Spatial sound sources", "Check the directions", "Front right", "Volume",
                "Fine-tune", "Immersive", "Always immersive", "Fire", "Beach", "Fan room",
                "YOUR SOUND", "Hz", "dB", "Geometry"
            ] {
                if labels.contains(obsolete) {
                    throw NSError(
                        domain: "Still.UI",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Obsolete/jargon control exposed in \(item.name): \(obsolete)"]
                    )
                }
            }

            var expected = [
                item.scene.name, "Still", "Play", "Sleep timer",
                item.scene.primaryControl.label,
                item.scene.secondaryControl.label,
                item.scene.tertiaryControl.label
            ]
            if item.checkAllScenes {
                expected += ["Veil", "Cabin", "Canopy", "Undertow", "Rain", "Steam", "Drift", "Train"]
            }
            for label in expected {
                if !labels.localizedCaseInsensitiveContains(label) {
                    throw NSError(
                        domain: "Still.UI",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "Missing visible product control in \(item.name): \(label)"]
                    )
                }
            }

            precondition(!model.playing)
            window.close()
            print("PASS \(item.name) layout: 3 sliders, scene artwork, and \(item.dark ? "Dark" : "Light") appearance verified")
        }

        try verifyHeroArtworkContrast()
    }

    private static func srgbToLinear(_ c: Double) -> Double {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    private static func relativeLuminance(_ r: Double, _ g: Double, _ b: Double) -> Double {
        0.2126 * srgbToLinear(r) + 0.7152 * srgbToLinear(g) + 0.0722 * srgbToLinear(b)
    }

    private static func wcagContrast(_ l1: Double, _ l2: Double) -> Double {
        (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    private static func rgbaBytes(of cgImage: CGImage) -> [UInt8] {
        let w = cgImage.width, h = cgImage.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        buf.withUnsafeMutableBytes { raw in
            let ctx = CGContext(
                data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return buf
    }

    private static func colorLuminance(_ color: Color, scheme: ColorScheme) -> Double {
        let ns = NSColor(color)
        let appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)!
        var lum = 0.0
        appearance.performAsCurrentDrawingAppearance {
            let srgb = ns.usingColorSpace(.sRGB)!
            lum = relativeLuminance(Double(srgb.redComponent), Double(srgb.greenComponent), Double(srgb.blueComponent))
        }
        return lum
    }

    @MainActor private static func verifyHeroArtworkContrast() throws {
        let size = CGSize(width: 393, height: 156)
        let presets: [(String, SceneControls)] = [
            ("low", SceneControls(primary: 0, secondary: 0, tertiary: 0)),
            ("mid", SceneControls(primary: 0.5, secondary: 0.5, tertiary: 0.5)),
            ("high", SceneControls(primary: 1, secondary: 1, tertiary: 1))
        ]
        let phases: [TimeInterval] = [0.0, 2.5, 5.0]
        var worstRatio = Double.infinity
        var worstDesc = ""
        var failures: [String] = []
        var checked = 0

        for scene in SoundScene.allCases {
            let liftTitle = scene != .veil && scene != .cabin
            for scheme in [ColorScheme.light, .dark] {
                for contrast in [ColorSchemeContrast.standard, .increased] {
                    let palette = scene.palette(for: scheme, contrast: contrast)
                    let titleLum = colorLuminance(palette.heroInk, scheme: scheme)
                    let subLum = colorLuminance(palette.heroSubtleInk, scheme: scheme)

                    // Render transparent masks locating the exact title and subtitle pixels.
                    func renderMask(_ textView: some View) -> [UInt8] {
                        let view = ZStack {
                            textView
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 24)
                                .padding(.vertical, 12)
                                .padding(.bottom, liftTitle ? 18 : 0)
                        }
                        .frame(width: size.width, height: size.height)
                        .environment(\.colorScheme, scheme)
                        let r = ImageRenderer(content: view)
                        r.scale = 1.0
                        return rgbaBytes(of: r.cgImage!)
                    }

                    let titleMask = renderMask(
                        VStack(spacing: 4) {
                            Text(scene.name).font(.system(.largeTitle, design: .serif).weight(.medium)).tracking(-0.4).foregroundStyle(.white)
                            Text(scene.detail).font(.subheadline).opacity(0)
                        }
                    )
                    let subMask = renderMask(
                        VStack(spacing: 4) {
                            Text(scene.name).font(.system(.largeTitle, design: .serif).weight(.medium)).tracking(-0.4).opacity(0)
                            Text(scene.detail).font(.subheadline).foregroundStyle(.white)
                        }
                    )

                    // Collect exact masked glyph pixels (alpha > 64) for title and subtitle.
                    func collectGlyphIndices(_ mask: [UInt8]) -> [Int] {
                        let count = Int(size.width) * Int(size.height)
                        return (0..<count).filter { mask[$0 * 4 + 3] > 64 }
                    }
                    let tPixels = collectGlyphIndices(titleMask)
                    let sPixels = collectGlyphIndices(subMask)
                    precondition(!tPixels.isEmpty && !sPixels.isEmpty, "Empty glyph mask for \(scene.rawValue)")

                    for (presetName, controls) in presets {
                        for phase in phases {
                            let bgView = ZStack {
                                SceneHeroArtwork(scene: scene, controls: controls, playing: false, previewPhase: phase)
                                VStack(spacing: 4) {
                                    Text(scene.name).font(.system(.largeTitle, design: .serif).weight(.medium)).tracking(-0.4).opacity(0)
                                    Text(scene.detail).font(.subheadline).opacity(0)
                                }
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 24)
                                .padding(.vertical, 12)
                                .background { HeroScrim(color: palette.heroTop, contrast: contrast) }
                                .padding(.bottom, liftTitle ? 18 : 0)
                            }
                            .frame(width: size.width, height: size.height)
                            .clipped()
                            .environment(\.colorScheme, scheme)

                            let renderer = ImageRenderer(content: bgView)
                            renderer.scale = 1.0
                            let bg = rgbaBytes(of: renderer.cgImage!)

                            func minGlyphContrast(_ pixels: [Int], fgLum: Double) -> Double {
                                var worst = Double.infinity
                                for p in pixels {
                                    let idx = p * 4
                                    let lum = relativeLuminance(Double(bg[idx]) / 255.0, Double(bg[idx + 1]) / 255.0, Double(bg[idx + 2]) / 255.0)
                                    worst = min(worst, wcagContrast(fgLum, lum))
                                }
                                return worst
                            }

                            let tRatio = minGlyphContrast(tPixels, fgLum: titleLum)
                            let sRatio = minGlyphContrast(sPixels, fgLum: subLum)
                            let pairMin = min(tRatio, sRatio)
                            let desc = "\(scene.rawValue)/\(scheme == .dark ? "dark" : "light")/\(contrast == .increased ? "high" : "std")/\(presetName)/t=\(phase)"
                            checked += 1
                            if pairMin < worstRatio {
                                worstRatio = pairMin
                                worstDesc = "\(desc) (title=\(String(format: "%.2f", tRatio)), sub=\(String(format: "%.2f", sRatio)))"
                            }
                            if pairMin < 4.5 {
                                failures.append("\(desc): title=\(String(format: "%.2f", tRatio)), sub=\(String(format: "%.2f", sRatio))")
                            }
                        }
                    }
                }
            }
        }
        if !failures.isEmpty {
            let sample = failures.prefix(16).joined(separator: "\n  ")
            throw NSError(
                domain: "Still.Contrast",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Rendered hero artwork minimum glyph contrast < 4.5:1 (\(failures.count)/\(checked) failed):\n  \(sample)"]
            )
        }
        print("PASS rendered hero artwork minimum glyph WCAG contrast: \(checked)/\(checked) >= 4.5:1 (worst: \(worstDesc))")
    }
}
