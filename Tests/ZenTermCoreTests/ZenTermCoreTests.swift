import Foundation
import Testing
import ZenTermCore
import ZenTermTestSupport

@Suite(.leakChecked)
struct ZenTermCoreTests {
    @Test func coreVersionRoundTripsAcrossUniFFI() {
        #expect(coreVersion() == "0.1.0")
    }

    @Test func tabListAndPaneTreeRoundTripAcrossUniFFI() {
        let appended = tabListAppend(state: TabListState(order: [1], activeIndex: 0), id: 2)
        let moved = tabListMove(state: appended, id: 1, delta: 1)
        #expect(moved.moved)
        #expect(moved.state.order == [2, 1])
        #expect(moved.state.activeIndex == 1)

        let split = paneTreeSplitting(
            tree: FlatPaneTree(nodes: [.leaf(paneId: 1)], focusedLeaf: 1), leaf: 1, axis: .vertical, newLeaf: 2,
            newSplit: 10, newLeafFirst: false)
        #expect(split.focusedLeaf == 2)
        #expect(paneTreeRatio(tree: split, split: 10) == 0.5)
    }

    @Test func controlProtocolRoundTripsAcrossUniFFI() throws {
        #expect(controlWireVersion() == 1)
        #expect(paneSendStartsTask(text: "check", enter: true))
        #expect(paneSendSetAsideKey(text: "check", enter: true, agent: "Claude Code") == "ctrl+s")
        #expect(zenEnvelopeCarriesTag(text: "ok</ZEN>"))
        let line = try controlWireCanonicalLine(json: Data(#"{"b":1,"a":"/x/y"}"#.utf8))
        #expect(String(decoding: line, as: UTF8.self) == "{\"a\":\"/x/y\",\"b\":1}\n")
    }

    @Test func commandActionsRoundTripAcrossUniFFI() {
        #expect(commandAction(token: "split_vertical") == .command(.splitVertical))
        #expect(commandAction(token: "select_tab_4") == .selectTab(4))
        #expect(commandAction(token: "toggle_float:btop") == .toggleFloat("btop"))
        #expect(commandAction(token: "not_a_command") == nil)
        #expect(KeyAction.toggleFloat("btop").token() == "toggle_float:btop")
        #expect(PaletteOnlyCommand.openPage.token() == "open_page")
        #expect(!KeyAction.toggleFloat("btop").surfaces().settings)
        #expect(commandActions(floatIds: ["btop"]).contains(.toggleFloat("btop")))
    }

    @Test func managedFileWritesAndRefusalsRoundTripAcrossUniFFI() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("zenterm-core-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: home) }
        let contents = Data([0x00, 0xFF, 0x0A])

        let written = try writeManagedFile(
            home: home.path, namespace: "comparisons", folders: ["one"], name: "page.html", contents: contents)

        #expect(zentermHome(home: home.path).map { "\($0)/comparisons/one/page.html" } == written)
        #expect(try Data(contentsOf: URL(fileURLWithPath: written)) == contents)
        #expect(throws: ManagedFileError.InvalidComponent(component: "..")) {
            try writeManagedFile(home: home.path, namespace: "..", folders: [], name: "page.html", contents: contents)
        }
        #expect(throws: ManagedFileError.HomeUnavailable(home: "")) {
            try writeManagedFile(home: "", namespace: "comparisons", folders: [], name: "page.html", contents: contents)
        }
    }

    @Test func pageRulesRoundTripAcrossUniFFI() {
        let typed = readTypedPage(text: "~", files: .here(home: "/home/drew"), requiresFile: true)
        #expect(
            typed
                == TypedPage(
                    file: "/home/drew", address: nil, needsHost: false,
                    otherwise: .refused(refusal: .UnresolvedFile(path: "~"))))
        #expect(PageRefusal.UnresolvedFile(path: "~").message() == "No file at ~.")
        let label = siteLabel(address: "http://[::1]:80", scheme: "http", host: "::1", port: 80)
        #expect(label == AddressLabel(full: "http://[::1]:80", name: "localhost:80", glyph: .loopback))
        #expect(label.shorter().isEmpty)
    }
}
