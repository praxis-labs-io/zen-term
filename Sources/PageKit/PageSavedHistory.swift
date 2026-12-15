import Foundation

// Edits WebKit's saved history, which its live list does not allow. The state is a 4-byte version and a property list,
// whose entries hold their URLs as strings and their frames as a blob of length-prefixed UTF-16.
enum PageSavedHistory {
    /// `state` with the URLs under each of `addresses`' old bases put under its new one. Without `keepingLoad` it leaves
    /// out a load in flight, which WebKit restores as a new entry. Nil for a state of another shape, and for bases of
    /// different lengths, which the frames' blob cannot take.
    static func moved(_ state: Data, addresses: [String: String], keepingLoad: Bool) -> Data? {
        let changes = addresses.map { (old: $0.key, new: $0.value) }
        guard changes.allSatisfy({ !$0.old.isEmpty && $0.old.utf16.count == $0.new.utf16.count }),
            let saved = try? PropertyListSerialization.propertyList(from: state.dropFirst(versionLength), format: nil),
            let root = (saved as? [String: Any])?.filter({ keepingLoad || $0.key != loadInFlightKey }),
            let list = try? PropertyListSerialization.data(
                fromPropertyList: replacing(changes, in: root), format: .binary, options: 0)
        else { return nil }
        return state.prefix(versionLength) + list
    }

    private static let versionLength = 4
    private static let loadInFlightKey = "ProvisionalURL"

    private static func replacing(_ changes: [(old: String, new: String)], in value: Any, at key: String = "") -> Any {
        switch value {
        case let text as String:
            guard key.hasSuffix("URL") else { return text }
            return changes.reduce(text) { $0.hasPrefix($1.old) ? $1.new + $0.dropFirst($1.old.count) : $0 }
        case let blob as Data:
            return changes.reduce(blob) { blob, change in
                replacing(utf16(change.old), with: utf16(change.new), in: blob)
            }
        case let list as [Any]: return list.map { replacing(changes, in: $0) }
        case let table as [String: Any]:
            return Dictionary(uniqueKeysWithValues: table.map { ($0, replacing(changes, in: $1, at: $0)) })
        default: return value
        }
    }

    // A string follows its 8-byte length, so zeros come before a URL that starts with the base and not before a query
    // value that holds it.
    private static func replacing(_ old: Data, with new: Data, in blob: Data) -> Data {
        var blob = blob
        var start = blob.startIndex
        while let found = blob.range(of: old, in: start..<blob.endIndex) {
            if blob[..<found.lowerBound].suffix(4) == Data(count: 4) { blob.replaceSubrange(found, with: new) }
            start = found.upperBound
        }
        return blob
    }

    private static func utf16(_ text: String) -> Data {
        text.utf16.reduce(into: Data()) { data, unit in
            withUnsafeBytes(of: unit.littleEndian) { data.append(contentsOf: $0) }
        }
    }
}
