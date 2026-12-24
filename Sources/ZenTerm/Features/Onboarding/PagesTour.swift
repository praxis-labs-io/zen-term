// Only a painted page with its final reply can start the countdown. A return visit has no output to wait for.
final class PagesTour {
    private let clock: MainClock
    private let select: (Int) -> Void
    private var index = 0
    private var isReady = false
    var next: Int { (index + 1) % PagesDemo.examples.count }
    private(set) lazy var moves = SampleTour(
        clock: clock, every: { [weak self] in self?.isReady == true ? Motion.Sample.interval : nil },
        advance: { [weak self] in
            guard let self else { return }
            select(next)
        })

    init(clock: MainClock, select: @escaping (Int) -> Void) {
        self.clock = clock
        self.select = select
    }

    func begin(at index: Int) {
        showing(index)
        moves.start(after: nil)
    }

    func showing(_ index: Int) {
        self.index = index
        isReady = false
        moves.restart()
    }

    func progress(_ session: SampleSession, revealed: Bool, returning: Bool = false) {
        guard !isReady, revealed, session.nextDelay == nil else { return }
        isReady = true
        moves.restart(after: returning ? Motion.Sample.interval : Motion.Sample.readingBeat)
    }
}
