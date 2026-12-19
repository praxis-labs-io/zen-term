import Foundation

/// The main-frame URLs a page has gone to, oldest first, and the waits for a match.
@MainActor
public final class PageVisits {
    /// How a wait for a URL ended.
    public enum Outcome: Equatable, Sendable {
        case reached(URL)
        case ended
        case timedOut
        case cancelled
    }

    public static let capacity = 100

    public private(set) var urls: [URL] = []
    private var hasEnded = false
    private struct Waiter {
        let matches: (URL) -> Bool
        let continuation: CheckedContinuation<Outcome, Never>
        let timer: Task<Void, Never>
    }

    private var waiters: [UUID: Waiter] = [:]

    public init() {}

    /// Keeps `url` unless it repeats the last one, and answers each matching wait.
    public func record(_ url: URL) {
        guard !hasEnded, urls.last != url else { return }
        urls.append(url)
        if urls.count > Self.capacity { urls.removeFirst(urls.count - Self.capacity) }
        for (id, waiter) in waiters where waiter.matches(url) {
            finish(id, with: .reached(url))
        }
    }

    /// Answers every wait with `ended`, and every later one at once.
    public func end() {
        hasEnded = true
        for id in waiters.keys { finish(id, with: .ended) }
    }

    /// Matches past and new visits by URL substring or by the full percent-encoded path.
    public func wait(containing text: String, exactPath: Bool = false, within seconds: Double) async -> Outcome {
        if Task.isCancelled { return .cancelled }
        let matches: (URL) -> Bool = { url in
            exactPath ? url.path(percentEncoded: true) == text : url.absoluteString.contains(text)
        }
        if let reached = urls.first(where: matches) { return .reached(reached) }
        if hasEnded { return .ended }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { return continuation.resume(returning: .cancelled) }
                let timer = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(seconds))
                    if !Task.isCancelled { self.finish(id, with: .timedOut) }
                }
                waiters[id] = Waiter(matches: matches, continuation: continuation, timer: timer)
            }
        } onCancel: {
            Task { @MainActor in self.finish(id, with: .cancelled) }
        }
    }

    private func finish(_ id: UUID, with outcome: Outcome) {
        guard let waiter = waiters.removeValue(forKey: id) else { return }
        waiter.timer.cancel()
        waiter.continuation.resume(returning: outcome)
    }
}
