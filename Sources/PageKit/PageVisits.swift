import Foundation

/// The main-frame URLs a page has gone to, oldest first, and the waits for one that contains some text.
@MainActor
public final class PageVisits {
    /// How a wait for a URL ended.
    public enum Outcome: Equatable, Sendable {
        case reached(URL)
        case ended
        case timedOut
    }

    public static let capacity = 100

    public private(set) var urls: [URL] = []
    private var hasEnded = false
    private var waiters: [UUID: (text: String, resume: (Outcome) -> Void)] = [:]

    public init() {}

    /// Keeps `url` unless it repeats the last one, and answers each wait whose text it contains.
    public func record(_ url: URL) {
        guard !hasEnded, urls.last != url else { return }
        urls.append(url)
        if urls.count > Self.capacity { urls.removeFirst(urls.count - Self.capacity) }
        for (id, waiter) in waiters where url.absoluteString.contains(waiter.text) {
            waiters.removeValue(forKey: id)
            waiter.resume(.reached(url))
        }
    }

    /// Answers every wait with `ended`, and every later one at once.
    public func end() {
        hasEnded = true
        let ended = waiters.values
        waiters.removeAll()
        for waiter in ended { waiter.resume(.ended) }
    }

    /// The first URL kept that contains `text`, else the first one gone to within `seconds`.
    public func wait(containing text: String, within seconds: Double) async -> Outcome {
        if let reached = urls.first(where: { $0.absoluteString.contains(text) }) { return .reached(reached) }
        if hasEnded { return .ended }
        return await withCheckedContinuation { (continuation: CheckedContinuation<Outcome, Never>) in
            let id = UUID()
            waiters[id] = (text, { continuation.resume(returning: $0) })
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(seconds))
                self.waiters.removeValue(forKey: id)?.resume(.timedOut)
            }
        }
    }
}
