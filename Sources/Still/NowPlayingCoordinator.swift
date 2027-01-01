import Foundation
import MediaPlayer

// Owns MPNowPlayingInfoCenter updates, MPRemoteCommandCenter targets, and async scene artwork caching.
@MainActor final class NowPlayingCoordinator {
    private final class CommandHandles: @unchecked Sendable {
        var targets: [(MPRemoteCommand, Any)] = []

        func removeAll() {
            for (command, target) in targets {
                command.removeTarget(target)
            }
            targets.removeAll()
        }
    }

    private let commands = CommandHandles()
    private var lastPublished: (title: String, playing: Bool, hasArtwork: Bool)?
    private var artworkCache: [SoundScene: MPMediaItemArtwork] = [:]
    private var artworkTask: Task<Void, Never>?
    private(set) var hasClaimed = false

    var artworkProvider: ((SoundScene) -> MPMediaItemArtwork?)? {
        didSet { artworkCache.removeAll() }
    }

    deinit {
        let box = commands
        if Thread.isMainThread {
            box.removeAll()
        } else {
            DispatchQueue.main.async {
                box.removeAll()
            }
        }
    }

    func claim() {
        hasClaimed = true
    }

    func cancelArtwork() {
        artworkTask?.cancel()
        artworkTask = nil
    }

    func configureRemoteCommands(
        onPlay: @escaping @MainActor () -> Void,
        onPause: @escaping @MainActor () -> Void,
        onToggle: @escaping @MainActor () -> Void
    ) {
        let center = MPRemoteCommandCenter.shared()
        let playTarget = center.playCommand.addTarget { _ in
            Task { @MainActor in onPlay() }
            return .success
        }
        let pauseTarget = center.pauseCommand.addTarget { _ in
            Task { @MainActor in onPause() }
            return .success
        }
        let toggleTarget = center.togglePlayPauseCommand.addTarget { _ in
            Task { @MainActor in onToggle() }
            return .success
        }
        commands.targets = [
            (center.playCommand, playTarget),
            (center.pauseCommand, pauseTarget),
            (center.togglePlayPauseCommand, toggleTarget)
        ]
        center.nextTrackCommand.isEnabled = false
        center.previousTrackCommand.isEnabled = false
    }

    func update(
        scene: SoundScene,
        title: String,
        subtitle: String,
        playing: Bool,
        allowArtwork: Bool,
        isCurrent: @escaping @MainActor () -> Bool
    ) {
        guard hasClaimed else { return }
        let cachedArtwork = allowArtwork ? artworkCache[scene] : nil
        let hasArtwork = cachedArtwork != nil
        if let last = lastPublished,
           last.title == title && last.playing == playing && last.hasArtwork == hasArtwork {
            return
        }
        publish(title: title, subtitle: subtitle, playing: playing, artwork: cachedArtwork)

        if allowArtwork && cachedArtwork == nil && artworkProvider != nil {
            artworkTask?.cancel()
            artworkTask = Task { @MainActor [weak self] in
                await Task.yield()
                guard !Task.isCancelled, let self, isCurrent(),
                      let artwork = self.artworkProvider?(scene) else { return }
                self.artworkCache[scene] = artwork
                guard !Task.isCancelled, isCurrent() else { return }
                self.publish(title: title, subtitle: subtitle, playing: playing, artwork: artwork)
            }
        } else {
            cancelArtwork()
        }
    }

    private func publish(title: String, subtitle: String, playing: Bool, artwork: MPMediaItemArtwork?) {
        lastPublished = (title, playing, artwork != nil)
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: "Still · \(subtitle)",
            MPNowPlayingInfoPropertyIsLiveStream: true,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0
        ]
        if let artwork {
            info[MPMediaItemPropertyArtwork] = artwork
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        #if os(macOS)
        MPNowPlayingInfoCenter.default().playbackState = playing ? .playing : .paused
        #endif
    }
}
