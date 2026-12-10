import XCTest

@testable import ServerKit

final class SocketFlavorTests: XCTestCase {
    private let anyExecutable = URL(fileURLWithPath: "/Applications/ZenTerm.app/Contents/MacOS/ZenTerm")

    func test_theInstalledAppAndTheDevApp_getDifferentNames() {
        let release = SocketFlavor.name(
            bundleURL: URL(fileURLWithPath: "/Applications/ZenTerm.app"), bundleIdentifier: "com.drucial.ZenTerm",
            executable: anyExecutable)
        let dev = SocketFlavor.name(
            bundleURL: URL(fileURLWithPath: "/Applications/ZenTerm Dev.app"),
            bundleIdentifier: "com.drucial.ZenTerm.dev", executable: anyExecutable)

        XCTAssertEqual(release, "app")
        XCTAssertEqual(dev, "dev-app")
    }

    func test_aBareBuild_isNamedForItsExecutablePath() {
        let folder = URL(fileURLWithPath: "/tmp/zt-worktree-a/.build/debug", isDirectory: true)
        func build(_ path: String) -> String {
            SocketFlavor.name(bundleURL: folder, bundleIdentifier: nil, executable: URL(fileURLWithPath: path))
        }
        let a = build("/tmp/zt-worktree-a/.build/debug/ZenTerm")
        let b = build("/tmp/zt-worktree-b/.build/debug/ZenTerm")

        XCTAssertTrue(a.hasPrefix("build-"))
        XCTAssertEqual(a.count, "build-".count + 8)
        XCTAssertEqual(a, build("/tmp/zt-worktree-a/.build/debug/ZenTerm"))
        XCTAssertNotEqual(a, b)
        XCTAssertNotEqual(a, "app")
    }
}
