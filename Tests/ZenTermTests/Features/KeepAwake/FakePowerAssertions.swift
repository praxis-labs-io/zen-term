import Foundation

@testable import ZenTerm

final class FakePowerAssertions: PowerAssertions {
    var held: Bool?
    var releases = 0

    var refusesMac = false
    var refusesDisplay = false

    func hold(keepingDisplayOn: Bool) -> PowerHeld {
        guard !refusesMac else { return .nothing }
        held = keepingDisplayOn && !refusesDisplay
        return held == true ? .macAndDisplay : .mac
    }

    func release() {
        held = nil
        releases += 1
    }
}
