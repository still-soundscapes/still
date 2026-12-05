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
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.stevenhay.still.control.toggle") {
            ControlWidgetButton(action: ToggleStillIntent()) {
                Label("Still", systemImage: "aqi.medium")
            }
        }
        .displayName("Still")
        .description("Play or pause your active 3D soundscape.")
    }
}
