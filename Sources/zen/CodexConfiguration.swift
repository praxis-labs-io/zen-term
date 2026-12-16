import ControlProtocol
import Foundation
import Synchronization
import WorktreeKit

#if canImport(Darwin)
    import Darwin
#elseif canImport(Musl)
    import Musl
#elseif canImport(Glibc)
    import Glibc
#endif

struct CodexConfiguration: Decodable {
    struct Network: Decodable {
        let enabled: Bool?
        let unixSockets: [String: String]?
        let dangerouslyAllowAllUnixSockets: Bool?
    }

    struct Profile: Decodable {
        let extends: String?
        let network: Network?
    }

    struct Features: Decodable {
        enum NetworkProxy: Decodable {
            case toggle(Bool)
            case policy(Network)

            init(from decoder: Decoder) throws {
                let value = try decoder.singleValueContainer()
                if let enabled = try? value.decode(Bool.self) {
                    self = .toggle(enabled)
                } else {
                    self = .policy(try value.decode(Network.self))
                }
            }
        }

        let networkProxy: NetworkProxy?
    }

    enum SocketPolicy {
        case restricted
        case profile
        case proxy
    }

    let defaultPermissions: String?
    let sandboxMode: String?
    let sandboxWorkspaceWrite: JSONValue?
    let permissions: [String: Profile]?
    let features: Features?

    func socketPolicy(profile: String, sockets: [String]) throws -> SocketPolicy {
        let paths = Set(sockets.map(Self.socketPath))
        func validate(sockets: [String: String], allowAll: Bool?) throws {
            let denied = sockets.contains { path, access in
                access != "allow" && paths.contains(Self.socketPath(path))
            }
            guard !denied, allowAll != true else {
                throw ZenFailure.app(
                    "The Codex profile's socket policy conflicts with scoped ZenTerm socket access.")
            }
        }
        var name: String? = profile
        var visited = Set<String>()
        var networkEnabled: Bool?
        var allowAllUnixSockets: Bool?
        var unixSockets: [String: String] = [:]
        var hasNetworkRules = false
        while let current = name, current != ":workspace", current != ":read-only" {
            guard visited.insert(current).inserted, let entry = permissions?[current] else {
                throw ZenFailure.app("Couldn't resolve the configured Codex permission profile.")
            }
            if let network = entry.network {
                hasNetworkRules = true
                networkEnabled = networkEnabled ?? network.enabled
                allowAllUnixSockets = allowAllUnixSockets ?? network.dangerouslyAllowAllUnixSockets
                unixSockets.merge(network.unixSockets ?? [:]) { nearer, _ in nearer }
            }
            name = entry.extends
        }
        try validate(sockets: unixSockets, allowAll: allowAllUnixSockets)
        switch (hasNetworkRules, networkEnabled, features?.networkProxy) {
        case (false, _, nil), (false, _, .toggle(true)):
            return .restricted
        case (_, true, .toggle(true)):
            return .profile
        case (_, _, .policy(let proxy)) where proxy.enabled == true && (!hasNetworkRules || networkEnabled == true):
            try validate(sockets: proxy.unixSockets ?? [:], allowAll: proxy.dangerouslyAllowAllUnixSockets)
            return hasNetworkRules && proxy.unixSockets == nil ? .profile : .proxy
        default:
            throw ZenFailure.app("ZenTerm socket access requires a compatible Codex network proxy policy.")
        }
    }

    private static func socketPath(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }

    private struct ConfigResult: Decodable {
        private enum CodingKeys: String, CodingKey { case config, layers }
        private enum ProfileKey: String, CodingKey { case defaultPermissions }

        struct Layer: Decodable {
            struct Source: Decodable {
                let type: String
            }

            let name: Source
            let disabledReason: String?
        }

