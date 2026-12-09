import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct SidebarHintTests {
    private func withSidebarToggle(on chord: Chord, _ body: () throws -> Void) rethrows {
        let saved = GeneralConfig.current
        defer { GeneralConfig.setCurrentForTesting(saved) }
        var config = saved
        var map = KeymapDefaults.map.filter { $0.value != .toggleSidebar }
        map[chord] = .toggleSidebar
        config.keymap = map
        GeneralConfig.setCurrentForTesting(config)
        try body()
    }

    @Test func theEdgeToastNamesTheBoundSidebarChord_andFitsTheToastWithoutWrapping() throws {
        try withSidebarToggle(on: Chord(command: true, shift: true, key: "e")) {
            let hint = WindowController.sidebarHint(for: .left, sidebarDocked: false)
            let message = try #require(TabController.noNeighborToast(.left, hint: hint).message)

            #expect(message == "No pane left to focus\nPress ⌘⇧E to show the sidebar.", "the hint follows a rebinding")
            for line in message.split(separator: "\n") {
                let width = (String(line) as NSString).size(withAttributes: [.font: ToastView.messageFont]).width
                #expect(width <= ToastView.messageMaxWidth, "wraps at \(Int(width))pt: \(line)")
            }
        }
    }

    @Test func onlyACollapsedSidebarToTheLeftGetsAHint() {
        #expect(WindowController.sidebarHint(for: .left, sidebarDocked: true) == nil)
        #expect(WindowController.sidebarHint(for: .right, sidebarDocked: false) == nil)
    }
}
