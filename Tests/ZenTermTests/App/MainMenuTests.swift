import AppKit
import XCTest

@testable import ZenTerm

final class MainMenuTests: XCTestCase {
    func test_editMenu_carriesTheStandardVerbsWithNoTarget() {
        let app = NSApplication.shared
        let saved = app.mainMenu
        defer { app.mainMenu = saved }

        MainMenu.install()

        let edit = app.mainMenu?.items.first { $0.submenu?.title == "Edit" }?.submenu
        let expected: [(String, Selector, String)] = [
            ("Undo", Selector(("undo:")), "z"),
            ("Redo", Selector(("redo:")), "Z"),
            ("Cut", #selector(NSText.cut(_:)), "x"),
            ("Copy", #selector(NSText.copy(_:)), "c"),
            ("Paste", #selector(NSText.paste(_:)), "v"),
            ("Select All", #selector(NSText.selectAll(_:)), "a"),
        ]
        for (title, action, key) in expected {
            let item = edit?.items.first { $0.title == title }
            XCTAssertEqual(item?.action, action, "\(title) routes by selector")
            XCTAssertEqual(item?.keyEquivalent, key)
            XCTAssertEqual(item?.keyEquivalentModifierMask, .command)
            XCTAssertNil(item?.target, "\(title) must have no target, or it beats the focused field")
        }
    }

    func test_editMenu_clearsThePageHistory() {
        let app = NSApplication.shared
        let saved = app.mainMenu
        defer { app.mainMenu = saved }

        MainMenu.install()

        let edit = app.mainMenu?.items.first { $0.submenu?.title == "Edit" }?.submenu
        let item = edit?.items.first { $0.title == "Clear Page History" }
        XCTAssertEqual(item?.action, #selector(AppDelegate.clearPageHistory(_:)))
        XCTAssertEqual(item?.keyEquivalent, "", "a rebindable shortcut never lands on the item")
    }

    func test_theMultilineBoxes_allowUndo() {
        XCTAssertTrue(TextAreaBox(placeholder: "note").textView.allowsUndo)
    }

    func test_helpMenu_carriesReportAnIssueAndExportDiagnostics() {
        let app = NSApplication.shared
        let saved = app.mainMenu
        defer { app.mainMenu = saved }

        MainMenu.install()

        let help = app.mainMenu?.items.first { $0.submenu?.title == "Help" }?.submenu
        XCTAssertNotNil(help, "there is a Help menu")
        XCTAssertEqual(
            help?.items.first { $0.title == "Report an Issue…" }?.action,
            #selector(AppDelegate.reportAnIssue(_:)))
        XCTAssertEqual(
            help?.items.first { $0.title == "Export Diagnostics…" }?.action,
            #selector(AppDelegate.exportDiagnostics(_:)))
    }

    func test_appMenu_carriesQuitAndEndProgramsUnderQuit() throws {
        let app = NSApplication.shared
        let saved = app.mainMenu
        defer { app.mainMenu = saved }

        MainMenu.install()

        let items = try XCTUnwrap(app.mainMenu?.items.first?.submenu?.items)
        let quit = try XCTUnwrap(items.firstIndex { $0.title == "Quit ZenTerm" })
        XCTAssertEqual(items.last?.title, "Quit and End Programs")
        XCTAssertEqual(items.firstIndex { $0.title == "Quit and End Programs" }, quit + 1)
        XCTAssertEqual(items.last?.action, #selector(AppDelegate.quitAndEndPrograms(_:)))
        XCTAssertEqual(items.last?.keyEquivalent, "", "a rebindable shortcut never lands on the item")
    }

    func test_debugMenu_opensTheComponentGallery() {
        let app = NSApplication.shared
        let saved = app.mainMenu
        defer { app.mainMenu = saved }

        MainMenu.install()

        let debug = app.mainMenu?.items.first { $0.submenu?.title == "Debug" }?.submenu
        XCTAssertNotNil(debug, "a debug build has a Debug menu")
        XCTAssertEqual(
            debug?.items.first { $0.title == "Component Gallery" }?.action,
            #selector(AppDelegate.showComponentGallery(_:)))
    }
}