        let config: CodexConfiguration
        let layers: [Layer]

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            let configFields = try fields.nestedContainer(keyedBy: ProfileKey.self, forKey: .config)
            _ = try configFields.decode(String?.self, forKey: .defaultPermissions)
            config = try fields.decode(CodexConfiguration.self, forKey: .config)
            layers = try fields.decode([Layer].self, forKey: .layers)
        }
    }

    private struct RequirementsResult: Decodable {
        private enum CodingKeys: String, CodingKey { case requirements }

        struct Requirements: Decodable {
            let allowedPermissionProfiles: JSONValue?
            let allowedSandboxModes: JSONValue?
            let network: JSONValue?
        }

        let requirements: Requirements?

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            requirements = try fields.decode(Requirements?.self, forKey: .requirements)
        }
    }

    static func read(environment: [String: String]) throws -> Self {
        let requests: [[String: Any]] = [
            [
                "id": 0, "method": "initialize",
                "params": [
                    "clientInfo": ["name": "zen", "version": "1"],
                    "capabilities": ["experimentalApi": true],
                ],
            ],
            ["method": "initialized"],
            ["id": 1, "method": "config/read", "params": ["cwd": ".", "includeLayers": true]],
            ["id": 2, "method": "configRequirements/read"],
        ]
        var input = Data()
        for request in requests {
            try input.append(JSONSerialization.data(withJSONObject: request))
            input.append(0x0A)
        }

        let pipe = Pipe()
        let writer = pipe.fileHandleForWriting
        defer { try? writer.close() }
        guard input.count <= fpathconf(writer.fileDescriptor, _PC_PIPE_BUF) else {
            throw ZenFailure.app("The Codex configuration probe request exceeds the pipe's atomic write limit.")
        }
        try writer.write(contentsOf: input)
        let command = AgentLauncher.envCommand(
            for: "codex", arguments: ["app-server", "--listen", "stdio://"], environment: environment)
        let replies = Mutex(ProbeReplies())
        let result = Subprocess.run(
            URL(fileURLWithPath: command[0]), Array(command.dropFirst()), timeout: 5,
            input: (pipe, { chunk in replies.withLock { $0.consume(chunk) } }))
        guard case .success(let output) = result, output.status == 0 else {
            throw ZenFailure.app(
                "Couldn't read Codex permissions. Check that Codex supports permission profiles and its config loads.")
        }

        return try replies.withLock { try $0.configuration() }
    }

    struct ProbeReplies {
        private struct Reply: Decodable {
            private enum CodingKeys: String, CodingKey { case id, result }

            let id: Int
            let config: ConfigResult?
            let requirements: RequirementsResult?

            init(from decoder: Decoder) throws {
                let fields = try decoder.container(keyedBy: CodingKeys.self)
                id = try fields.decode(Int.self, forKey: .id)
                config = id == 1 ? try? fields.decode(ConfigResult.self, forKey: .result) : nil
                requirements = id == 2 ? try? fields.decode(RequirementsResult.self, forKey: .result) : nil
            }
        }

        private let decoder: JSONDecoder
        private var pending = Data()
        private var replies: [Int: Reply] = [:]

        init() {
            decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
        }

        mutating func consume(_ chunk: Data) -> Bool {
            var unread = chunk[...]
            while let newline = unread.firstIndex(of: 0x0A) {
                pending.append(unread[..<newline])
                if let reply = try? decoder.decode(Reply.self, from: pending), reply.id == 1 || reply.id == 2 {
                    replies[reply.id] = reply
                }
                pending = Data()
                unread = unread[(newline + 1)...]
            }
            pending.append(unread)
            return replies.count == 2
        }

        func configuration() throws -> CodexConfiguration {
            guard let resultConfig = replies[1]?.config, let requirements = replies[2]?.requirements else {
                throw ZenFailure.app(
                    "Codex did not return its permission configuration. Check that Codex supports permission profiles.")
            }
            let managed = requirements.requirements
            guard managed?.allowedPermissionProfiles == nil, managed?.allowedSandboxModes == nil,
                managed?.network == nil
            else {
                throw ZenFailure.app(
                    "ZenTerm socket access requires a Codex profile without managed sandbox or network settings.")
            }
            guard !resultConfig.layers.contains(where: { $0.name.type == "project" && $0.disabledReason != nil }) else {
                throw ZenFailure.app("Trust this project in Codex before using ZenTerm socket access.")
            }
            return resultConfig.config
        }
    }
}
