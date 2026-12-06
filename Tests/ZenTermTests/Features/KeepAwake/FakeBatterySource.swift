import Foundation

@testable import ZenTerm

final class FakeBatterySource: BatterySource {
    var reading: BatteryReading?
    var onChange: (() -> Void)?

    func report(_ reading: BatteryReading?) {
        self.reading = reading
        onChange?()
    }
}
