import AppKit
import TerminalKit
import XCTest

@testable import PaneKit

private final class FakeSurface: NSObject, TerminalSurface {
    let view = NSView()
    weak var delegate: TerminalSurfaceDelegate?
    var title = ""
    var isFocused = false
    private(set) var closer: TerminalCloser?
    var terminated: Bool { closer != nil }
    private(set) var isStarted = false
    var hasTakenInput = false
    func start(_ config: TerminalSurfaceConfig) { isStarted = true }
    func focus() {}
    func terminate(by closer: TerminalCloser) { self.closer = closer }
    func paste(_ text: String) {}
    func submit() {}
    func press(_ key: TerminalKey) {}
    func copySelection() -> String? { nil }
    func scroll(_ command: TerminalScroll) {}
    func text(lastLines count: Int) -> String? { nil }
}

final class PaneSurfaceRegistryTests: XCTestCase {
    func test_retainedLeafKeepsSameSurfaceInstance_acrossSplitAndClose() {
        let registry = PaneSurfaceRegistry(makeSurface: { FakeSurface() })

        registry.apply(paneDiff(from: [], to: [PaneID(1)]), endingRemovedBy: .agent)
        let a1 = registry.surface(for: PaneID(1))
        XCTAssertNotNil(a1)

        let created = registry.apply(paneDiff(from: [PaneID(1)], to: [PaneID(1), PaneID(2)]), endingRemovedBy: .agent)
        XCTAssertEqual(created.count, 1)
        XCTAssertEqual(created.first?.id, PaneID(2))
        XCTAssertTrue(registry.surface(for: PaneID(1)) === a1, "retained leaf's surface was recreated")

        let bSurface = registry.surface(for: PaneID(2)) as? FakeSurface
        registry.apply(paneDiff(from: [PaneID(1), PaneID(2)], to: [PaneID(1)]), endingRemovedBy: .user)
        XCTAssertNil(registry.surface(for: PaneID(2)))
        XCTAssertEqual(bSurface?.closer, .user, "a removed leaf's surface ends as its closer asked")
        XCTAssertTrue(registry.surface(for: PaneID(1)) === a1)
        XCTAssertEqual(registry.ids, [PaneID(1)])
    }

    func test_allSurfaces_returnsEveryLiveSurface() {
        let registry = PaneSurfaceRegistry(makeSurface: { FakeSurface() })
        registry.apply(paneDiff(from: [], to: [PaneID(1), PaneID(2)]), endingRemovedBy: .agent)

        let a = registry.surface(for: PaneID(1))
        let b = registry.surface(for: PaneID(2))

        XCTAssertEqual(registry.allSurfaces.count, 2)
        XCTAssertTrue(registry.allSurfaces.contains { $0 === a })
        XCTAssertTrue(registry.allSurfaces.contains { $0 === b })
    }

    func test_terminateAll_terminatesEverySurfaceAndEmpties() {
        let registry = PaneSurfaceRegistry(makeSurface: { FakeSurface() })
        registry.apply(paneDiff(from: [], to: [PaneID(1), PaneID(2), PaneID(3)]), endingRemovedBy: .agent)
        let surfaces = [PaneID(1), PaneID(2), PaneID(3)].map { registry.surface(for: $0) as? FakeSurface }

        registry.terminateAll(by: .user)

        XCTAssertTrue(registry.ids.isEmpty)
        XCTAssertTrue(surfaces.allSatisfy { $0?.closer == .user }, "terminateAll left a surface running")
    }
}
