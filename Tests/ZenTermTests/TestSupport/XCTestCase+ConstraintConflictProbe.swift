import XCTest
import ZenTermTestSupport

extension XCTestCase {
    // AppKit reports an unsatisfiable layout as an XCTest issue on a later run-loop turn, so this drains one.
    @MainActor
    func constraintConflicts(during body: () throws -> Void) rethrows -> [String] {
        let probe = ConstraintConflictObserver()
        XCTestObservationCenter.shared.addTestObserver(probe)
        defer { XCTestObservationCenter.shared.removeTestObserver(probe) }
        try body()
        drainMainQueue()
        return probe.messages
    }
}

private final class ConstraintConflictObserver: NSObject, XCTestObservation {
    private(set) var messages: [String] = []

    func testCase(_ testCase: XCTestCase, didRecord issue: XCTIssue) {
        guard issue.compactDescription.hasPrefix("Conflicting constraints") else { return }
        messages.append(issue.compactDescription)
    }
}
