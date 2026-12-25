import Foundation

struct StepperWriteGeneration {
    private(set) var next = 0
    private var active: [String: Int] = [:]

    mutating func begin(_ key: String) -> Int {
        next += 1
        active[key] = next
        return next
    }

    mutating func settle(_ key: String, generation: Int) -> Bool {
        guard active[key] == generation else { return false }
        active.removeValue(forKey: key)
        return true
    }

    mutating func cancel(_ key: String) { active.removeValue(forKey: key) }

    func isPending(_ key: String) -> Bool { active[key] != nil }
}
