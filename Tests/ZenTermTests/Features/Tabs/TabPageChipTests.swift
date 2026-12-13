import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class TabPageChipTests: WindowTestCase {
    private var built: [TabController] = []

    override func tearDown() {
        for controller in built { controller.shutdown(by: .agent) }
        built = []
        super.tearDown()
    }

    private func chip(ofUnmounted address: String) -> ProcessIcon? {
        let tab = TabController(
            initialCWD: URL(fileURLWithPath: "/work/app"),
            initialPage: PageLaunch(address: address, record: PaneRecord()), makeSurface: { RecordingSurface() })
        built.append(tab)
        return tab.tabChip
    }

    func test_anUnmountedPageTab_takesItsFilesKind_byTheAddressesShape() {
        XCTAssertEqual(chip(ofUnmounted: "file:///work/app/README.md")?.mark, "markdown")
        XCTAssertEqual(chip(ofUnmounted: "/work/app/shot.png")?.mark, "image")
        XCTAssertEqual(chip(ofUnmounted: "~/notes/plan.md")?.mark, "markdown")
        XCTAssertEqual(chip(ofUnmounted: "report.html")?.mark, "html5")
    }

    func test_anUnmountedSiteTab_keepsTheWebChip() {
        XCTAssertEqual(chip(ofUnmounted: "https://example.com/readme.md"), .web)
        XCTAssertEqual(chip(ofUnmounted: "localhost:3000"), .web)
    }

    func test_aTerminalTab_takesItsProcessChip() {
        let tab = TabController(initialCWD: nil, makeSurface: { RecordingSurface() })
        built.append(tab)
        tab.running = { _, _ in PaneIdentity.Running(process: .shell, name: "Shell") }
        tab.start()
        XCTAssertEqual(tab.tabChip, .shell)
    }
}
