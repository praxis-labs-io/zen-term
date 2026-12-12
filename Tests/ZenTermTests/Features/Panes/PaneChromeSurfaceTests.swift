import AppKit
import PaneKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized)
@MainActor
final class PaneChromeSurfaceTests {
    private let originalConfig = GeneralConfig.current
    private let controller = PaneCanvasController(makeSurface: { RecordingSurface() })

    init() {
        GeneralConfig.setCurrentForTesting(.builtIn)
        controller.canvasView.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        controller.start()
        controller.canvasView.layoutSubtreeIfNeeded()
    }

    isolated deinit {
        controller.shutdown(by: .agent)
        GeneralConfig.setCurrentForTesting(originalConfig)
    }

    private func focusedHost() throws -> PanelHostView {
        let surface = try #require(controller.allSurfaces.first)
        return try #require(controller.hostsForTesting.values.first { surface.view.isDescendant(of: $0) })
    }

    @Test func openingFind_leavesTheTerminalsFrameAlone() throws {
        let host = try focusedHost()
        let terminal = try #require(controller.allSurfaces.first).view
        host.layoutSubtreeIfNeeded()
        let before = terminal.frame

        _ = host.setFindFieldShown(true)
        host.layoutSubtreeIfNeeded()

        #expect(terminal.frame == before, "the field floats over the header, so the grid must not reflow")
    }

    @Test func aPanesLinkState_reachesItsHeader() throws {
        let host = try focusedHost()
        let surface = try #require(controller.allSurfaces.first)

        surface.delegate?.surface(surface, linkStateDidChange: .direct)

        #expect(host.header?.nameForTesting == "Disconnected")
    }

    @Test func aPanesSizeOwner_reachesItsHeader() throws {
        let host = try focusedHost()
        let surface = try #require(controller.allSurfaces.first)

        surface.delegate?.surface(surface, sizeOwnerDidChange: .machine("air"))

        #expect(host.header?.nameForTesting == "Sized by air")
    }
}
