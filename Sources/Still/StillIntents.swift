import AppIntents
import Foundation

enum SoundSceneAppEnum: String, AppEnum {
    case veil, cabin, canopy, undertow, rain, steam, drift, train

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Soundscape"

    static var caseDisplayRepresentations: [SoundSceneAppEnum: DisplayRepresentation] = [
        .veil: DisplayRepresentation(title: "Veil", subtitle: "Soft drifting noise"),
        .cabin: DisplayRepresentation(title: "Cabin", subtitle: "Rain on a quiet roof"),
        .canopy: DisplayRepresentation(title: "Canopy", subtitle: "Wind in the trees"),
        .undertow: DisplayRepresentation(title: "Undertow", subtitle: "Ocean swells & mist"),
        .rain: DisplayRepresentation(title: "Rain", subtitle: "Gentle outdoor rainfall"),
        .steam: DisplayRepresentation(title: "Steam", subtitle: "Warm radiator & vapor"),
        .drift: DisplayRepresentation(
            title: LocalizedStringResource("scene.drift.name", defaultValue: "Drift"),
            subtitle: "Quiet nocturnal cabin hum"
        ),
        .train: DisplayRepresentation(title: "Train", subtitle: "Steady rail & coach rhythm")
    ]

    var soundScene: SoundScene {
        switch self {
        case .veil: .veil
        case .cabin: .cabin
        case .canopy: .canopy
        case .undertow: .undertow
        case .rain: .rain
        case .steam: .steam
        case .drift: .drift
        case .train: .train
        }
    }
}

enum SleepTimerAppEnum: String, AppEnum {
    case keepPlaying, minutes15, minutes30, hour1, hours2, hours4, hours8

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Sleep Timer"

    static var caseDisplayRepresentations: [SleepTimerAppEnum: DisplayRepresentation] = [
        .keepPlaying: DisplayRepresentation(title: "Keep playing"),
        .minutes15: DisplayRepresentation(title: "15 minutes"),
        .minutes30: DisplayRepresentation(title: "30 minutes"),
        .hour1: DisplayRepresentation(title: "1 hour"),
        .hours2: DisplayRepresentation(title: "2 hours"),
        .hours4: DisplayRepresentation(title: "4 hours"),
        .hours8: DisplayRepresentation(title: "8 hours")
    ]

    var duration: SleepTimerDuration {
        switch self {
        case .keepPlaying: .keepPlaying
        case .minutes15: .minutes15
        case .minutes30: .minutes30
        case .hour1: .hour1
        case .hours2: .hours2
        case .hours4: .hours4
        case .hours8: .hours8
        }
    }

    var minutes: Int { duration.minutes }
}

struct PlaySoundscapeIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Play Soundscape"
    static var description = IntentDescription(
        "Start a 3D soundscape in Still, with optional sleep timer and head-tracking settings."
    )
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Soundscape")
    var soundscape: SoundSceneAppEnum

    @Parameter(title: "Sleep Timer")
    var sleepTimer: SleepTimerAppEnum?

    @Parameter(
        title: "Head Tracking",
        description: "Turn off for sleep or lying down."
    )
    var headTracking: Bool?

    static var parameterSummary: some ParameterSummary {
        Summary("Play \(\.$soundscape) in Still") {
            \.$sleepTimer
            \.$headTracking
        }
    }

    @MainActor func perform() async throws -> some IntentResult {
        let model = AudioModel.shared
        model.preferences.scene = soundscape.soundScene
        if let sleepTimer {
            model.setTimer(sleepTimer.minutes)
        }
        if let headTracking {
            model.preferences.headTracking = headTracking
        }
        if !model.playing && !model.play() {
            throw StillIntentError.audioStartFailed
        }
        return .result()
    }
}

struct PlayStillIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Play Still"
    static var description = IntentDescription("Start playing your active Still soundscape.")
    static var openAppWhenRun: Bool = false

    @MainActor func perform() async throws -> some IntentResult {
        let model = AudioModel.shared
        if !model.playing && !model.play() {
            throw StillIntentError.audioStartFailed
        }
        return .result()
    }
}

struct PauseStillIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Pause Still"
    static var description = IntentDescription("Gently fade out and pause Still.")
    static var openAppWhenRun: Bool = false

    @MainActor func perform() async throws -> some IntentResult {
        AudioModel.shared.pause()
        return .result()
    }
}

struct SetSleepTimerIntent: AppIntent {
    static var title: LocalizedStringResource = "Set Still Sleep Timer"
    static var description = IntentDescription("Set the gentle-fade sleep timer in Still.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Sleep Timer", default: .minutes30)
    var sleepTimer: SleepTimerAppEnum

    static var parameterSummary: some ParameterSummary {
        Summary("Set Still sleep timer to \(\.$sleepTimer)")
    }

    @MainActor func perform() async throws -> some IntentResult {
        AudioModel.shared.setTimer(sleepTimer.minutes)
        return .result()
    }
}

struct StillShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: PlaySoundscapeIntent(),
            phrases: [
                "Play \(\.$soundscape) in \(.applicationName)",
                "Start \(\.$soundscape) in \(.applicationName)"
            ],
            shortTitle: "Play Soundscape",
            systemImageName: "aqi.medium"
        )
        AppShortcut(
            intent: PlayStillIntent(),
            phrases: [
                "Play \(.applicationName)",
                "Start \(.applicationName)"
            ],
            shortTitle: "Play Still",
            systemImageName: "play.fill"
        )
        AppShortcut(
            intent: ToggleStillIntent(),
            phrases: [
                "Toggle \(.applicationName)"
            ],
            shortTitle: "Toggle Still",
            systemImageName: "playpause.fill"
        )
        AppShortcut(
            intent: PauseStillIntent(),
            phrases: [
                "Pause \(.applicationName)",
                "Stop \(.applicationName)"
            ],
            shortTitle: "Pause Still",
            systemImageName: "pause.fill"
        )
    }
}
