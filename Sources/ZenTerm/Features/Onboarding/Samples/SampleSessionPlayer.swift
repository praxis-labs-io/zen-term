import AppKit

// Plays the session on screen. It waits while its window is hidden, and Reduce Motion shows the end at once.
final class SampleSessionPlayer {
    private var session = SampleSession([])
    private var transcripts: [SampleTranscript] = []
    private var onChange: (SampleSession) -> Void = { _ in }
    private lazy var steps = SampleTour(
        clock: clock, every: { [weak self] in self?.session.nextDelay }, advance: { [weak self] in self?.advance() })
    private let clock: MainClock

    init(clock: MainClock, center: NotificationCenter = .default) {
        self.clock = clock
        center.addObserver(self, selector: #selector(motionChanged), name: .configDidChange, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(motionChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    // Replaces whatever was playing. Returns a transcript per terminal, the first with the keyboard, and reports each
    // step for the fixture to keep.
    func play(_ session: SampleSession, onChange: @escaping (SampleSession) -> Void) -> [SampleTranscript] {
        stop()
        self.session = session
        self.onChange = onChange
        if Motion.isReduceMotionEnabled() { finish() }
        transcripts = self.session.terminals.enumerated().map { index, terminal in
            SampleTranscript(terminal, isFocused: index == 0)
        }
        steps.hold(.hidden, false)
        transcripts.first?.onVisibilityChange = { [weak self] isVisible in self?.steps.hold(.hidden, !isVisible) }
        steps.start(after: self.session.nextDelay)
        return transcripts
    }

    func stop() {
        steps.cancel()
        for transcript in transcripts {
            transcript.onVisibilityChange = nil
            transcript.stopBlinking()
        }
        transcripts = []
        onChange = { _ in }
    }

    private func advance() {
        session.advance()
        show()
    }

    private func finish() {
        session.finish()
        show()
    }

    // Every cursor starts its blink over together, so no two are ever lit in step.
    private func show() {
        for (transcript, terminal) in zip(transcripts, session.terminals) {
            transcript.terminal = terminal
            transcript.refreshBlink()
        }
        onChange(session)
    }

    @objc private func motionChanged() {
        steps.refreshMotion()
        if Motion.isReduceMotionEnabled() { finish() }
        for transcript in transcripts { transcript.refreshBlink() }
    }
}
