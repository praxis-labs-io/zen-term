@testable import ZenTerm

final class MotionLandings {
    private var held: [() -> Void] = []

    func hold(_ completion: @escaping () -> Void) -> () -> Void {
        held.append(completion)
        return {}
    }

    func land() {
        let landing = held
        held = []
        landing.forEach { $0() }
    }
}
