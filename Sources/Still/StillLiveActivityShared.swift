import Foundation
import AppIntents

// Shared AudioPlaybackIntent invoked by Siri, Shortcuts, Action Button, and iOS 18 Control Center.
// iOS executes AudioPlaybackIntent directly inside the main Still app process.
struct ToggleStillIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Toggle Still"
    static var description = IntentDescription("Play or pause your active Still soundscape.")
    static var openAppWhenRun: Bool = false

    init() {}

    @MainActor func perform() async throws -> some IntentResult {
        #if !STILL_WIDGET_EXTENSION
        AudioModel.shared.toggle()
        #endif
        return .result()
    }
}
