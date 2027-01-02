import Foundation
import XCTest

@testable import zen

final class ShortcutCommandTests: XCTestCase {
    func test_shortcutParsesACommandToken() throws {
        let shortcut = try XCTUnwrap(try Zen.parseAsRoot(["shortcut", "toggle_workspace_picker"]) as? ShortcutCommand)
        XCTAssertEqual(shortcut.name, "toggle_workspace_picker")
    }

    func test_noSocketAndUnreachableSocketBothExitThreeWithoutAResult() throws {
        let missingDirectory = URL(fileURLWithPath: "/dev/null", isDirectory: true)
        for arguments in [
            ["shortcut", "toggle_workspace_picker"],
            ["shortcut", "toggle_workspace_picker", "--socket", "/dev/null/zen.sock"],
        ] {
            let shortcut = try XCTUnwrap(try Zen.parseAsRoot(arguments) as? ShortcutCommand)
            XCTAssertThrowsError(try shortcut.lookup(environment: [:], directory: missingDirectory)) { error in
                XCTAssertEqual((error as? ZenFailure)?.exitCode, 3)
            }
        }
    }
}
