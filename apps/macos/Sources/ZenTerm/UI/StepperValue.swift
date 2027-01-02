import Foundation

struct StepperValue {
    let range: ClosedRange<Double>
    let step: Double
    private(set) var value: Double

    init(range: ClosedRange<Double>, step: Double, value: Double) {
        precondition(step > 0 && step.isFinite)
        self.range = range
        self.step = step
        self.value = min(max(value, range.lowerBound), range.upperBound)
    }

    var text: String {
        let number = String(value)
        return number.hasSuffix(".0") ? String(number.dropLast(2)) : number
    }

    mutating func type(_ text: String) -> Bool {
        guard let number = Double(text.trimmingCharacters(in: .whitespaces)), range.contains(number) else {
            return false
        }
        value = number
        return true
    }

    mutating func advance(_ direction: Int) -> Bool {
        let proposed: Double
        if let base = Decimal(string: text), let stride = Decimal(string: String(step)) {
            let sum = base + stride * Decimal(direction)
            proposed = Double(NSDecimalNumber(decimal: sum).stringValue) ?? value
        } else {
            proposed = value + step * Double(direction)
        }
        let next = min(max(proposed, range.lowerBound), range.upperBound)
        guard next != value else { return false }
        value = next
        return true
    }
}
