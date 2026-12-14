import Foundation

/// Edits a JSON file's text in place, so a write keeps the key order and spacing the user chose.
struct JSONDocument {
    enum Value {
        case string(String)
        case int(Int)
        indirect case array([Value])
        indirect case object([(String, Value)])

        var foundation: Any {
            switch self {
            case .string(let string): string
            case .int(let int): int
            case .array(let values): values.map(\.foundation)
            case .object(let members):
                Dictionary(members.map { ($0.0, $0.1.foundation) }, uniquingKeysWith: { first, _ in first })
            }
        }
    }

    enum Step {
        case key(String)
        case index(Int)
    }

    private struct Node {
        struct Child {
            let key: String?
            let start: Int
            let value: Node
        }

        let range: Range<Int>
        let children: [Child]
    }

    private(set) var data: Data

    init() {
        data = Data("{}\n".utf8)
    }

    /// The data must already have parsed as a JSON object.
    init(validated data: Data) {
        self.data = data
    }

    /// The first of `keys` that its object, at the path beside it, holds more than once.
    func repeatedKey(among keys: [(String, [Step])]) -> String? {
        let root = root
        return keys.first { key, path in
            (node(at: path, from: root)?.children.count { $0.key == key } ?? 0) > 1
        }?.0
    }

    mutating func set(_ value: Value, at path: [Step]) {
        guard let last = path.last else { return }
        if let node = node(at: path) {
            let existing = object(in: node.range).map { NSArray(array: [$0]) }
            guard existing?.isEqual(to: [value.foundation]) != true else { return }
            let original = data[node.range]
            let text = encode(value, indent: indent(at: node.range.lowerBound), inline: !original.contains(.newline))
            data.replaceSubrange(node.range, with: Data(text.utf8))
        } else if case .key(let key) = last, let parent = node(at: path.dropLast()) {
            insert(value, key: key, into: parent)
        }
    }

    mutating func append(_ value: Value, at path: [Step]) {
        guard let array = node(at: path) else { return }
        insert(value, key: nil, into: array)
    }

    mutating func remove(at path: [Step]) {
        guard let last = path.last, let parent = node(at: path.dropLast()),
            let index = position(of: last, in: parent)
        else { return }
        let children = parent.children
        if children.count == 1 {
            data.removeSubrange(parent.range.lowerBound + 1..<parent.range.upperBound - 1)
        } else if index == 0 {
            var lead = children[1].start
            while Self.isSpace(data[lead - 1]) { lead -= 1 }
            if data[lead..<children[1].start].contains(.newline) {
                data.removeSubrange(parent.range.lowerBound + 1..<lead)
            } else {
                data.removeSubrange(children[0].start..<children[1].start)
            }
        } else {
            data.removeSubrange(children[index - 1].value.range.upperBound..<children[index].value.range.upperBound)
        }
    }

    private mutating func insert(_ value: Value, key: String?, into container: Node) {
        let documentIsOneLine = !data.trimmingTrailingNewlines().contains(.newline)
        let outer = indent(at: container.range.lowerBound)
        let lead: String
        let inline: Bool
        if let last = container.children.last {
            var before = last.start
            while before > 0, Self.isSpace(data[before - 1]) { before -= 1 }
            lead = String(decoding: data[before..<last.start], as: UTF8.self)
            inline = !lead.contains(where: \.isNewline)
        } else {
            inline = documentIsOneLine && data.count > 3
            lead = inline ? "" : newline + outer + indentUnit
        }
        let childIndent = inline ? outer : String(lead.split(whereSeparator: \.isNewline).last ?? "")
        var text = key.map { encode(string: $0) + colon } ?? ""
        text += encode(value, indent: childIndent, inline: inline)
        if let last = container.children.last {
            let separator = lead.isEmpty && colon.hasSuffix(" ") ? " " : lead
            data.insert(contentsOf: Data(("," + separator + text).utf8), at: last.value.range.upperBound)
        } else {
            let close = inline ? "" : newline + outer
            data.replaceSubrange(
                container.range.lowerBound + 1..<container.range.upperBound - 1,
                with: Data((lead + text + close).utf8))
        }
    }

    private var newline: String {
        data.range(of: Data("\r\n".utf8)) == nil ? "\n" : "\r\n"
    }

    private var indentUnit: String {
        guard let first = root.children.first else { return "  " }
        let unit = indent(at: first.start).dropFirst(indent(at: root.range.lowerBound).count)
        return unit.isEmpty ? "  " : String(unit)
    }

