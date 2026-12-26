import AppKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@MainActor
@Suite(.serialized, .leakChecked)
final class GhosttySecondaryClickTests: SurfaceHostSuite {
    private final class Recorder: TerminalSurfaceDelegate {
        enum Event: Equatable {
            case focus
            case menu(link: String?)
        }
        var events: [Event] = []
        var menuComesFirst = false
        func surfaceMenuComesBeforeProgram(_ s: TerminalSurface) -> Bool { menuComesFirst }
        func surfaceWantsFocus(_ s: TerminalSurface) { events.append(.focus) }
        func surface(_ s: TerminalSurface, wantsMenuAt point: CGPoint, link: TerminalLink?) {
            events.append(.menu(link: link?.text))
        }
    }

    private enum Click { case right, control }

    private func click(_ click: Click, _ flags: NSEvent.ModifierFlags = [], column: Int, on surface: GhosttySurface)
        throws
    {
        let cellMetrics = surface.cellMetrics
        let cell = try #require(cellMetrics).cellFrame(row: 0, columns: column...column)
        let location = NSPoint(x: cell.midX, y: surface.view.frame.maxY - cell.midY)
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try #require(
                NSEvent.mouseEvent(
                    with: type, location: location, modifierFlags: click == .control ? flags.union(.control) : flags,
                    timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                    pressure: 1))
        }
        switch click {
        case .right:
            surface.view.rightMouseDown(with: try event(.rightMouseDown))
            surface.view.rightMouseUp(with: try event(.rightMouseUp))
        case .control:
            surface.view.mouseDown(with: try event(.leftMouseDown))
            surface.view.mouseUp(with: try event(.leftMouseUp))
        }
    }

    private func awaitText(_ text: String, on surface: GhosttySurface) async {
        await waitUntil("\(text) on screen", timeout: .seconds(8)) {
            surface.text(lastLines: 100)?.contains(text) == true
        }
    }

    @Test func aClickTheProgramLeavesAsksForAMenu_andOneItTakesDoesNot() async throws {
        let surface = mount(GhosttySurface())
        let recorder = Recorder()
        surface.delegate = recorder
        defer { surface.delegate = nil }
        let script =
            "printf '\\033[2J\\033[H'; echo 'see https://example.com/a now'; echo READY; read go; "
            + "printf '\\033[?1000h\\033[?1006h'; echo TRACKING; exec cat"
        surface.start(TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", script]))
        try requireStarted(surface)
        await awaitText("READY", on: surface)

        try click(.right, column: 1, on: surface)
        #expect(recorder.events == [.focus, .menu(link: nil)])

        recorder.events = []
        surface.focus()
        try click(.right, column: 8, on: surface)
        try click(.control, column: 8, on: surface)
        let onLink = Recorder.Event.menu(link: "https://example.com/a")
        #expect(recorder.events == [onLink, onLink], "a pane that has the keyboard is not asked to take it again")

        recorder.events = []
        window.makeFirstResponder(nil)
        surface.paste("go")
        surface.submit()
        await awaitText("TRACKING", on: surface)
        try click(.right, column: 8, on: surface)
        await awaitText("[<2;9;1M", on: surface)
        #expect(recorder.events.isEmpty, "the program took the click")

        try click(.right, .shift, column: 8, on: surface)
        #expect(recorder.events == [.focus, onLink])

        recorder.events = []
        try click(.control, column: 8, on: surface)
        await awaitText("[<16;9;1M", on: surface)
        #expect(recorder.events == [.focus], "a tracked ⌃-click stays the program's left click")

        recorder.events = []
        recorder.menuComesFirst = true
        try click(.right, column: 8, on: surface)
        try click(.control, column: 8, on: surface)
        #expect(recorder.events == [.focus, onLink, .focus, onLink], "an agent's pane opens the menu over the program")
        let reports = surface.text(lastLines: 100)?.components(separatedBy: "[<2;").count
        #expect(reports == 3, "the program saw the first right-click's press and release, and neither of these")
    }
}
