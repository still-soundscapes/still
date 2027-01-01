import AppIntents
import SwiftUI
import WidgetKit

@main struct StillWidgetsBundle: WidgetBundle {
    var body: some Widget {
        if #available(iOS 18.0, *) {
            StillControlToggle()
        }
    }
}

// iOS 18 Control Center & Lock Screen quick toggle.
@available(iOS 18.0, *)
struct StillControlToggle: ControlWidget {
    // Intentionally kept as a stable constant so user-pinned Control Center and Lock Screen
    // controls survive app updates. WidgetKit scopes `kind` per extension bundle identifier,
    // so builds with a custom STILL_APP_BUNDLE_IDENTIFIER do not collide.
    private static let kind = "com.stevenhay.still.control.toggle"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: ToggleStillIntent()) {
                Label {
                    Text(verbatim: "Still")
                } icon: {
                    Image(systemName: "aqi.medium")
                }
            }
        }
        .displayName(LocalizedStringResource("widget.displayName", defaultValue: "Still"))
        .description("Play or pause your active 3D soundscape.")
    }
}
