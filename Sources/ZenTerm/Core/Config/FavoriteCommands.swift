enum FavoriteCommands {
    typealias Command = KeyInterceptor.ReservedChord

    nonisolated static let key = "favorite-commands"

    // Read when a write runs, so it keeps an edit made by hand or by the write before it.
    static var inFile: [Command] { ConfigLoader.loadGeneralConfig().favoriteCommands }

    static func setting(_ command: Command, isFavorite: Bool, in favorites: [Command]) -> [Command] {
        guard isFavorite else { return favorites.filter { $0 != command } }
        return favorites.contains(command) ? favorites : favorites + [command]
    }

    // A float's id is a slug, so any other spelling names no float.
    static func canList(_ command: Command) -> Bool {
        if case .toggleToolFloat(let id) = command { return ToolFloatParser.slug(forTitle: id) == id }
        return command.surfaces.contains(.palette)
    }

    static func configValue(_ favorites: [Command]) -> String {
        favorites.map(\.actionToken).joined(separator: ", ")
    }

    // Empty when the float is no favorite, so saving its form adds no line.
    static func scalars(renamingFloat old: String?, to new: String, in favorites: [Command]) -> [String: String] {
        guard let old, old != new, favorites.contains(.toggleToolFloat(old)) else { return [:] }
        let renamed =
            favorites
            .filter { $0 != .toggleToolFloat(new) }
            .map { $0 == .toggleToolFloat(old) ? .toggleToolFloat(new) : $0 }
        return [key: configValue(renamed)]
    }

    static func save(_ command: Command, isFavorite: Bool, onFailure: @escaping (ToastContent) -> Void) {
        AppConfig.write {
            let favorites = setting(command, isFavorite: isFavorite, in: inFile)
            let value = configValue(favorites)
            return {
                try ConfigWriter.apply(
                    scalars: value.isEmpty ? [:] : [key: value], removals: value.isEmpty ? [key] : [],
                    configRoot: $0)
            }
        } completion: { result in
            if case .failure(let error) = result { onFailure(failedToast(reason: error.localizedDescription)) }
        }
    }

    static func failedToast(reason: String) -> ToastContent {
        ToastContent(
            variant: .warning, title: "Couldn't Save Favorites",
            message: "Failed to update the config file: \(reason)")
    }
}
