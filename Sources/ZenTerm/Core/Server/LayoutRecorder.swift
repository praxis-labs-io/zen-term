import AppLog
import Foundation
import LayoutKit

// Writes the layout to zen-server a moment after it settles, one write at a time, and once more on quit.
final class LayoutRecorder {
    nonisolated static let settleDelay: TimeInterval = 1
    // A stream of changes that never settles still gets written this often.
    nonisolated static let longestWait: TimeInterval = 5

    private let capture: () -> LayoutDocument
    private let save: (LayoutDocument) async throws -> Void
    private let delay: TimeInterval
    private let longestWait: TimeInterval
    private let clock: MainClock
    private var written: LayoutDocument?
    private var cancelSettling: MainClock.Cancel?
    private var unsettledSince: Date?
    private var writing: Task<Void, Never>?
    // Records whose save has not returned.
    private var unsaved = 0
    private var isFinished = false
    // A newer app wrote the stored document, and writing this app's layout over it would erase that one's.
    private var holdsNewerSchema: Bool

    init(
        delay: TimeInterval = LayoutRecorder.settleDelay, longestWait: TimeInterval = LayoutRecorder.longestWait,
        clock: MainClock = TimerClock(), storedSchema: Int? = nil, written: LayoutDocument? = nil,
        capture: @escaping () -> LayoutDocument,
        save: @escaping (LayoutDocument) async throws -> Void
    ) {
        self.delay = delay
        self.longestWait = longestWait
        self.clock = clock
        self.capture = capture
        self.save = save
        self.written = written
        holdsNewerSchema = (storedSchema ?? 0) > LayoutDocument.currentSchema
    }

    func layoutChanged() {
        guard !isFinished, !holdsNewerSchema else { return }
        let since = unsettledSince ?? clock.now
        unsettledSince = since
        guard clock.now.timeIntervalSince(since) < longestWait else { return }
        cancelSettling?()
        cancelSettling = clock.schedule(after: delay) { [weak self] in self?.record() }
    }

    @discardableResult
    func record() -> Task<Void, Never>? {
        guard !holdsNewerSchema else { return nil }
        cancelSettling?()
        cancelSettling = nil
        unsettledSince = nil
        let document = capture()
        guard document != written else { return writing }
        written = document
        let previous = writing
        unsaved += 1
        let task = Task { [weak self, save] in
            await previous?.value
            defer { self?.unsaved -= 1 }
            do {
                try await save(document)
            } catch LayoutSyncSlot.Refusal.newerSchema {
                self?.holdsNewerSchema = true
            } catch {
                Log.warning("layout document not written: \(error)", category: .workspace)
                if self?.written == document { self?.written = nil }
            }
        }
        writing = task
        return task
    }

    var pendingWrite: Task<Void, Never>? { writing }

    var isSettled: Bool {
        unsaved == 0 && cancelSettling == nil
            && Self.withoutSessionStates(capture()) == written.map(Self.withoutSessionStates)
    }

    // Runs `change`, which shows another writer's document, and returns what the app then shows, now taken as written.
    // A change of this Mac's not yet written skips it and writes instead, and that write's merge is shown in its place.
    func applying(duringItsOwnSave: Bool = false, _ change: () -> Void) -> LayoutDocument? {
        guard !isFinished, unsaved <= (duringItsOwnSave ? 1 : 0),
            Self.withoutSessionStates(capture()) == written.map(Self.withoutSessionStates)
        else {
            layoutChanged()
            return nil
        }
        change()
        let shown = capture()
        written = shown
        return shown
    }

    // A page's session state changes on every scroll, so it unsettles nothing and waits for the next write.
    nonisolated private static func withoutSessionStates(_ document: LayoutDocument) -> LayoutDocument {
        document.mappingTerminals(core: document.core) { terminal in
            var terminal = terminal
            terminal.page?.sessionState = nil
            return terminal
        }
    }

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
        _ = clock.schedule(after: timeout, answer)
    }
}
