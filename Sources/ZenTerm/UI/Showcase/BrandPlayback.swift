import Foundation

struct BrandPlayback {
    enum Entrance { case full, short }

    let entrance: Entrance
    private var resumed: TimeInterval?
    private var elapsed: TimeInterval = 0
    private(set) var settled = false
    private(set) var cancelled = false
    var playing: Bool { resumed != nil }

    init(_ entrance: Entrance) { self.entrance = entrance }

    func age(at now: TimeInterval) -> TimeInterval {
        let active = resumed.map { max(0, now - $0) } ?? 0
        let time = elapsed + active
        return entrance == .short ? time + min(time, Motion.Brand.idle / 2) : time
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
