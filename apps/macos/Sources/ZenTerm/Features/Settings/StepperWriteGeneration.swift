import Foundation

struct StepperWriteGeneration {
    private(set) var next = 0
    private var active: [String: Int] = [:]

    mutating func begin(_ key: String) -> Int {
        invalidate(key)
        next += 1
        active[key] = next
        return next
    }

    mutating func settle(_ key: String, generation: Int) -> Bool {
        guard active[key] == generation else { return false }
        active.removeValue(forKey: key)
        return true
    }

    private var draft: (key: String, value: Double)?

    mutating func type(_ value: Double, for key: String) {
        draft = (key, value)
    }

    mutating func takeDraft(for key: String) -> Double? {
        guard draft?.key == key else { return nil }
        defer { draft = nil }
        return draft?.value
    }

    mutating func invalidate(_ key: String) {
        _ = takeDraft(for: key)
    }

    func isPending(_ key: String) -> Bool { active[key] != nil }
}
