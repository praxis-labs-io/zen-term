import XCTest

extension XCTestCase {
    // A hang guard, not a budget: the wait returns as soon as the main queue reaches the marker.
    private static let mainQueueDrainLimit: TimeInterval = 30

    // An OperationQueue.main marker also waits out a `queue: .main` observer, which a dispatch block can pass.
    public func drainMainQueue() {
        let drained = expectation(description: "main queue drained")
        OperationQueue.main.addOperation { drained.fulfill() }
        wait(for: [drained], timeout: Self.mainQueueDrainLimit)
    }
}
