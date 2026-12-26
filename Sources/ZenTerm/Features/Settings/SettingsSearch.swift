import Foundation

struct SettingsSearchDestination: Equatable {
    let page: SettingsLanding
    let focusKey: String
}

enum SettingsSearchActivation: Equatable {
    case row
    case addMachine
    case addWorkspace
    case addToolFloat
}

struct SettingsSearchResult: Equatable {
    let row: SettingsRowDescription
    let page: SettingsLanding
    let activation: SettingsSearchActivation
    let relevance: Int

    var pageTitle: String { page.navTitle ?? "Settings" }
    var isCommand: Bool { activation != .row }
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
        let settings = SettingsRowIndex.pages.flatMap { page, rows in
            rows.compactMap { row -> SettingsSearchResult? in
                guard row.availability == .always else { return nil }
                guard
                    let score = score(
                        needle, name: row.name, description: row.description, group: row.group, key: row.settingKey),
                    score > 0
                else { return nil }
                return SettingsSearchResult(row: row, page: page, activation: .row, relevance: score)
            }
        }
        let commands = commandResults(for: needle)
        var seen = Set<String>()
        return (settings + commands)
            .sorted { lhs, rhs in
                if lhs.relevance != rhs.relevance { return lhs.relevance > rhs.relevance }
                return lhs.row.name.localizedCaseInsensitiveCompare(rhs.row.name) == .orderedAscending
            }
            .filter { result in
                let key = "\(result.pageTitle.lowercased())|\(result.row.name.lowercased())|\(result.activation)"
                return seen.insert(key).inserted
            }
    }

    static func destination(for result: SettingsSearchResult) -> SettingsSearchDestination {
        SettingsSearchDestination(page: result.page, focusKey: result.row.focusKey)
    }

    private static func commandResults(for needle: String) -> [SettingsSearchResult] {
        var results = [
            command("Add Machine", page: .machines, focusKey: "machines", activation: .addMachine, needle: needle),
            command(
                "Add Workspace", page: .workspaces, focusKey: "workspaces", activation: .addWorkspace, needle: needle),
            command("Add Tool Float", page: .tools, focusKey: "tools", activation: .addToolFloat, needle: needle),
        ].compactMap { $0 }
        let safe: [ReservedChord] = [.openSettings, .toggleRepoPicker, .toggleScrollMode, .toggleSearch, .newTool]
        for chord in safe {
            let spec = CommandCatalog.spec(for: chord)
            guard let row = SettingsKeybindsSection.rowDescriptions.first(where: { $0.name == spec.title }),
                let score = score(needle, name: row.name, description: row.description, group: row.group, key: nil)
            else { continue }
            results.append(
                SettingsSearchResult(
                    row: row, page: .shortcuts, activation: .row, relevance: score - 50))
        }
        return results
    }

    private static func command(
        _ name: String, page: SettingsLanding, focusKey: String, activation: SettingsSearchActivation, needle: String
    ) -> SettingsSearchResult? {
        guard let relevance = score(needle, name: name, description: nil, group: nil, key: nil) else { return nil }
        return SettingsSearchResult(
            row: .init(name: name, group: "Commands", focusKey: focusKey), page: page,
            activation: activation, relevance: relevance + 100)
    }

    private static func score(
        _ needle: String, name: String, description: String?, group: String?, key: String?
    ) -> Int? {
        let query = needle.lowercased()
        guard !query.isEmpty else { return nil }
        let fields = [(name, 1_000), (key ?? "", 800), (group ?? "", 500), (description ?? "", 300)]
        for (value, weight) in fields where !value.isEmpty {
            let text = value.lowercased()
            if text == query { return weight + 300 }
            if text.hasPrefix(query) { return weight + 200 }
            if text.localizedCaseInsensitiveContains(query) { return weight }
        }
        return nil
    }
}
