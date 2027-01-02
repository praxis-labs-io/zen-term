import Foundation

/// The folder holding ZenTerm's config files on a machine: `$XDG_CONFIG_HOME/zen-term`, else `~/.config/zen-term`.
public enum ConfigFolder {
    public static func url(environment: [String: String], home: URL) -> URL {
        let base =
            environment["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
            ?? home.appendingPathComponent(".config", isDirectory: true)
        return base.appendingPathComponent("zen-term", isDirectory: true)
    }

    /// The general config file in `folder`.
    public static func generalConfig(in folder: URL) -> URL { folder.appendingPathComponent("config") }
}
