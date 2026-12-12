import AppKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

// Where a new tab or pane starts: the one rule both chords read, and a split that always takes the focused folder.
@Suite(.leakChecked, .serialized)
@MainActor
final class NewSessionCWDTests {
    private let originalConfig = GeneralConfig.current
    private let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("zt-new-session-cwd-\(UUID().uuidString)", isDirectory: true)

    init() {
        GeneralConfig.setCurrentForTesting(.builtIn)
    }

    isolated deinit {
        GeneralConfig.setCurrentForTesting(originalConfig)
    }

    private func inheritCWD(_ on: Bool) {
        var config = GeneralConfig.builtIn
        config.tabInheritCWD = on
        GeneralConfig.setCurrentForTesting(config)
    }

    @Test func newSessionCWD_isHomeByDefault_andTheFocusedFolderWhenInherited() {
        #expect(ShellLaunch.newSessionCWD(focused: root) == nil, "home by default, whatever is focused")

        inheritCWD(true)
        #expect(ShellLaunch.newSessionCWD(focused: root) == root)
        #expect(ShellLaunch.newSessionCWD(focused: nil) == nil, "an unresolvable pane still means home")
    }

    @Test func aSplitStartsInTheFocusedPanesFolder_evenWhenNewTabsStartAtHome() throws {
        var spawned: [RecordingSurface] = []
        let tab = TabController(
            initialCWD: nil,
            makeSurface: {
                let surface = RecordingSurface()
                spawned.append(surface)
                return surface
            },
            startSurface: startSurfaceNow)
        defer { tab.shutdown(by: .agent) }
        tab.view.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        tab.start()
        tab.view.layoutSubtreeIfNeeded()
        try #require(spawned.first).currentDirectory = root

        tab.split(.vertical)

        #expect(spawned.count == 2)
        #expect(spawned.last?.lastConfig?.workingDirectory == root)
    }
}
