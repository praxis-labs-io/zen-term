import Foundation

enum ToolFloatConfigWriter {
    nonisolated static let goneMessage = "This tool float is no longer in the config."

    private nonisolated struct FloatGone: LocalizedError {
        var errorDescription: String? { goneMessage }
    }

    static func save(
        originalID: String?, float: ToolFloat, completion: @escaping ConfigFormOverlay.WriteCompletion
    ) {
        let removals: Set<String> = (originalID.map { $0 != float.id ? [$0] : [] }) ?? []
        AppConfig.write {
            try ConfigWriter.apply(
                edits: FavoriteCommands.renamingFloat(originalID, to: float.id),
                floatUpserts: [float], floatRemovals: removals, configRoot: $0)
        } completion: { result in
            completion(Self.message(result, context: "Couldn't save \(float.id) to ZenTerm's config"))
        }
    }

    static func hideFromToolbar(id: String, completion: @escaping ConfigFormOverlay.WriteCompletion) {
        AppConfig.write {
            guard try ConfigWriter.setField("toolbar", to: "false", ofFloat: id, configRoot: $0) else {
                throw FloatGone()
            }
        } completion: { result in
            completion(Self.message(result, context: "Couldn't save \(id) to ZenTerm's config"))
        }
    }

    static func delete(id: String, completion: @escaping ConfigFormOverlay.WriteCompletion) {
        AppConfig.write {
            try ConfigWriter.apply(floatRemovals: [id], configRoot: $0)
        } completion: { result in
            completion(Self.message(result, context: "Couldn't delete \(id) from ZenTerm's config"))
        }
    }

    private static func message(_ result: Result<Void, Error>, context: String) -> String? {
        if case .failure(let error) = result { return "\(context): \(error.localizedDescription)" }
        return nil
    }
}
