import XCTest

@testable import ZenTerm

final class FlavorInstancesTests: XCTestCase {
    private var path: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        path = FileManager.default.temporaryDirectory.appendingPathComponent("instances-\(UUID().uuidString).lock").path
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: path)
        try super.tearDownWithError()
    }

    func test_anInstanceIsAloneOnlyWhileNoOtherOfItsFlavorRuns() throws {
        let first = try XCTUnwrap(FlavorInstances(path: path))
        XCTAssertTrue(first.isOnlyInstance)

        var second = FlavorInstances(path: path)
        XCTAssertNotNil(second)
        XCTAssertFalse(first.isOnlyInstance, "an instance read alone while another of its flavor ran")
        XCTAssertFalse(second?.isOnlyInstance ?? true, "the second instance read alone while the first ran")

        second = nil
        XCTAssertTrue(first.isOnlyInstance, "an instance read another after that one quit")
        XCTAssertNotNil(FlavorInstances(path: path), "a granted check kept a new instance from starting")
        XCTAssertTrue(first.isOnlyInstance)
    }

    func test_aRefusedCheckKeepsTheInstanceCounted() throws {
        let first = try XCTUnwrap(FlavorInstances(path: path))
        let second = try XCTUnwrap(FlavorInstances(path: path))
        XCTAssertFalse(first.isOnlyInstance)

        XCTAssertFalse(second.isOnlyInstance, "an instance stopped counting after its own refused check")
    }
}
