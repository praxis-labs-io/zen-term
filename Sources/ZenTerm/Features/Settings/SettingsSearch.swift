import Foundation

struct SettingsSearchResult: Equatable {
    let row: SettingsRowDescription
    let page: SettingsLanding

    var pageTitle: String { page.navTitle ?? "Settings" }
}

enum SettingsSearchEscape: Equatable {
    case clear, close

    static func decision(for query: String) -> Self {
        query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .close : .clear
    }
}

enum SettingsSearch {
    static func handles(_ chord: ReservedChord) -> Bool { chord == .toggleSearch }

    static func results(for query: String) -> [SettingsSearchResult] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        return SettingsRowIndex.pages.flatMap { page, rows in
            rows.compactMap { row in
                guard row.availability == .always else { return nil }
                let haystack = [row.name, row.description, row.group, row.settingKey]
                    .compactMap { $0 }
                    .joined(separator: "\n")
                guard haystack.localizedCaseInsensitiveContains(needle) else { return nil }
                return SettingsSearchResult(row: row, page: page)
            }
        }
    }

    static func result(at index: Int, for query: String) -> SettingsSearchResult? {
        let results = results(for: query)
        return results.indices.contains(index) ? results[index] : nil
    }
}
