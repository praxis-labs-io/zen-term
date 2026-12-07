import XCTest

extension XCTestCase {
    // A hang guard, not a budget: the wait returns as soon as the main queue reaches the marker.
    private static let mainQueueDrainLimit: TimeInterval = 30

    public func drainMainQueue() {
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: Self.mainQueueDrainLimit)
    }
}
