import Digests
import Foundation

public typealias ClaudeSetupFiles = SessionHookFiles

/// The zen skill and its shipped SessionStart hook script.
public struct SessionHookFiles: Equatable, Sendable {
    // Hand-kept because asking `Bundle.module` for it can `fatalError` in a packaged app.
    static let bundleName = "ZenTerm_AgentSetup"
    static let shippedDigestsFileName = "shipped-digests.txt"

    public let skill: Data
    public let hook: Data
    /// The SHA-256 hex digest of every skill and hook a build has shipped.
    public let shippedDigests: Set<String>
    /// The `CFBundleVersion` of the app that ships these copies; nil for a build from source.
    public let build: Int?

    public init(skill: Data, hook: Data, shippedDigests: Set<String> = [], build: Int? = nil) {
        self.skill = skill
        self.hook = hook
        self.shippedDigests = shippedDigests
        self.build = build
    }

    /// Names this pair of files: equal only for builds that ship the same skill and hook.
    public var version: String {
        Self.digest(of: Data((Self.digest(of: skill) + Self.digest(of: hook)).utf8))
    }

    static func digest(of data: Data) -> String {
        SHA256Digest(data).hex()
    }

    func isShipped(_ data: Data) -> Bool {
        shippedDigests.contains(Self.digest(of: data))
    }

    /// Reads the copies shipped beside `executable`, following a symlink to it; nil when none are there.
    public static func bundled(beside executable: URL? = Bundle.main.executableURL) -> Self? {
        bundled(beside: executable, folder: "Claude", hook: SessionHookSetup.hookFileName)
    }

    public static func bundledCodex(beside executable: URL? = Bundle.main.executableURL) -> Self? {
        bundled(beside: executable, folder: "Codex", hook: SessionHookSetup.codexHookFileName)
    }

    private static func bundled(beside executable: URL?, folder resourceFolder: String, hook hookName: String) -> Self?
    {
        guard let folder = executable?.resolvingSymlinksInPath().deletingLastPathComponent() else { return nil }
        let contents = folder.deletingLastPathComponent()
        let candidates = [
            contents.appendingPathComponent("Resources/\(bundleName).bundle"),
            folder.appendingPathComponent("\(bundleName).bundle"),
        ]
        for candidate in candidates {
            guard let resources = Bundle(url: candidate)?.resourceURL?.appendingPathComponent(resourceFolder),
                let skill = try? Data(contentsOf: resources.appendingPathComponent("SKILL.md")),
                let hook = try? Data(contentsOf: resources.appendingPathComponent(hookName)),
                let digests = try? String(
                    contentsOf: resources.appendingPathComponent(shippedDigestsFileName), encoding: .utf8)
            else { continue }
            let shipped = Set(
                digests.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) })
            return Self(
                skill: skill, hook: hook, shippedDigests: shipped, build: build(contents: contents, bundle: candidate))
        }
        return nil
    }

    static func build(contents: URL, bundle: URL) -> Int? {
        #if os(Linux)
            let folder = bundle
        #else
            let folder = contents
        #endif
        let plist = (try? Data(contentsOf: folder.appendingPathComponent("Info.plist")))
            .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
        return (plist?["CFBundleVersion"] as? String).flatMap { Int($0) }
    }
}
