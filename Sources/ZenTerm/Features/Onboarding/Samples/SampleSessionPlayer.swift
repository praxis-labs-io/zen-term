import AppKit

// Plays the session on screen. It waits while none of its terminals is in sight, and Reduce Motion shows the end at once.
final class SampleSessionPlayer {
    var expansionTarget: (() -> NSView?)? {
        didSet {
            steps.target = { [weak self] in
                guard let self, session.expandsNext else { return nil }
                return expansionTarget?()
            }
        }
    }

    private var expansionHeld = false

    func holdExpansion(_ held: Bool) {
        expansionHeld = held
        steps.hold(.focus, held && session.expandsNext)
    }

    func expand() {
        guard !session.isExpanded else { return }
        while !session.isExpanded && session.nextDelay != nil { session.advance() }
        show()
        steps.start(after: session.nextDelay)
    }

    private var session = SampleSession([])
    private var transcripts: [SampleTranscript] = []
    private var outOfSight: Set<Int> = []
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
        holdExpansion(expansionHeld)
        steps.hold(.hidden, false)
        for (index, transcript) in transcripts.enumerated() {
            transcript.onVisibilityChange = { [weak self] in self?.setInSight($0, at: index) }
        }
        steps.start(after: self.session.nextDelay)
        return transcripts
    }

    func waitForPage(_ waiting: Bool) {
        steps.hold(.page, waiting)
    }

    func follow(_ next: SampleSession) {
        session = next
        steps.start(after: session.nextDelay)
    }

    func stop() {
        steps.cancel()
        waitForPage(false)
        for transcript in transcripts {
            transcript.onVisibilityChange = nil
            transcript.stopBlinking()
        }
        transcripts = []
        outOfSight = []
        onChange = { _ in }
    }

    private func setInSight(_ isInSight: Bool, at index: Int) {
        if isInSight { outOfSight.remove(index) } else { outOfSight.insert(index) }
        let shown = session.isExpanded ? transcripts.indices : transcripts.indices.prefix(1)
        steps.hold(.hidden, !shown.isEmpty && outOfSight.isSuperset(of: shown))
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
        holdExpansion(expansionHeld)
        onChange(session)
    }

    @objc private func motionChanged() {
        steps.refreshMotion()
        if Motion.isReduceMotionEnabled() { finish() }
        for transcript in transcripts { transcript.refreshBlink() }
    }
}
