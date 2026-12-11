import AppKit
import TerminalKit
import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class SettingsFocusRowTests: WindowTestCase {
    private var window: NSWindow!

    override func setUpWithError() throws {
        try super.setUpWithError()
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 120),
            styleMask: [.titled], backing: .buffered, defer: false)
    }

    private func mount(_ row: SettingsFocusRow) throws -> SettingsFocusRow {
        let content = try XCTUnwrap(window.contentView)
        content.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            row.topAnchor.constraint(equalTo: content.topAnchor),
        ])
        content.layoutSubtreeIfNeeded()
        return row
    }

    private var rows: [(String, SettingsFocusRow)] {
        [
            (
                "WorkspaceRow",
                WorkspaceRow(
                    workspace: Workspace(title: "Repo", path: URL(fileURLWithPath: "/tmp"), tabs: [], env: [:]))
            ),
            ("MachineRow", MachineRow(TerminalKit.Machine(id: "c1", name: "air", state: .connected, target: "air"))),
            ("ToolFloatRow", ToolFloatRow(float: .scratch)),
        ]
    }

    func test_settingsListRows_buildOnce() {
        for (name, row) in rows {
            XCTAssertEqual(row.buildsForTesting, 1, name)
        }
    }

    func test_settingsListRows_chooseAndTakeFocusOnAClick() throws {
        for (name, made) in rows {
            var chosen = 0
            made.onChoose = { chosen += 1 }
            let row = try mount(made)

            try sendClick(to: row)
            XCTAssertEqual(chosen, 1, "\(name) does not open on a click")
            XCTAssertTrue(window.firstResponder === row, "\(name) does not take focus on a click")
            row.removeFromSuperview()
        }
    }

    func test_toolFloatRow_showsAndClearsItsWarning() throws {
        let row = try XCTUnwrap(try mount(ToolFloatRow(float: .scratch)) as? ToolFloatRow)

        row.showMessage("⌘G goes to toggle_search.")

        XCTAssertEqual(row.renderedMessageForTesting, "⌘G goes to toggle_search.")

        row.showMessage(nil)
        XCTAssertNil(row.renderedMessageForTesting)
    }
}