    private var colon: String {
        func first(in node: Node) -> String? {
            for child in node.children {
                if child.key != nil {
                    var end = child.start + 1
                    while data[end] != UInt8(ascii: "\"") { end += data[end] == UInt8(ascii: "\\") ? 2 : 1 }
                    let between = String(decoding: data[end + 1..<child.value.range.lowerBound], as: UTF8.self)
                    if !between.contains(where: \.isNewline) { return between }
                }
                if let found = first(in: child.value) { return found }
            }
            return nil
        }
        return first(in: root) ?? ": "
    }

    private func indent(at offset: Int) -> String {
        var start = offset
        while start > 0, data[start - 1] != .newline { start -= 1 }
        return String(decoding: data[start..<offset].prefix { $0 == 0x20 || $0 == 0x09 }, as: UTF8.self)
    }

    private func encode(_ value: Value, indent: String, inline: Bool) -> String {
        switch value {
        case .string(let string): return encode(string: string)
        case .int(let int): return String(int)
        case .array(let values):
            let inner = indent + indentUnit
            return wrap("[", values.map { encode($0, indent: inner, inline: inline) }, "]", indent, inline)
        case .object(let members):
            let inner = indent + indentUnit
            let colon = colon
            let lines = members.map { encode(string: $0.0) + colon + encode($0.1, indent: inner, inline: inline) }
            return wrap("{", lines, "}", indent, inline)
        }
    }

    private func wrap(_ open: String, _ items: [String], _ close: String, _ indent: String, _ inline: Bool) -> String {
        if inline { return open + items.joined(separator: colon.hasSuffix(" ") ? ", " : ",") + close }
        let lead = newline + indent + indentUnit
        return open + lead + items.joined(separator: "," + lead) + newline + indent + close
    }

    private func encode(string: String) -> String {
        let data = try? JSONSerialization.data(
            withJSONObject: string, options: [.fragmentsAllowed, .withoutEscapingSlashes])
        return String(decoding: data ?? Data("\"\"".utf8), as: UTF8.self)
    }

    private func object(in range: Range<Int>) -> Any? {
        try? JSONSerialization.jsonObject(with: Data(data[range]), options: .fragmentsAllowed)
    }

    private var root: Node {
        var offset = data.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
        return parse(&offset)
    }

    private func node(at path: some Sequence<Step>, from start: Node? = nil) -> Node? {
        var node = start ?? root
        for step in path {
            guard let index = position(of: step, in: node) else { return nil }
            node = node.children[index].value
        }
        return node
    }

    // JSONSerialization reads the first of two equal keys, so an edit must land on that one.
    private func position(of step: Step, in node: Node) -> Int? {
        switch step {
        case .key(let key): node.children.firstIndex { $0.key == key }
        case .index(let index): node.children.indices.contains(index) ? index : nil
        }
    }

    private static func isSpace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
    }

    private func skipSpace(_ offset: inout Int) {
        while offset < data.count, Self.isSpace(data[offset]) { offset += 1 }
    }

    private func parse(_ offset: inout Int) -> Node {
        skipSpace(&offset)
        let start = offset
        var children: [Node.Child] = []
        switch data[offset] {
        case UInt8(ascii: "{"), UInt8(ascii: "["):
            let isObject = data[offset] == UInt8(ascii: "{")
            let close = UInt8(ascii: isObject ? "}" : "]")
            offset += 1
            skipSpace(&offset)
            while data[offset] != close {
                let childStart = offset
                var key: String?
                if isObject {
                    let name = parse(&offset)
                    key = object(in: name.range) as? String
                    skipSpace(&offset)
                    offset += 1
                }
                children.append(Node.Child(key: key, start: childStart, value: parse(&offset)))
                skipSpace(&offset)
                if data[offset] == UInt8(ascii: ",") { offset += 1 }
                skipSpace(&offset)
            }
            offset += 1
        case UInt8(ascii: "\""):
            offset += 1
            while data[offset] != UInt8(ascii: "\"") { offset += data[offset] == UInt8(ascii: "\\") ? 2 : 1 }
            offset += 1
        default:
            let ends: Set<UInt8> = [UInt8(ascii: ","), UInt8(ascii: "}"), UInt8(ascii: "]")]
            while offset < data.count, !Self.isSpace(data[offset]), !ends.contains(data[offset]) { offset += 1 }
        }
        return Node(range: start..<offset, children: children)
    }
}

extension UInt8 {
    fileprivate static let newline: UInt8 = 0x0A
}

extension Data {
    fileprivate func trimmingTrailingNewlines() -> Data {
        var end = count
        while end > 0, self[end - 1] == 0x0A || self[end - 1] == 0x0D { end -= 1 }
        return prefix(end)
    }
}
