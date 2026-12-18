import Digests
import Foundation

public struct BundledAgentFiles: Equatable, Sendable {
    // Bundle.module can terminate when the executable lives inside the app bundle.
    package static let bundleName = "ZenTerm_AgentSetup"
    static let shippedDigestsFileName = "shipped-digests.txt"

    public let contents: [Data]
    public let shippedDigests: Set<String>
    public let build: Int?

    package init(_ contents: [Data], shippedDigests: Set<String> = [], build: Int? = nil) {
        self.contents = contents
        self.shippedDigests = shippedDigests
        self.build = build
    }

    public var version: String { Self.version(of: contents) }

    static func version(of contents: [Data]) -> String {
        digest(of: Data(contents.map(digest(of:)).joined().utf8))
    }

    static func digest(of data: Data) -> String {
        SHA256Digest(data).hex()
    }

    static func digestEntry(of data: Data, at path: String?) -> String {
        let digest = digest(of: data)
        return path.map { "\(digest)  \($0)" } ?? digest
    }

    func isShipped(_ data: Data, at path: String? = nil) -> Bool {
        shippedDigests.contains(Self.digestEntry(of: data, at: path))
    }

    public static func bundled(
        for agent: ManagedAgent, beside executable: URL? = Bundle.main.executableURL
    ) -> Self? {
        for (bundle, infoFolder) in bundles(beside: executable) {
            let resources = bundle.appendingPathComponent(agent.resourceFolder)
            guard
                let copies = try? agent.ownedFiles.map({ file in
                    let folder = file.resourceFolder.map(bundle.appendingPathComponent) ?? resources
                    return try Data(
                        contentsOf: folder.appendingPathComponent((file.path as NSString).lastPathComponent))
                }),
                let digests = try? String(
                    contentsOf: resources.appendingPathComponent(shippedDigestsFileName), encoding: .utf8)
            else { continue }
            let shipped = Set(
                digests.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) })
            let data = try? Data(contentsOf: infoFolder.appendingPathComponent("Info.plist"))
            let info = data.flatMap {
                try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any]
            }
            let build = (info?["CFBundleVersion"] as? String).flatMap(Int.init)
            return Self(copies, shippedDigests: shipped, build: build)
        }
        return nil
    }

    static func bundles(beside executable: URL?) -> [(resources: URL, infoFolder: URL)] {
        guard let folder = executable?.resolvingSymlinksInPath().deletingLastPathComponent() else { return [] }
        let contents = folder.deletingLastPathComponent()
        let candidates = [
            contents.appendingPathComponent("Resources/\(bundleName).bundle"),
            folder.appendingPathComponent("\(bundleName).bundle"),
        ]
        return candidates.compactMap { candidate in
            guard let resources = Bundle(url: candidate)?.resourceURL else { return nil }
            #if os(Linux)
                return (resources, candidate)
            #else
                return (resources, contents)
            #endif
        }
    }
}
