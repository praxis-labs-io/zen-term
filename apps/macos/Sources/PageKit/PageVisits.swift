import Foundation
import ZenTermCore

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

    private var log = PageVisitLog(visits: [])
    private var hasEnded = false
    private struct Waiter {
        let matches: (PageVisit) -> Bool
        let continuation: CheckedContinuation<Outcome, Never>
        let timer: Task<Void, Never>
    }

    private var waiters: [UUID: Waiter] = [:]

    public init() {}

    /// Keeps `url` unless it repeats the last one, and answers each matching wait.
    public func record(_ url: URL) {
        let visit = Self.visit(url)
        guard !hasEnded, let kept = pageVisitsRecording(log: log, visit: visit) else { return }
        log = kept
        for (id, waiter) in waiters where waiter.matches(visit) {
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
        let matches: (PageVisit) -> Bool = { pageVisitMatches(visit: $0, text: text, exactPath: exactPath) }
        if let reached = pageVisitFirstMatch(log: log, text: text, exactPath: exactPath).flatMap(Self.url) {
            return .reached(reached)
        }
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

    private static func visit(_ url: URL) -> PageVisit {
        PageVisit(url: url.absoluteString, path: url.path(percentEncoded: true))
    }

    private static func url(_ visit: PageVisit) -> URL? { URL(string: visit.url) }

    private func finish(_ id: UUID, with outcome: Outcome) {
        guard let waiter = waiters.removeValue(forKey: id) else { return }
        waiter.timer.cancel()
        waiter.continuation.resume(returning: outcome)
    }
}
