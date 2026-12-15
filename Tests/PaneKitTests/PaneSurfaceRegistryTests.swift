import AppKit
import PageKit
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

// A page that ends lets go of every folder it held, so the server hears an empty `keep` for it.
@MainActor
private final class EndedPages: PageFolderServer {
    private(set) var ended: [ObjectIdentifier] = []
    func serve(_ folder: URL, on machine: String?, for page: ServedPage) async throws -> URL { folder }
    func keep(_ folders: Set<URL>, for page: ServedPage) {
        if folders.isEmpty { ended.append(ObjectIdentifier(page)) }
    }
    func folder(serving url: URL) -> (folder: URL, base: URL)? { nil }
}

@MainActor
final class PaneSurfaceRegistryTests: XCTestCase {
    private let folders = EndedPages()

    private func makeRegistry() -> PaneSurfaceRegistry {
        PaneSurfaceRegistry(
            makeSurface: { FakeSurface() }, makePage: { [folders] in PageSurface(folders: folders, agentPane: $0) })
    }

    func test_retainedLeafKeepsSameSurfaceInstance_acrossSplitAndClose() {
        let registry = makeRegistry()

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
        let registry = makeRegistry()
        registry.open(PaneID(3), as: .page(address: "example.com"))
        registry.apply(paneDiff(from: [], to: [PaneID(1), PaneID(2), PaneID(3)]), endingRemovedBy: .agent)

        let a = registry.surface(for: PaneID(1))
        let b = registry.surface(for: PaneID(2))

        XCTAssertEqual(registry.allSurfaces.count, 2, "a page counted as a terminal surface")
        XCTAssertTrue(registry.allSurfaces.contains { $0 === a })
        XCTAssertTrue(registry.allSurfaces.contains { $0 === b })
    }

    func test_endAll_endsEveryTerminalAndPageAndEmpties() {
        let registry = makeRegistry()
        registry.open(PaneID(3), as: .page(address: "example.com"))
        registry.apply(paneDiff(from: [], to: [PaneID(1), PaneID(2), PaneID(3)]), endingRemovedBy: .agent)
        let surfaces = [PaneID(1), PaneID(2)].map { registry.surface(for: $0) as? FakeSurface }
        let page = try? XCTUnwrap(registry.page(for: PaneID(3)))

        registry.endAll(by: .user)

        XCTAssertTrue(registry.ids.isEmpty)
        XCTAssertTrue(surfaces.allSatisfy { $0?.closer == .user }, "endAll left a surface running")
        XCTAssertEqual(folders.ended, page.map { [ObjectIdentifier($0)] }, "endAll left the page open")
    }

    func test_aLeafOpenedAsAPage_becomesAPageAndEndsWhenRemoved() throws {
        let registry = makeRegistry()
        registry.open(PaneID(2), as: .page(address: "example.com"))
        XCTAssertEqual(registry.opening(for: PaneID(2)), .page(address: "example.com"))
        XCTAssertEqual(registry.opening(for: PaneID(1)), .shell)

        let created = registry.apply(paneDiff(from: [], to: [PaneID(1), PaneID(2)]), endingRemovedBy: .agent)

        XCTAssertEqual(created.map(\.opening), [.shell, .page(address: "example.com")])
        XCTAssertNotNil(registry.surface(for: PaneID(1)))
        XCTAssertNil(registry.surface(for: PaneID(2)), "a page leaf got a terminal")
        let page = try XCTUnwrap(registry.page(for: PaneID(2)))
        XCTAssertEqual(registry.leaf(showing: page), PaneID(2))
        XCTAssertNil(registry.opening(for: PaneID(2)), "a leaf with content still reads as opening")

        registry.apply(paneDiff(from: [PaneID(1), PaneID(2)], to: [PaneID(1)]), endingRemovedBy: .user)
        XCTAssertNil(registry.page(for: PaneID(2)))
        XCTAssertEqual(folders.ended, [ObjectIdentifier(page)], "a removed page stayed open")
    }

    func test_anOpeningForALeafTheDiffDoesNotCreate_isDropped() {
        let registry = makeRegistry()
        registry.open(PaneID(5), as: .page(address: "example.com"))

        registry.apply(paneDiff(from: [], to: [PaneID(1)]), endingRemovedBy: .agent)

        XCTAssertEqual(registry.opening(for: PaneID(5)), .shell, "a page opening outlived the apply it waited for")
    }
}
