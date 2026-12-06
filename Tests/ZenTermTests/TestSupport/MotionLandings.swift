@testable import ZenTerm

final class MotionLandings {
    private var held: [() -> Void] = []

    func hold(_ completion: @escaping () -> Void) -> () -> Void {
        held.append(completion)
        return {}
    }

    func landOldest() {
        guard !held.isEmpty else { return }
        held.removeFirst()()
    }

    func discard() {
        held = []
    }

    func land() {
        let landing = held
        held = []
        for landing in landing { landing() }
    }
}
