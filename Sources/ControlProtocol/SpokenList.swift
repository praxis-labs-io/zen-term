/// Names joined as a sentence says them: `a, b and c`.
public enum SpokenList {
    /// `names` joined with commas and a final `and`, empty for none.
    public static func joined(_ names: [String]) -> String {
        guard let last = names.last else { return "" }
        guard names.count > 1 else { return last }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }

    /// `count` and `noun`, plural unless `count` is 1: `1 commit`, `2 commits`.
    public static func counted(_ count: Int, _ noun: String) -> String {
        "\(count) \(noun)\(count == 1 ? "" : "s")"
    }
}
