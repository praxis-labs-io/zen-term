// Only a painted page with its final reply can start the countdown. A return visit has no output to wait for.
final class PagesTour {
    private static let readingBeat = 1.9
    private static let interval = 3.8
    private let clock: MainClock
    private let select: (Int) -> Void
    private var index = 0
    private var wasSettled = false
    private var isReady = false
    var next: Int { (index + 1) % PagesDemo.examples.count }
    private(set) lazy var moves = SampleTour(
        clock: clock, resumeInterval: Self.interval,
        every: { [weak self] in self?.isReady == true ? Self.interval : nil },
        advance: { [weak self] in
            guard let self else { return }
            select(next)
        })

    init(clock: MainClock, select: @escaping (Int) -> Void) {
        self.clock = clock
        self.select = select
        moves.start(after: nil)
    }

    func showing(_ index: Int, session: SampleSession) {
        wasSettled = session.nextDelay == nil
        self.index = index
        isReady = false
        moves.restart()
    }

    func progress(_ session: SampleSession, revealed: Bool) {
        guard !isReady, revealed, session.nextDelay == nil else { return }
        isReady = true
        moves.restart(after: wasSettled ? Self.interval : Self.readingBeat)
    }
}
