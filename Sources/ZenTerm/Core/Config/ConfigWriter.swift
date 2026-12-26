import CoreGraphics
import Foundation
import ServerKit

nonisolated enum ConfigWriter {
    /// Takes the value the file holds and returns the one to write. Nil is no line.
    typealias ScalarEdit = @Sendable (String?) -> String?

    static func apply(
        scalars: [String: String] = [:],
        removals: Set<String> = [],
        edits: [String: ScalarEdit] = [:],
        keybinds: KeymapOverrides? = nil,
        floatUpserts: [ToolFloat] = [],
        floatRemovals: Set<String> = [],
        configRoot: URL
    ) throws {
        try edit(configRoot) { lines in
            for (key, value) in scalars { setScalar(key, value, in: &lines) }
            for key in removals { removeScalar(key, in: &lines) }
            for (key, edit) in edits {
                let line = lines.last { activeAssignmentKey($0) == key }
                if let value = edit(line.flatMap { ConfigText.entry($0)?.value }) {
                    setScalar(key, value, in: &lines)
                } else {
                    removeScalar(key, in: &lines)
                }
            }
            if let keybinds { applyKeybinds(keybinds, to: &lines) }
            if !floatUpserts.isEmpty || !floatRemovals.isEmpty {
                applyFloats(upserts: floatUpserts, removals: floatRemovals, in: &lines)
            }
            return true
        }
    }

    /// Returns false when no line the parser keeps holds the float. Leaves the rest of its line as written, since a
    /// hand-written command's quotes do not survive `serializeFloat`. A new field goes first, clear of an unclosed quote.
    static func setField(
        _ field: String, to value: String, ofFloat id: String, configRoot: URL
    ) throws -> Bool {
        try edit(configRoot) { lines in
            guard let index = lines.lastIndex(where: { floatFields(of: $0).flatMap(ToolFloatParser.usableID) == id })
            else { return false }
            let line = lines[index]
            guard let equals = line.firstIndex(of: "=") else { return false }
            let end = ConfigText.commentStart(in: line) ?? line.endIndex
            let tokens = ToolFloatParser.tokenize(line[line.index(after: equals)..<end])
            guard let first = tokens.first else { return false }
            if let written = tokens.last(where: { $0.hasPrefix("\(field):") }) {
                lines[index].replaceSubrange(written.startIndex..<written.endIndex, with: "\(field):\(value)")
            } else {
                lines[index].insert(contentsOf: "\(field):\(value) ", at: first.startIndex)
            }
            return true
        }
    }

    static func addKeybinds(configRoot: URL, _ make: (String) -> [KeybindParser.Line]) throws {
        try edit(configRoot) { lines in
            let added = make(lines.joined(separator: "\n")).map(serializeKeybind)
            guard !added.isEmpty else { return false }
            if let last = lines.lastIndex(where: isKeybindLine) {
                lines.insert(contentsOf: added, at: last + 1)
            } else {
                insertKeybindBlock(added, in: &lines)
            }
            return true
        }
    }

    private static func serializeKeybind(_ line: KeybindParser.Line) -> String {
        switch line {
        case .bind(let chord, let action): "keybind = \(action.actionToken)=\(chord.configToken)"
        case .unbind(let action): "keybind = \(action.actionToken)=none"
        }
    }

    /// Writes nothing when `change` returns false, and returns what it returned.
    @discardableResult
    private static func edit(_ configRoot: URL, _ change: (inout [String]) -> Bool) throws -> Bool {
        try FileManager.default.createDirectory(at: configRoot, withIntermediateDirectories: true)
        let url = ConfigFolder.generalConfig(in: configRoot)
        let existing = try ConfigFileIO.readExistingOrEmpty(url)

        var lines = splitLines(existing)
        guard change(&lines) else { return false }

        var output = lines.joined(separator: "\n")
        if !output.isEmpty { output += "\n" }
        try ConfigFileIO.writePreservingSymlink(output, to: url)
        return true
    }

    private static func splitLines(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var body = text
        if body.hasSuffix("\n") { body.removeLast() }
        return body.components(separatedBy: "\n")
    }

    private static func setScalar(_ key: String, _ value: String, in lines: inout [String]) {
        let rendered = "\(key) = \(value)"
        if let index = lines.lastIndex(where: { activeAssignmentKey($0) == key }) {
            if let comment = ConfigText.trailingComment(of: lines[index]) {
                lines[index] = "\(rendered)  \(comment)"
            } else {
                lines[index] = rendered
            }
            return
        }
        if let index = lines.firstIndex(where: { commentedAssignmentKey($0) == key }) {
            lines.insert(rendered, at: index + 1)
            return
        }
        lines.append(rendered)
    }

    private static func removeScalar(_ key: String, in lines: inout [String]) {
        lines.removeAll { activeAssignmentKey($0) == key }
    }

    /// Diffs per action: the assembler drops all of an action's defaults once any user line names it.
    private static func applyKeybinds(_ keybinds: KeymapOverrides, to lines: inout [String]) {
        let floatBinds = lines.filter { isFloatKeybindLine($0) }

        let rebinds =
            keybinds.binds
            .filter { _, action in keybinds.chords(of: action) != chords(of: action, in: KeymapDefaults.map) }
            .map { chord, action in serializeKeybind(.bind(chord, action)) }
        let unbinds = keybinds.unbound.map { serializeKeybind(.unbind($0)) }
        let block = floatBinds + (rebinds + unbinds).sorted()

        var result: [String] = []
        var inserted = false
        for line in lines {
            if isKeybindLine(line) {
                if !inserted {
                    result.append(contentsOf: block)
                    inserted = true
                }
                continue
            }
            result.append(line)
        }
        if !inserted, !block.isEmpty { insertKeybindBlock(block, in: &result) }
        lines = result
    }

    private static func insertKeybindBlock(_ block: [String], in lines: inout [String]) {
        if let headerIndex = lines.firstIndex(where: { $0.contains("─── Keybinds") }) {
            lines.insert(contentsOf: block, at: headerIndex + 1)
        } else {
            if let last = lines.last, !last.isEmpty { lines.append("") }
            lines.append(contentsOf: block)
        }
    }

    private static func chords(
        of action: ReservedChord, in map: [Chord: ReservedChord]
    ) -> Set<Chord> {
        Set(map.filter { $0.value == action }.map(\.key))
    }

    private static func isKeybindLine(_ line: String) -> Bool { activeAssignmentKey(line) == "keybind" }

    /// Excludes Scratch, which the per-action diff already writes, or its line would duplicate.
    private static func isFloatKeybindLine(_ line: String) -> Bool {
        guard isKeybindLine(line), let equals = line.firstIndex(of: "=") else { return false }
        let value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        guard value.hasPrefix("toggle_float:") else { return false }
        let id = value.dropFirst("toggle_float:".count).prefix { $0 != "=" }
            .trimmingCharacters(in: .whitespaces)
        return !ToolFloat.isBuiltIn(id)
    }

    static func serializeFloat(_ float: ToolFloat) -> String {
        var tokens = [
            "order:\(float.order)", "title:\(quotedValue(float.title))",
            "key:\(float.toggle.configToken)",
        ]
        if float.icon != ToolFloatParser.defaultIcon { tokens.append("icon:\(quotedValue(float.icon))") }
        tokens.append("command:\(quotedValue(float.command))")
        if let dir = float.dir { tokens.append("dir:\(quotedValue(PathDisplay.abbreviatingHome(dir.path)))") }
        if float.widthFraction != ToolFloatParser.defaultFraction {
            tokens.append("width:\(ToolFloatParser.fractionText(float.widthFraction))")
        }
        if float.heightFraction != ToolFloatParser.defaultFraction {
            tokens.append("height:\(ToolFloatParser.fractionText(float.heightFraction))")
        }
        if float.requiresGitRepo { tokens.append("git:true") }
        if float.persist != ToolFloatParser.defaultPersist { tokens.append("persist:\(float.persist.rawValue)") }
        if !float.showsInToolbar { tokens.append("toolbar:false") }
        return "float = " + tokens.joined(separator: " ")
    }

    /// Stamps every float so a config with no `order:` fields becomes a contiguous sequence.
    static func applyFloatOrder(_ floats: [ToolFloat], configRoot: URL) throws {
        let resequenced = floats.enumerated().map { index, float -> ToolFloat in
            var float = float
            float.order = index + 1
            return float
        }
        try apply(floatUpserts: resequenced, configRoot: configRoot)
    }

    /// Inserts into a removal's vacated slot so a rename keeps its dock position.
    private static func applyFloats(upserts: [ToolFloat], removals: Set<String>, in lines: inout [String]) {
        var vacated: Int?
        if !removals.isEmpty {
            vacated = lines.firstIndex { floatID(of: $0).map(removals.contains) ?? false }
            lines.removeAll { floatID(of: $0).map(removals.contains) ?? false }
        }
        for float in upserts {
            let rendered = serializeFloat(float)
            if let index = lines.firstIndex(where: { floatID(of: $0) == float.id }) {
                if let comment = ConfigText.trailingComment(of: lines[index]) {
                    lines[index] = "\(rendered)  \(comment)"
                } else {
                    lines[index] = rendered
                }
            } else if let slot = vacated, slot <= lines.count {
                lines.insert(rendered, at: slot)
                vacated = nil
            } else if let lastFloat = lines.lastIndex(where: { floatID(of: $0) != nil }) {
                lines.insert(rendered, at: lastFloat + 1)
            } else {
                lines.append(rendered)
            }
        }
    }

    private static func floatID(of line: String) -> String? {
        floatFields(of: line).flatMap { ToolFloatParser.identity(fields: $0) }
    }

    private static func floatFields(of line: String) -> [String: String]? {
        guard activeAssignmentKey(line) == "float", let equals = line.firstIndex(of: "=") else { return nil }
        return ToolFloatParser.fields(ConfigText.stripComment(String(line[line.index(after: equals)...])))
    }

    private static func quotedValue(_ value: String) -> String {
        let needsQuoting = value.contains("#") || value.contains(where: \.isWhitespace)
        return needsQuoting ? "\"\(value)\"" : value
    }

    static func activeAssignmentKey(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.hasPrefix("#"), let equals = trimmed.firstIndex(of: "=") else { return nil }
        let key = trimmed[..<equals].trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty, !key.contains(where: \.isWhitespace) else { return nil }
        return key
    }

    private static func commentedAssignmentKey(_ line: String) -> String? {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("#") else { return nil }
        trimmed.removeFirst()
        trimmed = trimmed.trimmingCharacters(in: .whitespaces)
        guard let equals = trimmed.firstIndex(of: "=") else { return nil }
        let key = trimmed[..<equals].trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty, !key.contains(where: \.isWhitespace) else { return nil }
        return key
    }

}
