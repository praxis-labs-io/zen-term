import AppLog
import Foundation

// Writes the layout to zen-server a moment after it settles, one write at a time, and once more on quit.
final class LayoutRecorder {
    nonisolated static let settleDelay: TimeInterval = 1
    // A stream of changes that never settles still gets written this often.
    nonisolated static let longestWait: TimeInterval = 5

    private let capture: () -> LayoutDocument
    private let save: (Data) async throws -> Void
    private let delay: TimeInterval
    private let longestWait: TimeInterval
    private var written: LayoutDocument?
    private var settling: Task<Void, Never>?
    private var unsettledSince: Date?
    private var writing: Task<Void, Never>?
    private var isFinished = false
    // A newer app wrote the stored document, and writing this app's layout over it would erase that one's.
    private let holdsNewerSchema: Bool

    init(
        delay: TimeInterval = LayoutRecorder.settleDelay, longestWait: TimeInterval = LayoutRecorder.longestWait,
        storedSchema: Int? = nil, capture: @escaping () -> LayoutDocument,
        save: @escaping (Data) async throws -> Void
    ) {
        self.delay = delay
        self.longestWait = longestWait
        self.capture = capture
        self.save = save
        holdsNewerSchema = (storedSchema ?? 0) > LayoutDocument.currentSchema
    }

    func layoutChanged() {
        guard !isFinished, !holdsNewerSchema else { return }
        let since = unsettledSince ?? Date()
        unsettledSince = since
        guard Date().timeIntervalSince(since) < longestWait else { return }
        settling?.cancel()
        settling = Task { [weak self, delay] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.record()
        }
    }

    @discardableResult
    func record() -> Task<Void, Never>? {
        guard !holdsNewerSchema else { return nil }
        settling?.cancel()
        settling = nil
        unsettledSince = nil
        let document = capture()
        guard document != written else { return writing }
        written = document
        let previous = writing
        let task = Task { [weak self, save] in
            await previous?.value
            do {
                let json = try await Self.encoded(document)
                try await save(json)
            } catch {
                Log.warning("layout document not written: \(error)", category: .workspace)
                if self?.written == document { self?.written = nil }
            }
        }
        writing = task
        return task
    }

    @concurrent
    private static func encoded(_ document: LayoutDocument) async throws -> Data {
        try document.encoded()
    }

    var pendingWrite: Task<Void, Never>? { writing }

    func finish(within timeout: TimeInterval, then completion: @escaping () -> Void) {
        let write = isFinished ? writing : record()
        isFinished = true
        var answered = false
        let answer = {
            guard !answered else { return }
            answered = true
            completion()
        }
        Task {
            await write?.value
            answer()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { MainActor.assumeIsolated { answer() } }
    }
}
