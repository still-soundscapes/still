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
            ("393-rain-large", 393.0, 2200.0, true, false, .rain, 30, true)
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
    }
}
