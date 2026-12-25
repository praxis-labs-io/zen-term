import AppKit

// Moves an example on its own, one step per interval, until something holds it or it has no next step.
final class SampleTour {
    enum Hold { case interaction, press, focus, hidden, reducedMotion, voiceOver, page }

    var onHold: ((Bool) -> Void)?
    var target: (() -> NSView?)?
    var pressesTarget: (() -> Bool)?
    private weak var pressed: IconButton?
    private var cancelPress: MainClock.Cancel?
    private var cancelCue: MainClock.Cancel?
    private weak var ring: CALayer?
    private let clock: MainClock
    private let resumeInterval: TimeInterval
    private let interval: () -> TimeInterval?
    private let advance: () -> Void
    private var holds: Set<Hold> = []
    private var isRunning = false
    private var cancelNext: MainClock.Cancel?
    private var cancelIdle: MainClock.Cancel?
    private var earliestMove = Date.distantPast
    private(set) var usesKeyboard = true

    func focusChanged(_ focused: Bool) {
        hold(.focus, usesKeyboard && focused)
    }

    func inputMode(keyboard: Bool, focused: Bool) {
        usesKeyboard = keyboard
        focusChanged(focused)
    }

    func interact() {
        guard isRunning, !holds.contains(.reducedMotion) else { return }
        cancelIdle?()
        earliestMove = clock.now + (Motion.Sample.readingBeat + resumeInterval)
        hold(.interaction, true)
        cancelIdle = clock.schedule(after: Motion.Sample.readingBeat) { [weak self] in
            self?.cancelIdle = nil
            self?.hold(.interaction, false)
        }
    }

    init(
        clock: MainClock, resumeInterval: TimeInterval = Motion.Sample.interval,
        every interval: @escaping () -> TimeInterval? = { Motion.Sample.interval },
        advance: @escaping () -> Void
    ) {
        self.clock = clock
        self.resumeInterval = resumeInterval
        self.interval = interval
        self.advance = advance
    }

    func start(after delay: TimeInterval?) {
        isRunning = true
        refreshMotion()
        schedule(after: delay)
    }

    func hold(_ reason: Hold, _ held: Bool) {
        let wasHeld = !holds.isEmpty
        if held { holds.insert(reason) } else { holds.remove(reason) }
        if wasHeld != !holds.isEmpty {
            onHold?(!holds.isEmpty)
            schedule(after: interval())
        }
    }

    func refreshMotion() {
        let reduced = Motion.isReduceMotionEnabled()
        hold(.reducedMotion, reduced)
        if reduced, let cancelIdle {
            cancelIdle()
            self.cancelIdle = nil
            hold(.interaction, false)
        }
    }

    // The person's own move gets a full interval before the next one.
    func restart(after delay: TimeInterval? = nil) { schedule(after: delay ?? interval()) }

    func cancel() {
        isRunning = false
        cancelIdle?()
        cancelIdle = nil
        clearCue()
        cancelNext?()
        cancelNext = nil
    }

    private func clearCue() {
        release()
        cancelCue?()
        cancelCue = nil
        ring?.removeFromSuperlayer()
    }

    private func release() {
        cancelPress?()
        cancelPress = nil
        pressed?.isActive = false
        pressed = nil
    }

    private func schedule(after delay: TimeInterval?) {
        clearCue()
        cancelNext?()
        cancelNext = nil
        guard isRunning, holds.isEmpty, let requested = delay else { return }
        let delay = max(requested, earliestMove.timeIntervalSince(clock.now))
        if target != nil, delay >= Motion.Sample.cue {
            cancelCue = clock.schedule(after: max(0, delay - Motion.Sample.cue)) { [weak self] in
                guard let self, let view = target?() else { return }
                let press = pressesTarget?() == true
                ring = Motion.Sample.signal(view)
                if press, let button = view as? IconButton {
                    cancelPress = clock.schedule(after: Motion.Sample.cue - Motion.Sample.pressDuration) {
                        [weak self, weak button] in
                        self?.pressed = button
                        button?.isActive = true
                    }
                }
            }
        }
        cancelNext = clock.schedule(after: delay) { [weak self] in
            guard let self else { return }
            // A completed cue fades over the first frames of the move. Cancelling it earlier removes it.
            ring = nil
            release()
            advance()
            schedule(after: interval())
        }
    }
}
