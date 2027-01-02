import AppKit
import Foundation
import Testing
import ZenTermTestSupport
import os

@testable import TerminalKit

@MainActor
@Suite(.serialized, .leakChecked)
final class GhosttyShiftEnterEncodingTests: SurfaceHostSuite {
    private static let shiftEnter = TypedKey.chord("\r", .shift, keyCode: 36)

    @Test func shiftEnterWritesKittySequenceWhenEnabled() async throws {
        let host = WriteRecorder()
        let surface = mount(GhosttySurface())
        let io = surface.startExternal(TerminalSurfaceConfig(), host: host)
        try requireStarted(surface)
        surface.focus()
        surface.setFocused(true)

        io.feed(Data("\u{1b}[>1u".utf8))
        window.sendEvent(try Self.shiftEnter.event(in: window))

        let expected = Data("\u{1b}[13;2u".utf8)
        await waitUntil("Shift+Enter kitty sequence", timeout: .seconds(5)) {
            !host.written.isEmpty
        }
        let written = host.written
        #expect(written == expected)
        withExtendedLifetime(host) {}
    }

    @Test func shiftEnterWritesLegacySequenceByDefault() async throws {
        let host = WriteRecorder()
        let surface = mount(GhosttySurface())
        _ = surface.startExternal(TerminalSurfaceConfig(), host: host)
        try requireStarted(surface)
        surface.focus()
        surface.setFocused(true)

        window.sendEvent(try Self.shiftEnter.event(in: window))

        let expected = Data("\u{1b}[27;2;13~".utf8)
        await waitUntil("Shift+Enter legacy sequence", timeout: .seconds(5)) {
            !host.written.isEmpty
        }
        let written = host.written
        #expect(written == expected)
        withExtendedLifetime(host) {}
    }

    private final class WriteRecorder: ExternalTerminalIO, Sendable {
        private let state = OSAllocatedUnfairLock(initialState: Data())

        var written: Data { state.withLock { $0 } }

        func surfaceWrote(_ bytes: Data) { state.withLock { $0.append(bytes) } }
        func surfaceAnswered(_ bytes: Data) {}
        func surfaceResized(columns: Int, rows: Int, cellWidth: Int, cellHeight: Int) {}
        func surfaceFocused(_ focused: Bool) {}
        func surfaceThemed(_ theme: TerminalTheme) {}
        func surfaceTerminated(by closer: TerminalCloser) {}
    }
}
