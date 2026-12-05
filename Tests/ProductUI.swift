import AppKit
import SwiftUI
import Vision

// Native offscreen snapshots + visible-copy checks across Light Mode, Dark Mode,
// narrow/wide windows, all five scenes, and Accessibility Large Text.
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

        let cases: [(name: String, width: Double, height: Double, large: Bool, dark: Bool, scene: SoundScene, timer: Int)] = [
            ("375-veil-se-light", 375.0, 760.0, false, false, .veil, 0),
            ("393-veil-light", 393.0, 752.0, false, false, .veil, 0),
            ("393-ember-dark", 393.0, 752.0, false, true, .ember, 15),
            ("393-cabin-dark", 393.0, 752.0, false, true, .cabin, 30),
            ("640-canopy-light", 640.0, 880.0, false, false, .canopy, 0),
            ("768-undertow-ipad-portrait", 768.0, 1024.0, false, false, .undertow, 0),
            ("1024-canopy-ipad-landscape", 1024.0, 768.0, false, false, .canopy, 0),
            ("1024-cabin-ipad-landscape", 1024.0, 768.0, false, true, .cabin, 30),
            ("393-ember-large", 393.0, 1600.0, true, false, .ember, 30)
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

            let expected = [
                "Veil", "Cabin", "Ember", "Canopy", "Undertow", "Still", "Play", "Sleep timer",
                item.scene.primaryControl.label,
                item.scene.secondaryControl.label
            ]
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
            print("PASS \(item.name) layout: all 5 scenes, sliders and \(item.dark ? "Dark" : "Light") appearance verified")
        }
    }
}
