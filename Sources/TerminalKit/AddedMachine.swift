import Foundation

/// A machine the server just added, with what it still needs from a person.
public struct AddedMachine: Sendable, Equatable {
    public let id: String?
    public let name: String
    public let target: String
    /// Its OS as its server reports it, such as `macos` or `linux`; nil from a server too old to say.
    public let os: String?
    /// False when its programs stop at logout, nil when its server cannot tell.
    public let keepsRunningAfterLogout: Bool?
    /// The account `loginctl enable-linger` takes there, when it applies.
    public let lingerUser: String?

    public init(
        id: String? = nil, name: String, target: String, os: String? = nil, keepsRunningAfterLogout: Bool? = nil,
        lingerUser: String? = nil
    ) {
        self.id = id
        self.name = name
        self.target = target
        self.os = os
        self.keepsRunningAfterLogout = keepsRunningAfterLogout
        self.lingerUser = lingerUser
    }

    init?(printed: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: printed) as? [String: Any],
            let name = object["name"] as? String, !name.isEmpty
        else { return nil }
        self.init(
            id: object["id"] as? String, name: name, target: object["target"] as? String ?? "",
            os: object["os"] as? String,
            keepsRunningAfterLogout: object["keeps_running_after_logout"] as? Bool,
            lingerUser: object["logout_linger_user"] as? String)
    }
}
