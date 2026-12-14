@testable import ZenTerm

final class MotionLandings {
    private var held: [() -> Void] = []

    func hold(_ completion: @escaping () -> Void) -> () -> Void {
        held.append(completion)
        return {}
    }

    func discard() {
        held = []
    }

    func land() {
        let landing = held
        held = []
        for land in landing { land() }
    }
}
