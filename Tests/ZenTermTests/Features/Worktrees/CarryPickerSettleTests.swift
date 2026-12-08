import XCTest
import os

@testable import ZenTerm

final class CarryPickerSettleTests: XCTestCase {
    private let folder = URL(fileURLWithPath: "/tmp/carry-picker-settle", isDirectory: true)

    func test_aProbeWhosePickerIsGoneByTheSettle_neverRuns() throws {
        let probed = OSAllocatedUnfairLock(initialState: false)
        var scheduled: DispatchWorkItem?
        autoreleasepool {
            let picker = CarryPicker()
            picker.scheduleProbe = { _, work in scheduled = work }
            picker.probe = { _, _ in
                probed.withLock { $0 = true }
                return nil
            }
            picker.workspaceFolder = folder
        }

        try XCTUnwrap(scheduled).perform()
        CarryPicker.probeQueue.sync(flags: .barrier) {}

        XCTAssertFalse(probed.withLock { $0 }, "the form holding the picker closed before the settle")
    }
}
