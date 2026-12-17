nonisolated enum FavoriteCommands {
    static let key = "favorite-commands"

    static func parse(_ value: String) -> (favorites: [ReservedChord], ignored: [String]) {
        var favorites: [ReservedChord] = []
        var ignored: [String] = []
        for raw in value.split(separator: ",") {
            let token = raw.trimmingCharacters(in: .whitespaces)
            guard !token.isEmpty else { continue }
            guard let command = ReservedChord(token: token), canList(command) else {
                ignored.append(token)
                continue
            }
            if !favorites.contains(command) { favorites.append(command) }
        }
        return (favorites, ignored)
    }

    // A float's id is a slug, so any other spelling names no float.
    private static func canList(_ command: ReservedChord) -> Bool {
        if case .toggleToolFloat(let id) = command { return ToolFloatParser.slug(forTitle: id) == id }
        return command.surfaces.contains(.palette)
    }

    static func configValue(_ favorites: [ReservedChord]) -> String? {
        favorites.isEmpty ? nil : favorites.map(\.actionToken).joined(separator: ", ")
    }

    static func setting(_ command: ReservedChord, isFavorite: Bool, in favorites: [ReservedChord]) -> [ReservedChord] {
        guard isFavorite else { return favorites.filter { $0 != command } }
        return favorites.contains(command) ? favorites : favorites + [command]
    }

    // Leaves the line as written when the float is no favorite.
    static func renamingFloat(_ old: String?, to new: String) -> [String: ConfigWriter.ScalarEdit] {
        guard let old, old != new else { return [:] }
        return [
            key: { value in
                let favorites = parse(value ?? "").favorites
                guard favorites.contains(.toggleToolFloat(old)) else { return value }
                return configValue(
                    favorites
                        .filter { $0 != .toggleToolFloat(new) }
                        .map { $0 == .toggleToolFloat(old) ? .toggleToolFloat(new) : $0 })
            }
        ]
    }

    @MainActor
    static func save(_ command: ReservedChord, isFavorite: Bool, onFailure: @escaping (ToastContent) -> Void) {
        AppConfig.write {
            try ConfigWriter.apply(
                edits: [key: { configValue(setting(command, isFavorite: isFavorite, in: parse($0 ?? "").favorites)) }],
                configRoot: $0)
        } completion: { result in
            if case .failure(let error) = result { onFailure(failedToast(reason: error.localizedDescription)) }
        }
    }

    @MainActor
    static func failedToast(reason: String) -> ToastContent {
        ToastContent(
            variant: .warning, title: "Couldn't Save Favorites",
            message: "Failed to update the config file: \(reason)")
    }
}
