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
        return tab.focusedPageChip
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

    func test_aTerminalTab_hasNoPageChip() {
        let tab = TabController(initialCWD: nil, makeSurface: { RecordingSurface() })
        built.append(tab)
        XCTAssertNil(tab.focusedPageChip)
    }
}
