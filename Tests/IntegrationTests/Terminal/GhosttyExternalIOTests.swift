import AppKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@MainActor
@Suite(.serialized, .leakChecked)
final class GhosttyExternalIOTests: SurfaceHostSuite {
    private var sources: [PTYByteSource] = []

    isolated deinit {
        for source in sources { source.stop() }
    }

    @Test func theWriteCallbackAloneSaysASurfaceTookInput() async throws {
        let source = try PTYByteSource(script: "printf 'READY\\n'; exec sleep 100")
        sources.append(source)
        let surface = mount(GhosttySurface())
        source.feed = surface.startExternal(TerminalSurfaceConfig(), host: source)
        try requireStarted(surface)
        source.startReading()
        surface.focus()
        surface.setFocused(true)
        let feed = source.feed
        let io = try #require(feed)
        await waitUntil("READY on screen", timeout: .seconds(20)) {
            surface.text(lastLines: 10)?.contains("READY") == true
        }
        let tookInputBefore = surface.hasTakenInput
        #expect(!tookInputBefore, "starting, focus or output counted as input: \(source.writes)")

        surface.paste("x")
        surface.tookInput = false

        await waitUntil("a paste to reach the write callback's mark", timeout: .seconds(20)) { io.hasWritten }
        let tookInput = surface.hasTakenInput
        #expect(tookInput)
    }

    @Test func terminateReturnsWhileAFeedIsParkedOnTheAppMailbox_andTellsTheHostOnce() async throws {
        let host = QuietHost()
        let surface = mount(GhosttySurface())
        let io = surface.startExternal(TerminalSurfaceConfig(), host: host)
        try requireStarted(surface)
        let surfaceGrid = surface.grid
        let grid = try #require(surfaceGrid)
        let fed = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            io.feed(Self.markThenTitles(400))
            fed.signal()
        }
        #expect(
            Self.spinWithoutDraining(within: 5) { Self.screen(grid).contains("MARK") },
            "the feed never reached ghostty")

        let returned = Self.abortUnlessSignaled(within: 5, "terminate deadlocked against a feed parked on the mailbox")
        surface.terminate(by: .agent)
        returned.signal()
        surface.terminate(by: .agent)
        let freeWaitsOnTheFeed = io.hasFreeAfterFeed
        #expect(freeWaitsOnTheFeed, "terminate freed the surface under the feed in flight")

        await waitUntil("the parked feed to finish", timeout: .seconds(5)) { Self.isSignaled(fed) }
        await waitUntil("the free put off behind the feed to run", timeout: .seconds(5)) { !io.hasFreeAfterFeed }
        io.feed(Data("after\r\n".utf8))
        #expect(host.terminations == 1)
    }

    @Test func aSurfaceTellsItsHostWhenItComesOnScreenAndLeavesIt_onceATurn() async throws {
        let host = QuietHost()
        let surface = hold(GhosttySurface())
        _ = surface.startExternal(TerminalSurfaceConfig(), host: host)
        try requireStarted(surface)
        await waitUntil("off screen at birth", timeout: .seconds(5)) { host.shown == [false] }
        mount(surface)
        await waitUntil("on screen once mounted", timeout: .seconds(5)) { host.shown == [false, true] }
        surface.view.removeFromSuperview()
        window.contentView?.addSubview(surface.view)
        surface.view.removeFromSuperview()
        await waitUntil("off screen once removed", timeout: .seconds(5)) { host.shown == [false, true, false] }
        window.contentView?.addSubview(surface.view)
        surface.view.removeFromSuperview()
        window.contentView?.addSubview(surface.view)
        await waitUntil("on screen once put back", timeout: .seconds(5)) { host.shown.count == 4 }
        #expect(host.shown == [false, true, false, true], "a removal and a re-add in one turn reached the host")
        surface.view.isHidden = true
        await waitUntil("off screen once hidden", timeout: .seconds(5)) { host.shown.count == 5 }
        surface.view.isHidden = false
        await waitUntil("on screen once unhidden", timeout: .seconds(5)) {
            host.shown == [false, true, false, true, false, true]
        }
    }

    private static func screen(_ grid: TerminalGrid) -> [String] {
        (0..<grid.rowCount).compactMap { index in
            grid.row(index).map { row in
                row.cells.map { $0.text.isEmpty ? " " : $0.text }.joined().trimmingCharacters(in: .whitespaces)
            }
        }
    }

    // More titles than the app mailbox holds, so with main not draining it the feed parks after MARK.
    nonisolated private static func markThenTitles(_ count: Int) -> Data {
        var bytes = Data("MARK\r\n".utf8)
        for index in 0..<count { bytes.append(contentsOf: Array("\u{1b}]0;title-\(index)\u{07}".utf8)) }
        return bytes
    }

    private static func isSignaled(_ semaphore: DispatchSemaphore) -> Bool {
        semaphore.wait(timeout: .now()) == .success
    }

    // Never runs the run loop, which would tick the app and drain the mailbox the feed is meant to park on.
    private static func spinWithoutDraining(within seconds: Double, until condition: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: seconds)
        while Date() < deadline { if condition() { return true } }
        return false
    }

    // A deadlocked main thread can't fail the test, so a watchdog ends the run rather than letting CI hang.
    private static func abortUnlessSignaled(within seconds: Double, _ message: String) -> DispatchSemaphore {
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            guard done.wait(timeout: .now() + seconds) == .timedOut else { return }
            FileHandle.standardError.write(Data("error: \(message)\n".utf8))
            exit(3)
        }
        return done
    }

    private final class QuietHost: ExternalTerminalIO {
        private(set) var terminations = 0
        private(set) var shown: [Bool] = []
        func surfaceWrote(_ bytes: Data) {}
        func surfaceAnswered(_ bytes: Data) {}
        func surfaceResized(columns: Int, rows: Int, cellWidth: Int, cellHeight: Int) {}
        func surfaceFocused(_ focused: Bool) {}
        func surfaceThemed(_ theme: TerminalTheme) {}
        func surfaceTerminated(by closer: TerminalCloser) { terminations += 1 }
        func surfaceShown(_ shown: Bool) { self.shown.append(shown) }
    }
}
