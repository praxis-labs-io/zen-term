public nonisolated enum GitStatusCategory: CaseIterable, Sendable {
    case staged
    case modified
    case untracked
    case renamed
    case deleted
    case conflicted

    public static func categories(index: Character, worktree: Character, isRename: Bool) -> [GitStatusCategory] {
        var categories: [GitStatusCategory] = []
        if index == "D" {
            categories.append(.deleted)
        } else if isRename {
            categories.append(.renamed)
        } else if index != "." {
            categories.append(.staged)
        }
        if worktree == "D" {
            categories.append(.deleted)
        } else if worktree != "." {
            categories.append(.modified)
        }
        return categories
    }

    public static func tokens(counting count: (GitStatusCategory) -> Int) -> [(
        category: GitStatusCategory, text: String
    )] {
        allCases.compactMap { category in
            let found = count(category)
            return found > 0 ? (category, "\(category.glyph)\(found)") : nil
        }
    }

    public var glyph: String {
        switch self {
        case .staged: return "+"
        case .modified: return "~"
        case .untracked: return "?"
        case .renamed: return "»"
        case .deleted: return "-"
        case .conflicted: return "≠"
        }
    }
}
