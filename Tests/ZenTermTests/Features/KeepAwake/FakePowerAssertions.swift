import Foundation

@testable import ZenTerm

final class FakePowerAssertions: PowerAssertions {
    var held: Bool?
    var releases = 0

    func hold(keepingDisplayOn: Bool) { held = keepingDisplayOn }

    func release() {
        held = nil
        releases += 1
    }
}
