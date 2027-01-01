import Foundation
import AppIntents

enum StillIntentError: Error, CustomLocalizedStringResourceConvertible {
    case audioStartFailed

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .audioStartFailed:
            return "Audio couldn’t start. Check your headphones or output device, then try again."
        }
    }
}

// Shared AudioPlaybackIntent invoked by voice shortcuts, Action Button, and iOS 18 Control Center.
// iOS executes AudioPlaybackIntent directly inside the main Still app process.
struct ToggleStillIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Toggle Still"
    static var description = IntentDescription("Play or pause your active Still soundscape.")
    static var openAppWhenRun: Bool = false

    init() {}

    @MainActor func perform() async throws -> some IntentResult {
        #if !STILL_WIDGET_EXTENSION
        let model = AudioModel.shared
        if model.playing {
            model.pause()
        } else if !model.play() {
            throw StillIntentError.audioStartFailed
        }
        #endif
        return .result()
    }
}
