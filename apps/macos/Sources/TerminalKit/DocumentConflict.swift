import Foundation

/// A write named a version another writer already moved the document past. Nothing was written.
public struct DocumentConflict: Error, Equatable {
    public let name: String
    /// The added machine whose document it is, or nil for this machine's.
    public let machine: String?

    public init(name: String, machine: String?) {
        self.name = name
        self.machine = machine
    }
}
