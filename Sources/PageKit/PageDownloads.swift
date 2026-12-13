import Foundation

/// The files a page has downloaded, oldest first, and the name each one is saved under.
public struct PageDownloads: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        case inProgress
        case done
        /// Why the download stopped.
        case failed(String)
    }

    public struct Item: Sendable, Equatable {
        public let id: Int
        public let file: URL
        public fileprivate(set) var state: State
    }

    public private(set) var items: [Item] = []
    private var lastID = 0

    public init() {}

    /// Records a download saving to `file`, in progress, and returns its id.
    public mutating func start(_ file: URL) -> Int {
        lastID += 1
        items.append(Item(id: lastID, file: file, state: .inProgress))
        return lastID
    }

    /// Ends the download `id` as done, or failed with `reason`. A download that already ended keeps its state.
    @discardableResult
    public mutating func end(_ id: Int, failure reason: String? = nil) -> Item? {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].state == .inProgress else {
            return nil
        }
        items[index].state = reason.map(State.failed) ?? .done
        return items[index]
    }

    /// The file in `folder` to save `suggested` as: its own name when free, else the name with the lowest number
    /// past 1 before its extension, as Safari names `file 2.dmg`. A download still in progress holds its name.
    public func destination(for suggested: String, in folder: URL, exists: (URL) -> Bool) -> URL {
        let name = Self.fileName(suggested)
        let held = Set(items.filter { $0.state == .inProgress }.map(\.file.standardizedFileURL))
        func taken(_ url: URL) -> Bool { held.contains(url.standardizedFileURL) || exists(url) }
        let first = folder.appending(path: name)
        guard taken(first) else { return first }
        let stem = (name as NSString).deletingPathExtension
        let suffix = (name as NSString).pathExtension
        var number = 2
        while true {
            let numbered = suffix.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(suffix)"
            let candidate = folder.appending(path: numbered)
            if !taken(candidate) { return candidate }
            number += 1
        }
    }

    // A server's name could climb out of the folder or hide the file, so only its last component is kept, unhidden.
    private static func fileName(_ suggested: String) -> String {
        let last = suggested.split(separator: "/").last.map(String.init) ?? ""
        let shown = String(last.drop { $0 == "." }).trimmingCharacters(in: .whitespacesAndNewlines)
        return shown.isEmpty ? "Download" : shown
    }
}
