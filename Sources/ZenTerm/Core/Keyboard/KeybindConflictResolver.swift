import AppLog
import ZenTermCore

enum KeybindConflictResolver {
    static func accept(_ conflict: KeymapConflict, completion: @escaping (Bool) -> Void) {
        write(conflict, resolve: { conflict.accepting(overrides: $0) }, completion: completion)
    }

    static func revert(_ conflict: KeymapConflict, completion: @escaping (Bool) -> Void) {
        write(conflict, resolve: { conflict.reverting(overrides: $0) }, completion: completion)
    }

    private static func write(
        _ conflict: KeymapConflict, resolve: @escaping (KeymapOverrides) -> KeymapOverrides,
        completion: @escaping (Bool) -> Void
    ) {
        AppConfig.write {
            guard KeymapConflict.all(in: .current).contains(conflict) else { return { _ in } }
            let overrides = resolve(KeymapOverrides(config: .current))
            return { try ConfigWriter.apply(keybinds: overrides, configRoot: $0) }
        } completion: { result in
            switch result {
            case .success:
                completion(true)
            case .failure(let error):
                Log.warning(
                    "Keymap: couldn't write the config to resolve a shortcut conflict: "
                        + error.localizedDescription, category: .keybinds)
                completion(false)
            }
        }
    }
}
