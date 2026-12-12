import AppKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized)
@MainActor
final class TabControllerCloserTests {
    private let originalConfig = GeneralConfig.current
    private var spawned: [RecordingSurface] = []
    private lazy var tab: TabController = {
        let tab = TabController(
            initialCWD: nil,
            makeSurface: { [unowned self] in
                let surface = RecordingSurface()
                spawned.append(surface)
                return surface
            },
            startSurface: startSurfaceNow)
        tab.view.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        tab.view.layoutSubtreeIfNeeded()
        tab.start()
        tab.view.layoutSubtreeIfNeeded()
        return tab
    }()

    init() {
        GeneralConfig.setCurrentForTesting(.builtIn)
    }

    isolated deinit {
        tab.shutdown(by: .agent)
        GeneralConfig.setCurrentForTesting(originalConfig)
    }

    private func surface(_ token: Int) throws -> RecordingSurface {
        try #require(tab.paneHandles.first { $0.token == token }?.surface as? RecordingSurface)
    }

    @Test(arguments: [TerminalCloser.user, .agent])
    func aTreePaneClosedByToken_endsAsItsCloserAsked(_ closer: TerminalCloser) throws {
        tab.split(.vertical)
        tab.view.layoutSubtreeIfNeeded()
        let closing = try #require(tab.paneHandles.last { $0.location == .tree })
        let closed = try surface(closing.token)

        tab.close(pane: closing.token, by: closer)

        #expect(closed.closer == closer)
    }

    @Test(arguments: [TerminalCloser.user, .agent])
    func aFloatPaneClosedByToken_endsAsItsCloserAsked(_ closer: TerminalCloser) throws {
        let token = tab.openFloatPane(running: nil, cwd: nil, in: .zero)
        let closed = try surface(token)

        tab.close(pane: token, by: closer)

        #expect(closed.closer == closer)
    }

    @Test func theFocusedPaneClosed_endsAsAPersonsClose() throws {
        tab.split(.vertical)
        tab.view.layoutSubtreeIfNeeded()
        #expect(spawned.count == 2)

        #expect(tab.closeFocused())

        let closed = spawned.filter(\.terminated)
        #expect(closed.count == 1)
        #expect(closed.first?.closer == .user)
    }

    @Test(arguments: [TerminalCloser.user, .agent])
    func aTabShutDown_endsEveryPaneFloatAndDrawerAsItsCloserAsked(_ closer: TerminalCloser) {
        tab.split(.vertical)
        _ = tab.openFloatPane(running: nil, cwd: nil, in: .zero)
        tab.toggleBottomDrawer()
        #expect(spawned.count == 4)

        tab.shutdown(by: closer)

        #expect(spawned.allSatisfy { $0.closer == closer })
    }
}
