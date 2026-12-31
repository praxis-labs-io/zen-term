import ZenTermCore

extension ConfigRange {
    // Traps on a key with no range, because only a misspelled key has none.
    static func of(_ key: String) -> ClosedRange<Double> {
        guard let range = configRange(key: key) else { preconditionFailure("`\(key)` is no numeric setting") }
        return range.min...range.max
    }
}
