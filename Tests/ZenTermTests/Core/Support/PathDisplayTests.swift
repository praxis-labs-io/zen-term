import XCTest

@testable import ZenTerm

final class PathDisplayTests: XCTestCase {
    private var home: String { PathDisplay.homePath }

    func test_abbreviatingHome_exactHomeBecomesTilde() {
        XCTAssertEqual(PathDisplay.abbreviatingHome(home), "~")
    }

    func test_abbreviatingHome_childCollapses() {
        XCTAssertEqual(PathDisplay.abbreviatingHome(home + "/Dev/zen-term"), "~/Dev/zen-term")
    }

    func test_abbreviatingHome_siblingPrefixIsLeftUntouched() {
        let sibling = home + "2/proj"
        XCTAssertEqual(PathDisplay.abbreviatingHome(sibling), sibling)
    }

    func test_abbreviatingHome_unrelatedPathUnchanged() {
        XCTAssertEqual(PathDisplay.abbreviatingHome("/tmp/scratch"), "/tmp/scratch")
    }

    func test_folderName_ofTheHomeFolder_isItsOwnName_neverATilde() {
        XCTAssertEqual(PathDisplay.folderName(URL(fileURLWithPath: home, isDirectory: true)), PathDisplay.homeName)
        XCTAssertNotEqual(PathDisplay.homeName, "~")
        XCTAssertEqual(PathDisplay.folderName(fromTitle: "~"), PathDisplay.homeName)
    }

    func test_aRemoteHomeReadsByItsOwnName() {
        let remote = "/home/deploy"

        XCTAssertEqual(PathDisplay.folderName(fromTitle: "~", home: remote), "deploy")
        XCTAssertEqual(PathDisplay.abbreviatingHome("/home/deploy/app", home: remote), "~/app")
        XCTAssertEqual(PathDisplay.abbreviatingHome(home + "/app", home: remote), home + "/app")
    }

    func test_folderName_ofTheRoot_isNone() {
        XCTAssertNil(PathDisplay.folderName(URL(fileURLWithPath: "/")))
    }

    func test_isDirectory_trueForExistingDir() {
        XCTAssertTrue(PathDisplay.isDirectory(URL(fileURLWithPath: NSTemporaryDirectory())))
    }

    func test_isDirectory_falseForRegularFile() throws {
        let file = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("path-display-\(UUID().uuidString).tmp")
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertFalse(PathDisplay.isDirectory(file))
    }

    func test_isDirectory_falseForMissingPath() {
        let missing = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("does-not-exist-\(UUID().uuidString)")
        XCTAssertFalse(PathDisplay.isDirectory(missing))
    }
}
