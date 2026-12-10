/// Names joined as a sentence says them: `a, b and c`.
public enum SpokenList {
    /// `names` joined with commas and a final `and`, empty for none.
    public static func joined(_ names: [String]) -> String {
        guard let last = names.last else { return "" }
        guard names.count > 1 else { return last }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }
}
