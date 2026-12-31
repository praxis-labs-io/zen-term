import Foundation

struct BrandPlayback {
    private var resumed: TimeInterval?
    private var elapsed: TimeInterval = 0
    private(set) var settled = false
    private(set) var cancelled = false
    var playing: Bool { resumed != nil }

    func age(at now: TimeInterval) -> TimeInterval {
        let active = resumed.map { max(0, now - $0) } ?? 0
        return elapsed + active
    }

    mutating func update(visible: Bool, reduced: Bool, at now: TimeInterval) {
        guard !cancelled else { return }
        settled = settled || reduced
        if visible && !settled {
            if resumed == nil { resumed = now }
        } else if let start = resumed {
            elapsed += max(0, now - start)
            resumed = nil
        }
    }

    mutating func cancel(at now: TimeInterval) {
        update(visible: false, reduced: false, at: now)
        cancelled = true
    }
}
