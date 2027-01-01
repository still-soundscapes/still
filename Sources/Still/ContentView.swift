import SwiftUI
#if os(iOS)
import AVKit
import UIKit
#endif

struct ContentView: View {
    @EnvironmentObject var model: AudioModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var badgeSize: CGFloat = 32
    @State private var playTapFeedbackCount = 0

    private var surface: AppSurface { AppSurface.forScheme(colorScheme, contrast: contrast) }
    private var palette: ScenePalette { model.preferences.scene.palette(for: colorScheme, contrast: contrast) }

    var body: some View {
        GeometryReader { geo in
            let isWide = geo.size.width >= 740 && !textSize.isAccessibilitySize
            let compactHeroHeight: CGFloat = textSize.isAccessibilitySize ? 200 : (isWide ? min(260, max(196, geo.size.height * 0.24)) : min(156, max(124, geo.size.height * 0.19)))
            ScrollView {
                VStack(alignment: .leading, spacing: isWide ? 18 : 10) {
                    header
                    if isWide {
                        HStack(alignment: .top, spacing: 20) {
                            VStack(spacing: 14) {
                                heroStage(artHeight: compactHeroHeight)
                                tuningPanel
                            }
                            .frame(maxWidth: .infinity)

                            sceneList
                                .frame(width: min(340, max(280, geo.size.width * 0.36)))
                        }
                    } else {
                        heroStage(artHeight: compactHeroHeight)
                        tuningPanel
                        sceneList
                    }
                    footer
                }
                .padding(.horizontal, isWide ? 28 : 16)
                .padding(.vertical, isWide ? 24 : 8)
                .frame(maxWidth: isWide ? 920 : 500)
                .frame(maxWidth: .infinity, minHeight: isWide ? geo.size.height : 0, alignment: isWide ? .center : .top)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(surface.canvas.ignoresSafeArea())
        .foregroundStyle(surface.ink)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.26), value: model.preferences.scene)
        .sensoryFeedback(.impact(weight: .light), trigger: playTapFeedbackCount)
        .sensoryFeedback(.selection, trigger: model.preferences.scene)
        .alert(
            model.errorTitle,
            isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })
        ) {
            Button("OK") { model.error = nil }
        } message: {
            Text(model.error ?? "")
        }
    }

    // MARK: - Header

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(verbatim: "still")
                    .font(.system(.title, design: .serif).weight(.medium))
                    .tracking(-0.4)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                Text("Some space for yourself.")
                    .font(.caption)
                    .foregroundStyle(surface.secondaryInk)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: "still")
                    .font(.system(.title, design: .serif).weight(.medium))
                    .tracking(-0.4)
                    .accessibilityAddTraits(.isHeader)
                Text("Some space for yourself.")
                    .font(.caption)
                    .foregroundStyle(surface.secondaryInk)
            }
        }
    }

    // MARK: - Focal Hero Stage (Scene Artwork + Playback Dock)

    private func heroStage(artHeight: CGFloat) -> some View {
        let liftTitle = model.preferences.scene != .veil && model.preferences.scene != .cabin
        return VStack(spacing: 0) {
            VStack(spacing: 4) {
                Text(model.title)
                    .font(.system(.largeTitle, design: .serif).weight(.medium))
                    .tracking(-0.4)
                Text(model.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(palette.heroSubtleInk)
            }
            .foregroundStyle(palette.heroInk)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .background {
                EllipticalGradient(
                    stops: [
                        .init(color: palette.heroTop.opacity(contrast == .increased ? 0.90 : 0.72), location: 0.0),
                        .init(color: palette.heroTop.opacity(contrast == .increased ? 0.65 : 0.42), location: 0.50),
                        .init(color: palette.heroTop.opacity(0.0), location: 1.0)
                    ],
                    center: .center,
                    startRadiusFraction: 0.0,
                    endRadiusFraction: 0.50
                )
                .padding(.horizontal, -44)
                .padding(.vertical, -28)
                .allowsHitTesting(false)
            }
            .padding(.bottom, liftTitle ? 18 : 0)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .frame(maxWidth: .infinity, minHeight: artHeight)
            .background {
                SceneHeroArtwork(
                    scene: model.preferences.scene,
                    controls: model.preferences.activeControls,
                    playing: model.playing,
                    telemetryProvider: { model.visualTelemetry() }
                )
            }
            .clipped()

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    playButton
                    #if os(iOS)
                    AirPlayRouteButton(tint: surface.secondaryInk, activeTint: palette.accent)
                        .frame(width: 44, height: 44)
                        .background(surface.selectedRow, in: Circle())
                    #endif
                    Spacer(minLength: 8)
                    playbackStatus(alignment: .trailing)
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        playButton
                        #if os(iOS)
                        AirPlayRouteButton(tint: surface.secondaryInk, activeTint: palette.accent)
                            .frame(width: 44, height: 44)
                            .background(surface.selectedRow, in: Circle())
                        #endif
                    }
                    playbackStatus(alignment: .leading)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(surface.card)
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(surface.divider, lineWidth: 1)
        )
    }

    private var playButton: some View {
        Button {
            playTapFeedbackCount += 1
            model.toggle()
        } label: {
            Label(model.playing ? String(localized: "Pause") : String(localized: "Play"), systemImage: model.playing ? "pause.fill" : "play.fill")
                .font(.body.weight(.semibold))
                .foregroundStyle(palette.accentInk)
                .padding(.horizontal, 22)
                .frame(minHeight: 44)
                .background(palette.accent, in: Capsule())
        }
        .buttonStyle(QuietPressStyle(scale: 0.97))
        .accessibilityLabel(model.playing ? String(localized: "Pause \(model.title)") : String(localized: "Play \(model.title)"))
        .keyboardShortcut(.space, modifiers: [])
    }

    private func playbackStatus(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 3) {
            HStack(spacing: 6) {
                if model.playing {
                    Circle()
                        .fill(palette.accent)
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                }
                Text(model.playing ? String(localized: "Playing") : String(localized: "Ready when you are"))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(surface.ink)
            }
            if model.playing && model.highVolumeCushionActive {
                Button { model.releaseVolumeCushion() } label: {
                    Text("Started softly · volume is high")
                        .font(.caption)
                        .foregroundStyle(palette.accent)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Adjust volume with your device buttons, or tap to play at normal level.")
            }
            if model.preferences.timer > 0 {
                Text(model.countdown)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(surface.secondaryInk)
            }
        }
    }

    // MARK: - Live Scene Tuning & Sleep Timer

    private var tuningPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            sceneSlider(
                descriptor: model.preferences.scene.primaryControl,
                value: Binding(
                    get: { model.preferences.activeControls.primary },
                    set: { model.preferences.activeControls.primary = $0 }
                )
            )
            sceneSlider(
                descriptor: model.preferences.scene.secondaryControl,
                value: Binding(
                    get: { model.preferences.activeControls.secondary },
                    set: { model.preferences.activeControls.secondary = $0 }
                )
            )
            sceneSlider(
                descriptor: model.preferences.scene.tertiaryControl,
                value: Binding(
                    get: { model.preferences.activeControls.tertiary },
                    set: { model.preferences.activeControls.tertiary = $0 }
                )
            )

            Divider().overlay(surface.divider)

            if model.supportsHeadTracking {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        timerMenu(showIcon: true, compact: true)
                        Spacer(minLength: 6)
                        HStack(spacing: 8) {
                            Label("Head tracking", systemImage: "headphones")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(surface.secondaryInk)
                            headTrackingToggle
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label("Sleep timer", systemImage: "moon")
                                .font(.subheadline.weight(.medium))
                            Spacer(minLength: 12)
                            timerMenu(showIcon: false, compact: false)
                        }
                        HStack {
                            Label("Head tracking", systemImage: "headphones")
                                .font(.subheadline.weight(.medium))
                            Spacer(minLength: 12)
                            headTrackingToggle
                        }
                    }
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        Label("Sleep timer", systemImage: "moon")
                            .font(.subheadline.weight(.medium))
                        Spacer(minLength: 16)
                        timerMenu(showIcon: false, compact: false)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Sleep timer", systemImage: "moon")
                            .font(.subheadline.weight(.medium))
                        timerMenu(showIcon: false, compact: false)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(surface.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(surface.divider, lineWidth: 1)
        )
    }

    private func sceneSlider(descriptor: ControlDescriptor, value: Binding<Double>) -> some View {
        let rangeSubtitle = descriptor.detentLabels.isEmpty
            ? "\(descriptor.lowLabel) · \(descriptor.highLabel)"
            : descriptor.detentLabels.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 2) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    Text(descriptor.label)
                        .font(.subheadline.weight(.medium))
                    Spacer(minLength: 12)
                    Text(rangeSubtitle)
                        .font(.caption)
                        .foregroundStyle(surface.secondaryInk)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(descriptor.label)
                        .font(.subheadline.weight(.medium))
                    Text(rangeSubtitle)
                        .font(.caption)
                        .foregroundStyle(surface.secondaryInk)
                }
            }
            .accessibilityHidden(true)

            TintedSlider(
                value: value,
                accent: palette.accent,
                track: surface.sliderTrack,
                label: descriptor.label,
                hint: descriptor.accessibilityHint,
                detents: descriptor.detents
            )
        }
    }

    private func timerMenu(showIcon: Bool, compact: Bool) -> some View {
        Menu {
            ForEach(ScenePreferences.timers, id: \.self) { minutes in
                Button {
                    model.setTimer(minutes)
                } label: {
                    if model.preferences.timer == minutes {
                        Label(timerLabel(for: minutes), systemImage: "checkmark")
                    } else {
                        Text(timerLabel(for: minutes))
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                if showIcon {
                    Image(systemName: "moon")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.accent)
                }
                Text(compact ? compactTimerLabel(for: model.preferences.timer) : timerLabel(for: model.preferences.timer))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(surface.ink)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)
            }
            .padding(.horizontal, compact ? 10 : 12)
            .padding(.vertical, 8)
            .frame(minHeight: 44)
            .background(surface.selectedRow, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(QuietPressStyle(scale: 0.98))
        .accessibilityLabel("Sleep timer")
        .accessibilityValue(timerLabel(for: model.preferences.timer))
    }

    private func compactTimerLabel(for minutes: Int) -> String {
        if minutes == 0 { return String(localized: "No timer") }
        if minutes < 60 { return String(localized: "\(minutes) min") }
        return String(localized: "\(minutes / 60) hr")
    }

    private var headTrackingToggle: some View {
        Toggle(
            "Head tracking",
            isOn: Binding(
                get: { model.preferences.headTracking },
                set: { model.preferences.headTracking = $0 }
            )
        )
        .labelsHidden()
        .toggleStyle(.switch)
        .tint(palette.accent)
        .frame(minHeight: 44)
        .accessibilityLabel("Head tracking")
        .accessibilityHint("Keeps the 3D soundscape anchored in space as you turn your head. Turn off when lying down.")
    }

    private func timerLabel(for minutes: Int) -> String {
        if minutes == 0 { return String(localized: "Keep playing") }
        if minutes < 60 { return String(localized: "\(minutes) minutes") }
        let hours = minutes / 60
        if hours == 1 { return String(localized: "1 hour") }
        return String(localized: "\(hours) hours")
    }

    // MARK: - Categorized Native Inset Scene List (8 Signed-Off Soundscapes)

    private var sceneList: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(SoundSceneCategory.allCases) { category in
                let scenes = category.scenes
                VStack(alignment: .leading, spacing: 5) {
                    Text(category.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(surface.secondaryInk)
                        .padding(.horizontal, 6)
                        .accessibilityAddTraits(.isHeader)

                    VStack(spacing: 0) {
                        ForEach(Array(scenes.enumerated()), id: \.element.id) { index, scene in
                            sceneRow(scene)
                            if index < scenes.count - 1 {
                                let touchesSelection = scene == model.preferences.scene || scenes[index + 1] == model.preferences.scene
                                if !touchesSelection {
                                    Divider()
                                        .overlay(surface.divider)
                                        .padding(.leading, 62)
                                }
                            }
                        }
                    }
                    .background(surface.card)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(surface.divider, lineWidth: 1)
                    )
                }
            }
        }
    }

    private func sceneRow(_ scene: SoundScene) -> some View {
        let selected = model.preferences.scene == scene
        let itemPalette = scene.palette(for: colorScheme, contrast: contrast)
        return Button {
            model.preferences.scene = scene
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(selected ? itemPalette.accent : itemPalette.badgeBackground)
                        .frame(width: badgeSize, height: badgeSize)
                    Image(systemName: scene.icon)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(selected ? itemPalette.accentInk : itemPalette.accent)
                }
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(scene.name)
                        .font(.body.weight(selected ? .semibold : .medium))
                        .foregroundStyle(surface.ink)
                    Text(scene.detail)
                        .font(.caption)
                        .foregroundStyle(surface.secondaryInk)
                }

                Spacer(minLength: 8)

                if selected {
                    Image(systemName: "checkmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(itemPalette.accent)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .background(selected ? surface.selectedRow : Color.clear, in: Rectangle())
            .contentShape(Rectangle())
        }
        .buttonStyle(QuietPressStyle(scale: 1.0, hoverColor: surface.selectedRow.opacity(0.55)))
        .accessibilityLabel(Text(verbatim: "\(scene.name), \(scene.detail)"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: - Quiet Contextual Hint (Only on Built-In Phone Speakers)

    @ViewBuilder private var footer: some View {
        if model.isBuiltInSpeaker {
            Text("Best with headphones.")
                .font(.caption)
                .foregroundStyle(surface.secondaryInk)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 2)
        }
    }
}

// MARK: - Scene-Tinted Tactile Slider (Consistent on iOS & macOS, 44pt Touch Target)

private struct TintedSlider: View {
    @Binding var value: Double
    let accent: Color
    let track: Color
    let label: String
    let hint: String
    var detents: [Double] = []

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var dragging = false
    @State private var activeDetentIndex: Int?

    private let thumbDiameter: CGFloat = 20

    private func snapped(_ raw: Double) -> Double {
        let clamped = min(1, max(0, raw))
        guard !detents.isEmpty else { return clamped }
        for (idx, d) in detents.enumerated() {
            if abs(clamped - d) <= 0.045 {
                if activeDetentIndex != idx { activeDetentIndex = idx }
                return d
            }
        }
        if activeDetentIndex != nil { activeDetentIndex = nil }
        return clamped
    }

    var body: some View {
        GeometryReader { geo in
            let usableWidth = max(1, geo.size.width - thumbDiameter)
            let clamped = min(1, max(0, value))
            let knobCenterX = thumbDiameter * 0.5 + usableWidth * clamped

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(track)
                    .frame(height: 5)

                Capsule()
                    .fill(accent)
                    .frame(width: max(5, knobCenterX), height: 5)

                if !detents.isEmpty {
                    ForEach(Array(detents.enumerated()), id: \.offset) { _, d in
                        Circle()
                            .fill(abs(clamped - d) < 0.01 ? accent : track)
                            .frame(width: 5, height: 5)
                            .offset(x: thumbDiameter * 0.5 + usableWidth * d - 2.5, y: 9)
                    }
                }

                Circle()
                    .fill(Color.white)
                    .overlay(
                        Circle()
                            .stroke(
                                accent.opacity(dragging ? 0.95 : (contrast == .increased ? 0.95 : 0.75)),
                                lineWidth: dragging || contrast == .increased ? 2 : 1.5
                            )
                    )
                    .shadow(color: Color.black.opacity(0.16), radius: dragging ? 3 : 2, y: 1)
                    .frame(width: thumbDiameter, height: thumbDiameter)
                    .scaleEffect((!reduceMotion && dragging) ? 1.08 : 1.0)
                    .offset(x: knobCenterX - thumbDiameter * 0.5)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: dragging)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            #if os(iOS)
            .overlay {
                HorizontalSliderGestureOverlay(
                    thumbDiameter: thumbDiameter,
                    onValueChanged: { value = snapped($0) },
                    onDraggingChanged: { isDragging in
                        if dragging != isDragging { dragging = isDragging }
                    }
                )
            }
            #else
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        dragging = true
                        let normalized = (drag.location.x - thumbDiameter * 0.5) / usableWidth
                        value = snapped(normalized)
                    }
                    .onEnded { _ in
                        dragging = false
                    }
            )
            #endif
        }
        .frame(height: 44)
        .sensoryFeedback(.selection, trigger: activeDetentIndex)
        .accessibilityRepresentation {
            Slider(value: $value, in: 0...1)
                .accessibilityLabel(label)
                .accessibilityHint(hint)
                .accessibilityValue(String(localized: "\(Int((min(1, max(0, value)) * 100).rounded())) percent"))
        }
    }
}

