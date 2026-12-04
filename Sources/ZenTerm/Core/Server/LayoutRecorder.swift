import AppLog
import Foundation

// Writes the layout to zen-server a moment after it settles, one write at a time, and once more on quit.
@MainActor
final class LayoutRecorder {
    nonisolated static let settleDelay: TimeInterval = 1

    private let capture: () -> LayoutDocument
    private let save: (Data) async throws -> Void
    private let delay: TimeInterval
    private var written: LayoutDocument?
    private var settling: Task<Void, Never>?
    private var writing: Task<Void, Never>?
    private var isFinished = false

    init(
        delay: TimeInterval = LayoutRecorder.settleDelay, capture: @escaping () -> LayoutDocument,
        save: @escaping (Data) async throws -> Void
    ) {
        self.delay = delay
        self.capture = capture
        self.save = save
    }

    func layoutChanged() {
        guard !isFinished else { return }
        settling?.cancel()
        settling = Task { [weak self, delay] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.record()
        }
    }

    /// Writes the layout now, after any write still in flight.
    @discardableResult
    func record() -> Task<Void, Never>? {
        settling?.cancel()
        settling = nil
        let document = capture()
        guard document != written else { return writing }
        written = document
        let previous = writing
        let task = Task { [weak self, save] in
            await previous?.value
            do {
                let json = try await Task.detached { try document.encoded() }.value
                try await save(json)
            } catch {
                Log.warning("layout document not written: \(error)", category: .workspace)
                if self?.written == document { self?.written = nil }
            }
        }
        writing = task
        return task
    }

    /// Writes the layout one last time and ignores later changes. `completion` runs once that write lands, or after
    /// `timeout`, whichever comes first.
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
