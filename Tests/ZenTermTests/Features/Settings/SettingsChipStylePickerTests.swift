import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class SettingsChipStylePickerTests: WindowTestCase {
    private var tempRoot: URL!
    private var section: SettingsAppearanceSection?
    private var hostWindow: NSWindow?

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-chip-style-picker-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        ConfigLoader.defaultRootOverrideForTesting = tempRoot
        AppConfig.reload()
    }

    override func tearDownWithError() throws {
        section = nil
        hostWindow = nil
        ConfigReset.toBuiltIn()
        try? FileManager.default.removeItem(at: tempRoot)
        try super.tearDownWithError()
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func mountChipStyleDropdown() throws -> Dropdown {
        let section = SettingsAppearanceSection()
        self.section = section
        let detail = section.makeDetailView()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 640),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView?.addSubview(detail)
        detail.frame = window.contentView!.bounds
        hostWindow = window
        let dropdowns = descendants(of: detail).compactMap { $0 as? Dropdown }
        return try XCTUnwrap(
            dropdowns.first { $0.itemsForTesting.map(\.title) == ["Line", "Line on Graphite", "Line on Solid"] })
    }

    private func configText() -> String {
        (try? String(contentsOf: tempRoot.appendingPathComponent("config"), encoding: .utf8)) ?? ""
    }

    func test_pickingAStyle_writesTheKey_andAHandEditShowsAfterAReload() throws {
        let dropdown = try mountChipStyleDropdown()
        XCTAssertEqual(dropdown.buttonTitleForTesting, "Line")
        hostWindow?.makeFirstResponder(dropdown)

        let window = try XCTUnwrap(hostWindow)
        dropdown.keyDown(with: try TypedKey.returnKey.event(in: window))
        dropdown.keyDown(with: try TypedKey.arrowDown.event(in: window))
        dropdown.keyDown(with: try TypedKey.returnKey.event(in: window))

        XCTAssertTrue(configText().contains("chip-style = line-graphite"), "got: \(configText())")
        XCTAssertEqual(GeneralConfig.current.chipStyle, .lineGraphite)
        XCTAssertEqual(dropdown.buttonTitleForTesting, "Line on Graphite")

        try "chip-style = line\n".write(
            to: tempRoot.appendingPathComponent("config"), atomically: true, encoding: .utf8)
        AppConfig.reload()
        section?.reapplyTheme()

        XCTAssertEqual(dropdown.buttonTitleForTesting, "Line")
    }

    func test_resetAll_removesTheChipStyleKey() throws {
        try "chip-style = line-solid\n".write(
            to: tempRoot.appendingPathComponent("config"), atomically: true, encoding: .utf8)
        AppConfig.reload()
        _ = try mountChipStyleDropdown()
        let detail = try XCTUnwrap(hostWindow?.contentView)
        let reset = try XCTUnwrap(
            descendants(of: detail).compactMap { $0 as? AppButton }
                .first { $0.attributedTitle.string == "Reset All to Defaults" })

        reset.performClick(nil)

        XCTAssertFalse(configText().contains("chip-style"), "got: \(configText())")
        XCTAssertEqual(GeneralConfig.current.chipStyle, .line)
    }
}