// MARK: - Subtle Tactile Press & Hover Button Style

private struct QuietPressStyle: ButtonStyle {
    let scale: CGFloat
    var hoverColor: Color = .clear

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(hovering ? hoverColor : Color.clear)
            .opacity(configuration.isPressed ? 0.84 : 1.0)
            .scaleEffect((!reduceMotion && configuration.isPressed) ? scale : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
            .onHover { hovering = $0 }
    }
}

#if os(iOS)
// Horizontal-dominant pan + tap recognizer overlay so vertical drags inside ScrollView
// scroll naturally while horizontal drags adjust the slider without vertical scroll jitter.
private struct HorizontalSliderGestureOverlay: UIViewRepresentable {
    let thumbDiameter: CGFloat
    let onValueChanged: (Double) -> Void
    let onDraggingChanged: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            thumbDiameter: thumbDiameter,
            onValueChanged: onValueChanged,
            onDraggingChanged: onDraggingChanged
        )
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.delegate = context.coordinator
        pan.maximumNumberOfTouches = 1
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.thumbDiameter = thumbDiameter
        context.coordinator.onValueChanged = onValueChanged
        context.coordinator.onDraggingChanged = onDraggingChanged
    }

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var thumbDiameter: CGFloat
        var onValueChanged: (Double) -> Void
        var onDraggingChanged: (Bool) -> Void

        init(
            thumbDiameter: CGFloat,
            onValueChanged: @escaping (Double) -> Void,
            onDraggingChanged: @escaping (Bool) -> Void
        ) {
            self.thumbDiameter = thumbDiameter
            self.onValueChanged = onValueChanged
            self.onDraggingChanged = onDraggingChanged
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer, let view = pan.view else {
                return true
            }
            let velocity = pan.velocity(in: view)
            if abs(velocity.x) > 0.01 || abs(velocity.y) > 0.01 {
                return abs(velocity.x) >= abs(velocity.y)
            }
            let translation = pan.translation(in: view)
            return abs(translation.x) >= abs(translation.y)
        }

        @objc func handlePan(_ recognizer: UIPanGestureRecognizer) {
            guard let view = recognizer.view else { return }
            switch recognizer.state {
            case .began, .changed:
                onDraggingChanged(true)
                updateValue(at: recognizer.location(in: view).x, in: view)
            case .ended:
                updateValue(at: recognizer.location(in: view).x, in: view)
                onDraggingChanged(false)
            case .cancelled, .failed:
                onDraggingChanged(false)
            default:
                break
            }
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended, let view = recognizer.view else { return }
            updateValue(at: recognizer.location(in: view).x, in: view)
        }

        private func updateValue(at x: CGFloat, in view: UIView) {
            let usableWidth = max(1, view.bounds.width - thumbDiameter)
            let normalized = (x - thumbDiameter * 0.5) / usableWidth
            onValueChanged(min(1, max(0, Double(normalized))))
        }
    }
}

// Native AirPlay 2 route picker for throwing Still onto a bedroom HomePod or AirPlay speaker.
private struct AirPlayRouteButton: UIViewRepresentable {
    let tint: Color
    let activeTint: Color

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false
        picker.tintColor = UIColor(tint)
        picker.activeTintColor = UIColor(activeTint)
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = UIColor(tint)
        uiView.activeTintColor = UIColor(activeTint)
    }
}
#endif
