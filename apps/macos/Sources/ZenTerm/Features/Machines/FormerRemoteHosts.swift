import Foundation
import ServerKit
import ZenTermCore

// The `ssh-host` lines an older ZenTerm kept as remote hosts, which machines replace. Read only to suggest them.
nonisolated enum FormerRemoteHosts {
    static let key = "ssh-host"

    static func aliases(inConfig text: String) -> [String] {
        var aliases: [String] = []
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = configLine(line: String(rawLine)).text
            guard let equals = line.firstIndex(of: "="),
                line[..<equals].trimmingCharacters(in: .whitespaces) == key,
                let alias = alias(of: line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)),
                !aliases.contains(alias)
            else { continue }
            aliases.append(alias)
        }
        return aliases
    }

    static func aliases(configRoot: URL) -> [String] {
        aliases(inConfig: (try? ConfigFileIO.readExistingOrEmpty(ConfigFolder.generalConfig(in: configRoot))) ?? "")
    }

    // A line read `alias` or `alias: name`; the name was only ever shown in ZenTerm.
    private static func alias(of value: String) -> String? {
        let separator = value.indices.first { index in
            let next = value.index(after: index)
            return value[index] == ":" && (next == value.endIndex || value[next].isWhitespace)
        }
        let alias = (separator.map { value[..<$0] } ?? Substring(value)).trimmingCharacters(in: .whitespaces)
        guard !alias.isEmpty, !alias.hasPrefix("-"), !alias.contains(where: \.isWhitespace) else { return nil }
        return alias
    }
}
