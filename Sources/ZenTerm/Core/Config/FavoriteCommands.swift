import ZenTermCore

nonisolated enum FavoriteCommands {
    static let key = "favorite-commands"

    static func parse(_ value: String) -> (favorites: [KeyAction], ignored: [String]) {
        var favorites: [KeyAction] = []
        var ignored: [String] = []
        for raw in value.split(separator: ",") {
            let token = raw.trimmingCharacters(in: .whitespaces)
            guard !token.isEmpty else { continue }
            guard let command = commandAction(token: token), canList(command) else {
                ignored.append(token)
                continue
            }
            if !favorites.contains(command) { favorites.append(command) }
        }
        return (favorites, ignored)
    }

    // A float's id is a slug, so any other spelling names no float.
    private static func canList(_ command: KeyAction) -> Bool {
        if case .toggleFloat(let id) = command { return ToolFloatConfig.slug(forTitle: id) == id }
        return command.surfaces().palette
    }

    static func configValue(_ favorites: [KeyAction]) -> String? {
        favorites.isEmpty ? nil : favorites.map { $0.token() }.joined(separator: ", ")
    }

    static func setting(_ command: KeyAction, isFavorite: Bool, in favorites: [KeyAction]) -> [KeyAction] {
        guard isFavorite else { return favorites.filter { $0 != command } }
        return favorites.contains(command) ? favorites : favorites + [command]
    }

    // Leaves the line as written when the float is no favorite.
    static func renamingFloat(_ old: String?, to new: String) -> [String: ConfigWriter.ScalarEdit] {
        guard let old, old != new else { return [:] }
        return [
            key: { value in
                let favorites = parse(value ?? "").favorites
                guard favorites.contains(.toggleFloat(old)) else { return value }
                return configValue(
                    favorites
                        .filter { $0 != .toggleFloat(new) }
                        .map { $0 == .toggleFloat(old) ? .toggleFloat(new) : $0 })
            }
        ]
    }

    @MainActor
    static func save(_ command: KeyAction, isFavorite: Bool, onFailure: @escaping (ToastContent) -> Void) {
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
