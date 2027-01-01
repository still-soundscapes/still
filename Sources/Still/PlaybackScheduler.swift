import Foundation

// Owns battery-aware countdown (1 Hz foreground / one-shot background) and
// spatial motion (15 Hz foreground / 6 Hz background) timers.
@MainActor final class PlaybackScheduler {
    private final class TimerBox: @unchecked Sendable {
        var movementTimer: Timer?
        var countdownTimer: Timer?

        func invalidateAll() {
            movementTimer?.invalidate()
            movementTimer = nil
            countdownTimer?.invalidate()
            countdownTimer = nil
        }
    }

    private let timers = TimerBox()
    private var lastMovementTick: TimeInterval?
    private(set) var countdownMode = 0 // 0 = off, 1 = foreground 1 Hz, 2 = background one-shot
    private(set) var oneShotDelay: TimeInterval?
    private(set) var movementInterval: TimeInterval = 0

    var hasCountdownTimer: Bool { timers.countdownTimer != nil }

    deinit {
        let box = timers
        if Thread.isMainThread {
            box.invalidateAll()
        } else {
            DispatchQueue.main.async {
                box.invalidateAll()
            }
        }
    }

    func resetCountdown() {
        timers.countdownTimer?.invalidate()
        timers.countdownTimer = nil
        oneShotDelay = nil
        countdownMode = 0
    }

    func sync(
        playing: Bool,
        timersDisabled: Bool,
        hasTimer: Bool,
        isBackgrounded: Bool,
        shouldAnimate: Bool,
        refreshRemaining: () -> Double,
        isExpired: () -> Bool,
        onPoll: @escaping @MainActor () -> Void,
        onOneShotFired: @escaping @MainActor () -> Void,
        onMotionTick: @escaping @MainActor (Double) -> Void
    ) -> Bool {
        let desiredCountdownMode: Int
        if !playing || timersDisabled || !hasTimer {
            desiredCountdownMode = 0
        } else {
            desiredCountdownMode = isBackgrounded ? 2 : 1
        }

        if desiredCountdownMode != countdownMode {
            resetCountdown()
            countdownMode = desiredCountdownMode
            if desiredCountdownMode == 1 {
                let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
                    MainActor.assumeIsolated { onPoll() }
                }
                timer.tolerance = 0.25
                timers.countdownTimer = timer
            } else if desiredCountdownMode == 2 {
                let remaining = refreshRemaining()
                if isExpired() {
                    resetCountdown()
                    return true
                }
                // Single one-shot wakeup near sleep-timer expiry instead of polling all night.
                let fireIn = max(2.0, remaining + 1.0)
                oneShotDelay = fireIn
                let timer = Timer.scheduledTimer(withTimeInterval: fireIn, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.resetCountdown()
                        onOneShotFired()
                    }
                }
                timer.tolerance = 2.0
                timers.countdownTimer = timer
            }
        }

        let desiredMovementInterval: TimeInterval = (playing && !timersDisabled && shouldAnimate)
            ? (isBackgrounded ? (1.0 / 6.0) : (1.0 / 15.0))
            : 0
        if desiredMovementInterval != movementInterval {
            timers.movementTimer?.invalidate()
            timers.movementTimer = nil
            movementInterval = desiredMovementInterval
            lastMovementTick = nil
            if desiredMovementInterval > 0 {
                let timer = Timer.scheduledTimer(withTimeInterval: desiredMovementInterval, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        let now = ProcessInfo.processInfo.systemUptime
                        // Cap motion catch-up after UI stalls while supporting low-power 6 Hz background steps.
                        let elapsed = self.lastMovementTick.map { min(0.25, max(0, now - $0)) } ?? self.movementInterval
                        self.lastMovementTick = now
                        onMotionTick(elapsed)
                    }
                }
                timer.tolerance = desiredMovementInterval * 0.25
                timers.movementTimer = timer
            }
        }
        return false
    }
}
