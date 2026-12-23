import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct PaneHeaderDragTests {
    private let header = PaneHeader(
        content: PaneHeader.Content(process: .shell, name: "zsh", path: "~/Dev"), controls: [.close],
        onControl: { _ in })

    private func send(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) throws {
        let event = try #require(
            NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: 0, windowNumber: 0,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        switch type {
        case .leftMouseDown: header.mouseDown(with: event)
        case .leftMouseDragged: header.mouseDragged(with: event)
        default: header.mouseUp(with: event)
        }
    }

    private func phases() -> () -> [String] {
        var seen: [String] = []
        header.onDrag = { phase, point in seen.append("\(phase) \(Int(point.x)),\(Int(point.y))") }
        return { seen }
    }

    @Test func aPressThatTravels_beginsWhereItPressed_thenMoves_thenEnds() throws {
        let seen = phases()
        try send(.leftMouseDown, 50, 10)
        try send(.leftMouseDragged, 52, 11)
        #expect(seen().isEmpty, "a click that wobbles is not a drag")
        try send(.leftMouseDragged, 90, 40)
        try send(.leftMouseDragged, 120, 80)
        try send(.leftMouseUp, 121, 81)
        #expect(seen() == ["began 50,10", "moved 90,40", "moved 120,80", "ended 121,81"])
    }

    @Test func escapeDuringAPressThatHasNotTravelled_endsThePress_soGoingOnStartsNoDrag() throws {
        let seen = phases()
        let keys = KeyInterceptor()
        try send(.leftMouseDown, 50, 10)
        try send(.leftMouseDragged, 52, 10)

        #expect(keys.route(try TypedKey.escape.event()) == nil, "the press takes Escape")

        try send(.leftMouseDragged, 50, 200)
        try send(.leftMouseUp, 50, 200)
        #expect(seen().isEmpty)
        #expect(keys.route(try TypedKey.escape.event()) != nil, "with the press over, Escape is the pane's")

        try send(.leftMouseDown, 50, 10)
        try send(.leftMouseUp, 50, 10)
        #expect(keys.route(try TypedKey.escape.event()) != nil, "a click leaves Escape alone")
    }

    @Test func aClick_isNoDrag() throws {
        let seen = phases()
        try send(.leftMouseDown, 50, 10)
        try send(.leftMouseUp, 50, 10)
        try send(.leftMouseDragged, 200, 200)
        #expect(seen().isEmpty)
    }
}
