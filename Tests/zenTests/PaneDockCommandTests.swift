import ArgumentParser
import ControlProtocol
import XCTest

@testable import zen

final class PaneDockCommandTests: XCTestCase {
    func test_dockTakesAPaneOrThisOne_andFocusesOnlyWhenAsked() throws {
        let named = try XCTUnwrap(try Zen.parseAsRoot(["pane", "dock", "helper"]) as? PaneCommands.Dock)
        XCTAssertEqual(named.pane, .name("helper"))
        XCTAssertFalse(named.focus)

        let own = try XCTUnwrap(try Zen.parseAsRoot(["pane", "dock", "--focus"]) as? PaneCommands.Dock)
        XCTAssertNil(own.pane)
        XCTAssertTrue(own.focus)

        XCTAssertThrowsError(try Zen.parseAsRoot(["pane", "dock", "helper", "--pane", "31"]))
    }
}
